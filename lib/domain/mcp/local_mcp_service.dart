import 'package:dayspark/data/local/database/app_database.dart';

import 'local_mcp_service_stub.dart' show LocalMcpHandle;

import 'local_mcp_service_stub.dart'
    if (dart.library.io) 'local_mcp_service_io.dart' as impl;

export 'local_mcp_service_stub.dart' show LocalMcpHandle, NoopLocalMcpHandle;

/// Starts the desktop app's built-in local MCP server on loopback.
///
/// The server reads and writes the app's own database, so an agent connected
/// over MCP sees the same tasks, events and calendars as the user without a
/// self-hosted server or login. Non-desktop targets get a no-op handle.
Future<LocalMcpHandle> startLocalMcpServer(
  AppDatabase db, {
  String? discoveryPath,
}) => impl.startLocalMcpServer(db, discoveryPath: discoveryPath);
