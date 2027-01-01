import 'package:drift/drift.dart';

/// Execution history row created whenever an agent acquires a lease on a todo.
///
/// Follows the contract in `docs/DATA_CONTRACTS.md` (record type `agent_run`,
/// gated by `SyncCapability.agentDispatchV1`). Soft-deleting the parent todo
/// keeps its historical runs; hard-deleting the parent removes them.
@DataClassName('AgentRun')
@TableIndex(name: 'agent_runs_todo_sync_id', columns: {#todoSyncId})
@TableIndex(
  name: 'agent_runs_status_started_at',
  columns: {#status, #startedAt},
)
@TableIndex(name: 'agent_runs_agent_model', columns: {#agentName, #modelId})
class AgentRuns extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get syncId => text().unique()();
  TextColumn get todoSyncId => text()();
  IntColumn get todoId => integer().nullable()();
  TextColumn get claimToken => text()();
  TextColumn get agentName => text()();
  TextColumn get modelId => text().nullable()();
  TextColumn get spaceId => text().withDefault(const Constant('personal'))();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  IntColumn get effortMinutesSnapshot => integer().nullable()();
  RealColumn get actualMinutes => real().nullable()();
  TextColumn get status => text()();
  TextColumn get outcomeNotes => text().nullable()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get leaseExpiresAt => dateTime()();
  DateTimeColumn get endedAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime()();
  IntColumn get serverRev => integer().withDefault(const Constant(0))();
}
