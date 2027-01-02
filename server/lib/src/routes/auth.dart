import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../auth.dart';
import '../db.dart';
import '../http.dart';
import '../mcp/schemas.dart';

void registerAuthRoutes(
  Router router, {
  required AppDatabase db,
  required Auth auth,
}) {
  router.post('/auth/register', (Request request) async {
    if (!auth.config.allowOpenRegister) {
      throw ApiException(
        403,
        errRegistrationDisabled,
        'open registration is disabled',
      );
    }
    final body = await _readJsonObject(request);
    final email = normalizeAccountIdentifier(body['username'] ?? body['email']);
    final password = body['password'];
    if (email == null || password is! String || password.length < 8) {
      throw ApiException(
        400,
        errValidation,
        'username invalid or password shorter than 8 characters',
      );
    }
    final existing = await (db.select(
      db.users,
    )..where((t) => t.email.equals(email))).getSingleOrNull();
    if (existing != null) {
      throw ApiException(409, errConflict, 'username already registered');
    }
    final userId = newId();
    await db
        .into(db.users)
        .insert(
          UsersCompanion.insert(
            id: userId,
            email: email,
            passwordHash: auth.hashPassword(password),
            createdAt: DateTime.now().toUtc(),
          ),
        );
    final tokens = await auth.issueTokens(userId, scope: mcpScopeFull);
    return jsonResponse(201, {
      'userId': userId,
      'accessToken': tokens.accessToken,
      'refreshToken': tokens.refreshToken,
      'tokenType': 'Bearer',
      'expiresIn': auth.config.accessTtl.inSeconds,
    });
  });

  router.post('/auth/login', (Request request) async {
    final body = await _readJsonObject(request);
    final email = normalizeAccountIdentifier(body['username'] ?? body['email']);
    final password = body['password'];
    if (email == null || password is! String) {
      throw ApiException(400, errValidation, 'username or password missing');
    }
    final user = await (db.select(
      db.users,
    )..where((t) => t.email.equals(email))).getSingleOrNull();
    if (user == null) {
      auth.dummyVerify(password);
      throw ApiException(401, errUnauthorized, 'invalid username or password');
    }
    if (!auth.verifyPassword(password, user.passwordHash)) {
      throw ApiException(401, errUnauthorized, 'invalid username or password');
    }
    final tokens = await auth.issueTokens(user.id, scope: mcpScopeFull);
    return jsonResponse(200, {
      'userId': user.id,
      'accessToken': tokens.accessToken,
      'refreshToken': tokens.refreshToken,
      'tokenType': 'Bearer',
      'expiresIn': auth.config.accessTtl.inSeconds,
    });
  });

  router.post('/auth/refresh', (Request request) async {
    final body = await _readJsonObject(request);
    final token = body['refreshToken'];
    if (token is! String || token.isEmpty) {
      throw ApiException(400, errValidation, 'refreshToken missing');
    }
    final now = DateTime.now().toUtc();
    final row =
        await (db.select(db.refreshTokens)
              ..where((t) => t.tokenHash.equals(auth.hashRefreshToken(token))))
            .getSingleOrNull();
    if (row == null) {
      throw ApiException(401, errUnauthorized, 'invalid refresh token');
    }
    // OAuth-track refresh tokens are exchanged only at /oauth/token with
    // client authentication; letting them rotate here would mint a full
    // session token from a scoped grant.
    if (row.clientId != null) {
      throw ApiException(401, errUnauthorized, 'invalid refresh token');
    }
    if (row.revokedAt != null) {
      await _revokeFamilyAndReject(db, row.familyId, now);
    }
    if (row.expiresAt.isBefore(now)) {
      await (db.update(db.refreshTokens)..where((t) => t.id.equals(row.id)))
          .write(RefreshTokensCompanion(revokedAt: Value(now)));
      throw ApiException(401, errUnauthorized, 'refresh token expired');
    }
    final user = await (db.select(
      db.users,
    )..where((t) => t.id.equals(row.userId))).getSingleOrNull();
    if (user == null) {
      await (db.update(db.refreshTokens)..where((t) => t.id.equals(row.id)))
          .write(RefreshTokensCompanion(revokedAt: Value(now)));
      throw ApiException(401, errUnauthorized, 'invalid refresh token');
    }
    final tokens = await db.transaction(() async {
      // TOCTOU guard: revoked_at IS NULL makes this UPDATE the arbiter of the
      // rotation race — SQLite's single writer lets exactly one concurrent
      // refresh flip the flag, so at most one caller can commit a successor.
      final affected =
          await (db.update(db.refreshTokens)
                ..where((t) => t.id.equals(row.id) & t.revokedAt.isNull()))
              .write(RefreshTokensCompanion(revokedAt: Value(now)));
      if (affected == 0) {
        // Lost the race to another refresh of the same token. Report without
        // revoking here: throwing inside the transaction would roll the
        // family revoke back with it — the caller revokes after commit.
        return null;
      }
      return auth.issueTokens(
        row.userId,
        scope: row.scope ?? mcpScopeFull,
        familyId: row.familyId,
      );
    });
    if (tokens == null) {
      await _revokeFamilyAndReject(db, row.familyId, now);
    }
    return jsonResponse(200, {
      'accessToken': tokens.accessToken,
      'refreshToken': tokens.refreshToken,
      'tokenType': 'Bearer',
      'expiresIn': auth.config.accessTtl.inSeconds,
    });
  });

  router.get(
    '/auth/me',
    auth.requireAuth((request, context) async {
      return jsonResponse(200, {
        'userId': context.userId,
        'deviceId': context.deviceId,
      });
    }),
  );
}

Future<Never> _revokeFamilyAndReject(
  AppDatabase db,
  String familyId,
  DateTime now,
) async {
  // Reuse of a rotated token — sequential replay or lost rotation race —
  // signals theft: revoke the whole family so the successor chain dies with
  // the stolen copy.
  await revokeRefreshFamily(db, familyId, now);
  throw ApiException(401, errUnauthorized, 'invalid refresh token');
}

/// Normalizes a self-hosted login name stored in `users.email` without any
/// schema change. Accepts a plain username (`^[a-z0-9][a-z0-9._-]{1,63}$`) or
/// a legacy email address, both trimmed and lowercased so the unique index
/// stays case-insensitive.
String? normalizeAccountIdentifier(Object? raw) {
  if (raw is! String) return null;
  final value = raw.trim().toLowerCase();
  if (value.length < 2 || value.length > 254) return null;
  if (RegExp(r'^[a-z0-9][a-z0-9._-]{1,63}$').hasMatch(value)) return value;
  return normalizeEmail(value);
}

Future<Map<String, dynamic>> _readJsonObject(Request request) =>
    readJsonObject(request);
