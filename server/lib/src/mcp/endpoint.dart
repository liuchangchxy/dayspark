import 'dart:convert';
import 'dart:io';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:shelf/shelf.dart';

import '../auth.dart';
import '../db.dart';
import '../http.dart';
import 'resources.dart';
import 'schemas.dart';
import 'spaces.dart';
import 'tools.dart';

// Stateless Streamable HTTP profile: one JSON-RPC message per POST → one
// JSON response (202 empty body for notifications). Auth is a local bearer
// check against the T2 JWT helpers; unauthenticated requests get 401 +
// WWW-Authenticate pointing at the OAuth protected-resource metadata that
// Task 3 serves at /.well-known/oauth-protected-resource.
//
// Scope enforcement runs through the [scopeChecker] seam on every tools/call
// AND resources/list+read. AppServer wires the real mcp:read/mcp:write gate
// (oauth/middleware.dart); the fail-closed default denies everything so a
// forgotten wiring can never ship an open MCP. Body reads go through the
// shared readBodyBytes cap (http.dart, 256KB → 413 envelope).

class McpScopeRequest {
  const McpScopeRequest({
    required this.userId,
    required this.tool,
    required this.readOnly,
    required this.destructive,
    this.scope,
  });

  final String userId;
  final String tool;
  final bool readOnly;
  final bool destructive;
  final String? scope;

  @override
  String toString() =>
      'McpScopeRequest($userId, $tool, readOnly: $readOnly, '
      'destructive: $destructive, scope: $scope)';
}

class ScopeDecision {
  const ScopeDecision(this.code, this.message, this.hint);

  final String code;
  final String message;
  final String hint;

  Map<String, Object?> toJson() => <String, Object?>{
        'code': code,
        'message': message,
        'hint': hint,
      };
}

typedef ScopeChecker = ScopeDecision? Function(McpScopeRequest request);

// Fail-closed default: without a configured checker nothing runs. AppServer
// swaps in oauth/middleware.dart's mcpScopeGate at construction.
ScopeDecision? denyAllScopes(McpScopeRequest request) => const ScopeDecision(
  mcpCodeForbiddenScope,
  'no scope checker configured',
  hintForbiddenScope,
);

class _JsonRpcError implements Exception {
  _JsonRpcError(this.code, this.message, [this.data]);

  final int code;
  final String message;
  final Object? data;
}

class McpEndpoint {
  McpEndpoint({
    required this.db,
    required this.auth,
    required this.notifySeq,
  });

  final AppDatabase db;
  final Auth auth;
  final void Function(String userId, int seq) notifySeq;

  // T3 seam: AppServer assigns oauth/middleware.dart's mcpScopeGate here.
  // Consulted before schema validation on every tools/call and on every
  // resources/list + resources/read, with the tool's annotation flags and
  // the token's scope claim attached.
  ScopeChecker scopeChecker = denyAllScopes;

  final IdempotencyRegistry idempotency = IdempotencyRegistry();

  late final List<McpTool> tools = mcpTools;
  late final Map<String, McpTool> _toolsByName = {
    for (final tool in tools) tool.name: tool,
  };

  Future<Response> handle(Request request) async {
    final header = request.headers['authorization'];
    final hasBearer = header != null && header.startsWith('Bearer ');
    final claims = hasBearer
        ? auth.verifyAccessTokenClaims(header.substring(7))
        : null;
    if (claims == null) {
      return _unauthorized(request, existingToken: hasBearer);
    }
    final userId = claims.userId;
    final scope = claims.scope;
    final rawSpace =
        (request.headers['x-dayspark-space'] ??
                request.headers['x-dayspark-project'] ??
                '')
            .trim();
    final space = rawSpace.isEmpty
        ? personalSpaceSlug
        : (normalizeSpaceSlug(rawSpace) ?? rawSpace.toLowerCase());
    final contentType = request.headers['content-type'];
    if (contentType != null && !contentType.contains('application/json')) {
      return jsonError(
        415,
        errValidation,
        'content-type must be application/json',
      );
    }

    // Over-cap throws ApiException(413); catchApiErrors renders the standard
    // validation envelope.
    final buffer = await readBodyBytes(request);
    String raw;
    try {
      raw = utf8.decode(buffer);
    } on FormatException {
      return _protocolError(null, -32700, 'Parse error', status: 400);
    }
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return _protocolError(null, -32700, 'Parse error', status: 400);
    }
    if (decoded is List) {
      return _protocolError(
        null,
        -32600,
        'Invalid Request: send one JSON-RPC message per request '
            '(batch arrays are not part of this subset)',
        status: 400,
      );
    }
    if (decoded is! Map) {
      return _protocolError(
        null,
        -32600,
        'Invalid Request: body must be a JSON-RPC object',
        status: 400,
      );
    }
    final message = Map<String, dynamic>.from(decoded);
    if (message['jsonrpc'] != '2.0') {
      return _protocolError(
        null,
        -32600,
        'Invalid Request: jsonrpc must be "2.0"',
        status: 400,
      );
    }
    final id = message['id'];
    final isRequest = id is String || id is int;
    final method = message['method'];
    if (method is! String) {
      if (!isRequest) {
        return Response(202);
      }
      return _protocolError(
        id,
        -32600,
        'Invalid Request: method must be a string',
        status: 400,
      );
    }

    try {
      final result = await _dispatch(
        userId,
        scope,
        space,
        method,
        message['params'],
      );
      if (!isRequest) {
        return Response(202);
      }
      return jsonResponse(200, <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'result': result,
      });
    } on _JsonRpcError catch (e) {
      if (!isRequest) {
        return Response(202);
      }
      return jsonResponse(200, <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, Object?>{
          'code': e.code,
          'message': e.message,
          if (e.data != null) 'data': e.data,
        },
      });
    }
  }

  Response _unauthorized(Request request, {required bool existingToken}) {
    final origin = requestOrigin(request);
    final challenge =
        'Bearer resource_metadata="$origin/.well-known/oauth-protected-resource"';
    final body = jsonError(
      401,
      errUnauthorized,
      existingToken
          ? 'invalid or expired access token'
          : 'missing bearer token',
    );
    return body.change(headers: {'www-authenticate': challenge});
  }

  Response _protocolError(
    Object? id,
    int code,
    String message, {
    required int status,
  }) {
    return jsonResponse(status, <String, Object?>{
      'jsonrpc': '2.0',
      'id': id,
      'error': {'code': code, 'message': message},
    });
  }

  Future<Map<String, Object?>> _dispatch(
    String userId,
    String? scope,
    String space,
    String method,
    Object? params,
  ) async {
    switch (method) {
      case 'initialize':
        return _initialize(params);
      case 'ping':
        return <String, Object?>{};
      case 'tools/list':
        return <String, Object?>{
          'tools': tools.map((t) => t.toJson()).toList(),
        };
      case 'tools/call':
        return _toolsCall(userId, scope, space, params);
      case 'resources/list':
        _requireScope(
          userId,
          scope,
          tool: 'resources/list',
          readOnly: true,
        );
        return <String, Object?>{
          'resources': mcpResources.map((r) => r.toJson()).toList(),
        };
      case 'resources/read':
        return _resourcesRead(userId, scope, space, params);
      default:
        throw _JsonRpcError(-32601, 'Method not found: $method');
    }
  }

  void _requireScope(
    String userId,
    String? scope, {
    required String tool,
    required bool readOnly,
  }) {
    final decision = scopeChecker(
      McpScopeRequest(
        userId: userId,
        tool: tool,
        readOnly: readOnly,
        destructive: false,
        scope: scope,
      ),
    );
    if (decision != null) {
      // Resources have no isError tool-result envelope, so a denied
      // resources/* call surfaces as a JSON-RPC error in the server range
      // with the FORBIDDEN_SCOPE payload attached as data.
      throw _JsonRpcError(-32000, decision.message, decision.toJson());
    }
  }

  Map<String, Object?> _initialize(Object? params) {
    var requested = mcpLatestProtocolVersion;
    if (params is Map && params['protocolVersion'] is String) {
      final clientVersion = params['protocolVersion'] as String;
      requested = mcpSupportedProtocolVersions.contains(clientVersion)
          ? clientVersion
          : mcpLatestProtocolVersion;
    } else if (params is! Map && params != null) {
      throw _JsonRpcError(-32602, 'initialize params must be an object');
    }
    return <String, Object?>{
      'protocolVersion': requested,
      'capabilities': <String, Object?>{
        'tools': {'listChanged': false},
        'resources': {'listChanged': false},
      },
      'serverInfo': <String, Object?>{
        'name': 'dayspark',
        'version': mcpServerVersion,
      },
      'instructions':
          'DaySpark calendar and task tools. Send datetimes as ISO 8601 with '
          'an explicit timezone offset or Z; responses are canonical UTC. '
          'Recurrence is a structured object, never an RFC string. Tasks and '
          'allocations live in explicit spaces (default session space plus the '
          'shared inbox; call list_spaces to see them). Business failures arrive '
          'as isError tool results carrying code/message/hint. '
          'Agent work rules: claim work only through claim_next_task and loop '
          'it until task is null; pass agent_name (and model_id) to acquire a '
          'lease, never read claim_token from task output (it is returned once '
          'in claim.claim_token), renew long-running work with '
          'heartbeat_task_claim, release blocked/failed/abandoned work with '
          'release_task_claim, and complete only the autonomous task returned '
          'by passing claim_token and explicit actual_minutes (plus '
          'outcome_notes) to complete_task. Call get_agent_efficiency to review '
          'historical Model × Agent performance and task recommendations. '
          'Report skipped (human_required) items to the user instead of '
          'completing or starting them. Never pick '
          'autonomous tasks yourself from list_tasks. When you create or edit a '
          'task, judge ai_autonomy honestly: product decisions, real accounts or '
          'keys, physical-device feel, and anything the user must confirm are '
          'human_required; acceptance that can run on a desktop app, emulator, or '
          'linked Mac/Linux environment is autonomous. A subtask whose parent '
          'decision is still human_required stays human_required until the user '
          'decides. When unfinished human_required acceptance items exist in the '
          'same area, do not start new autonomous feature work there: report the '
          'backlog and ask first.',
    };
  }

  Future<Map<String, Object?>> _toolsCall(
    String userId,
    String? scope,
    String space,
    Object? params,
  ) async {
    if (params is! Map) {
      throw _JsonRpcError(
        -32602,
        'tools/call params must be an object with a tool name',
      );
    }
    final name = params['name'];
    if (name is! String || name.isEmpty) {
      throw _JsonRpcError(-32602, 'tools/call requires a non-empty name');
    }
    final tool = _toolsByName[name];
    if (tool == null) {
      return _toolErrorResult(<String, Object?>{
        'code': mcpCodeUnknownTool,
        'message': 'unknown tool: $name',
        'hint': hintUnknownTool,
      });
    }

    final rawArgs = params['arguments'];
    final scopeArgs = rawArgs is Map
        ? Map<String, Object?>.from(rawArgs)
        : const <String, Object?>{};
    final decision = scopeChecker(McpScopeRequest(
      userId: userId,
      tool: name,
      readOnly: tool.isReadOnlyFor?.call(scopeArgs) ?? tool.readOnly,
      destructive: tool.destructive,
      scope: scope,
    ));
    if (decision != null) {
      return _toolErrorResult(decision.toJson());
    }

    if (rawArgs != null && rawArgs is! Map) {
      return _toolErrorResult(<String, Object?>{
        'code': mcpCodeValidation,
        'message': 'arguments must be a JSON object',
        'hint': hintValidation,
      });
    }
    final args = rawArgs == null
        ? <String, Object?>{}
        : Map<String, Object?>.from(rawArgs as Map);
    try {
      validateAgainstSchema(tool.inputSchema, args);
    } on McpToolException catch (e) {
      return _toolErrorResult(e.toJson());
    }

    final ctx = McpToolContext(
      db: db,
      userId: userId,
      notifySeq: notifySeq,
      idempotency: idempotency,
      now: DateTime.now().toUtc(),
      space: space,
    );
    try {
      if (name != 'list_spaces') {
        await validateSessionSpace(db, userId, space);
      }
      final result = await tool.handler(ctx, args);
      final asError = result.remove('_isError');
      if (asError == true) {
        return _toolSuccessResult(result, isError: true);
      }
      return _toolSuccessResult(result);
    } on McpToolException catch (e) {
      return _toolErrorResult(e.toJson());
    } catch (e) {
      return _toolErrorResult(mcpToolInternalFailure(name, e));
    }
  }

  Future<Map<String, Object?>> _resourcesRead(
    String userId,
    String? scope,
    String space,
    Object? params,
  ) async {
    _requireScope(userId, scope, tool: 'resources/read', readOnly: true);
    if (params is! Map) {
      throw _JsonRpcError(-32602, 'resources/read params must be an object');
    }
    final uri = params['uri'];
    if (uri is! String || uri.isEmpty) {
      throw _JsonRpcError(-32602, 'resources/read requires a uri');
    }
    final ctx = McpToolContext(
      db: db,
      userId: userId,
      notifySeq: notifySeq,
      idempotency: idempotency,
      now: DateTime.now().toUtc(),
      space: space,
    );
    try {
      await validateSessionSpace(db, userId, space);
      final snapshot = await readMcpResource(ctx, uri);
      return <String, Object?>{
        'contents': <Object?>[
          <String, Object?>{
            'uri': uri,
            'mimeType': 'application/json',
            'text': jsonEncode(snapshot),
          },
        ],
      };
    } on McpToolException catch (e) {
      // MCP has no isError envelope for resources — the spec's channel for
      // an unreadable URI is JSON-RPC -32002 (resource not found).
      throw _JsonRpcError(
        -32002,
        'Resource not found: $uri',
        e.toJson(),
      );
    }
  }

  Map<String, Object?> _toolSuccessResult(
    Map<String, Object?> payload, {
    bool isError = false,
  }) {
    return <String, Object?>{
      'content': <Object?>[
        <String, Object?>{
          'type': 'text',
          'text': jsonEncode(payload),
        },
      ],
      if (isError) 'isError': true,
    };
  }

  Map<String, Object?> _toolErrorResult(Map<String, Object?> error) {
    return <String, Object?>{
      'content': <Object?>[
        <String, Object?>{
          'type': 'text',
          'text': jsonEncode(error),
        },
      ],
      'isError': true,
    };
  }
}

// Unexpected handler failures log the real exception server-side and hand
// the caller an opaque INTERNAL — SQL/stack details must not cross the wire.
Map<String, Object?> mcpToolInternalFailure(String tool, Object error) {
  stderr.writeln('mcp: tool "$tool" failed: $error');
  return <String, Object?>{
    'code': mcpCodeInternal,
    'message': 'tool "$tool" failed with an internal error',
    'hint': 'Retry once; if it persists, check the server logs for the '
        'underlying exception.',
  };
}
