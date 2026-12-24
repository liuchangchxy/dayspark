import 'package:dayspark/data/local/database/app_database.dart';

abstract interface class LocalMcpHandle {
  Future<void> stop();
}

class NoopLocalMcpHandle implements LocalMcpHandle {
  const NoopLocalMcpHandle();

  @override
  Future<void> stop() async {}
}

Future<LocalMcpHandle> startLocalMcpServer(
  AppDatabase db, {
  String? discoveryPath,
}) async => const NoopLocalMcpHandle();
