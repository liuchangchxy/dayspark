import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../attachments/attachment_store.dart';
import '../auth.dart';
import '../db.dart';
import '../http.dart';

void registerAttachmentRoutes(
  Router router, {
  required AppDatabase db,
  required Auth auth,
  AttachmentStore? attachments,
  String storageDir = './data/attachments',
  int maxUserBytes = defaultMaxUserAttachmentBytes,
}) {
  final store =
      attachments ??
      AttachmentStore(
        db: db,
        storageDir: storageDir,
        maxUserBytes: maxUserBytes,
      );

  // Upload attachment file: POST /attachments/upload
  router.post(
    '/attachments/upload',
    auth.requireAuth((request, context) async {
      final bytes = await readBodyBytes(request, maxBytes: maxAttachmentBytes);
      if (bytes.isEmpty) {
        throw ApiException(400, errValidation, 'attachment body cannot be empty');
      }
      final fileRef = await store.saveUpload(context.userId, bytes);
      return jsonResponse(200, {'serverFileRef': fileRef, 'fileSize': bytes.length});
    }),
  );

  // Download attachment file: GET /attachments/<ref>
  router.get(
    '/attachments/<ref>',
    auth.requireAuth((request, context) async {
      final file = store.resolveBlob(context.userId, request.params['ref']);
      if (!file.existsSync()) {
        throw ApiException(404, 'not_found', 'attachment file not found');
      }
      final bytes = await file.readAsBytes();
      return Response.ok(
        bytes,
        headers: {
          'content-type': 'application/octet-stream',
          'content-length': bytes.length.toString(),
        },
      );
    }),
  );

  // Delete attachment file: DELETE /attachments/<ref>
  // Idempotent: the client deletes the blob whenever the user removes an
  // attachment, and a retry after a lost response must not fail the UI.
  router.delete(
    '/attachments/<ref>',
    auth.requireAuth((request, context) async {
      await store.deleteBlob(context.userId, request.params['ref']);
      return jsonResponse(200, {'deleted': true});
    }),
  );
}
