import 'dart:async';
import 'dart:io';

import 'package:alarm/alarm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/infrastructure/platform/alarm_service.dart';

final class _FakeAlarmBackend implements AlarmBackend {
  int initCalls = 0;
  int stopAllCalls = 0;
  bool failInit = false;
  bool acceptSet = true;
  final Set<int> rejectIds = <int>{};
  Completer<void>? initGate;
  Completer<void>? stopAllGate;
  final List<AlarmSettings> stored = <AlarmSettings>[];
  final List<int> setCalls = <int>[];

  @override
  Future<void> init() async {
    initCalls++;
    if (failInit) throw StateError('init failed');
    await initGate?.future;
  }

  @override
  Future<List<AlarmSettings>> alarms() async => List<AlarmSettings>.of(stored);

  @override
  Future<bool> set(AlarmSettings settings) async {
    setCalls.add(settings.id);
    if (!acceptSet || rejectIds.contains(settings.id)) return false;
    stored
      ..removeWhere((a) => a.id == settings.id)
      ..add(settings);
    return true;
  }

  @override
  Future<bool> stop(int id) async {
    stored.removeWhere((alarm) => alarm.id == id);
    return true;
  }

  @override
  Future<void> stopAll() async {
    stopAllCalls++;
    await stopAllGate?.future;
    stored.clear();
  }
}

AlarmSettings _settings(int id, DateTime when) => AlarmSettings(
  id: id,
  dateTime: when,
  assetAudioPath: null,
  loopAudio: true,
  vibrate: true,
  volumeSettings: VolumeSettings.fixed(),
  notificationSettings: const NotificationSettings(
    title: 'Reminder',
    body: 'Body',
    stopButton: 'Stop',
  ),
);

const int _todoAlarmId = 600007;

void main() {
  late _FakeAlarmBackend backend;
  final future = DateTime.now().add(const Duration(days: 1));

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AlarmService.debugPrefKey: true,
    });
    AlarmService.debugReset();
    AlarmService.debugForceNative = true;
    backend = _FakeAlarmBackend();
    AlarmService.backend = backend;
  });

  tearDown(AlarmService.debugReset);

  test('init 只执行一次（并发调用共享同一个 future）', () async {
    await Future.wait([
      AlarmService.init(),
      AlarmService.init(),
      AlarmService.init(),
    ]);

    expect(backend.initCalls, 1);
  });

  test('scheduleAlarm 等待 init，init 完成前不向平台排程', () async {
    backend.initGate = Completer<void>();

    final scheduling = AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    await pumpEventQueue();
    expect(backend.setCalls, isEmpty);

    backend.initGate!.complete();
    await scheduling;
    expect(backend.setCalls, <int>[_todoAlarmId]);
  });

  test('init 失败时 scheduleAlarm 不排程，且下一次调用会重试 init', () async {
    backend.failInit = true;
    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    expect(backend.setCalls, isEmpty);
    expect(backend.initCalls, 1);

    backend.failInit = false;
    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    expect(backend.initCalls, 2);
    expect(backend.setCalls, <int>[_todoAlarmId]);
  });

  test('OFF 先保存偏好并立即返回，stopAll 随后在后台完成', () async {
    backend.stored.add(_settings(_todoAlarmId, future));
    backend.stopAllGate = Completer<void>();

    final returned = Completer<void>();
    unawaited(AlarmService.setEnabled(false).then((_) => returned.complete()));
    await returned.future.timeout(const Duration(seconds: 1));

    expect(await AlarmService.isEnabled(), isFalse);
    await pumpEventQueue();
    expect(backend.stopAllCalls, 1);
    expect(backend.stopAllGate!.isCompleted, isFalse);
    expect(backend.stored, isNotEmpty, reason: 'stopAll 仍在后台进行');

    backend.stopAllGate!.complete();
    await AlarmService.debugSettled();
    expect(backend.stored, isEmpty, reason: '后台 stopAll 最终必须清空原生闹钟');
  });

  test('OFF → ON：ON 等待未完成的 stopAll，随后可重新排程', () async {
    backend.stored.add(_settings(_todoAlarmId, future));
    backend.stopAllGate = Completer<void>();

    await AlarmService.setEnabled(false);
    final onReturned = Completer<void>();
    unawaited(AlarmService.setEnabled(true).then((_) => onReturned.complete()));
    await pumpEventQueue();
    expect(onReturned.isCompleted, isFalse, reason: 'stopAll 完成前 ON 不得返回');

    backend.stopAllGate!.complete();
    await onReturned.future.timeout(const Duration(seconds: 1));
    expect(await AlarmService.isEnabled(), isTrue);

    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    expect(backend.setCalls, <int>[_todoAlarmId]);
    expect(backend.stored.map((a) => a.id), <int>[_todoAlarmId]);
  });

  test('冷启动复用插件已恢复的同一个闹钟，不重复 set', () async {
    backend.stored.add(_settings(_todoAlarmId, future));
    await AlarmService.init();

    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    expect(backend.setCalls, isEmpty, reason: 'plugin restore 已排过同一时刻');

    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future.add(const Duration(hours: 1)),
      title: 'Title',
      body: 'Body',
    );
    expect(backend.setCalls, <int>[_todoAlarmId], reason: '时刻变了仍需重排');
  });

  test('冷启动时偏好为 OFF：插件恢复的闹钟会被清掉', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AlarmService.debugPrefKey: false,
    });
    backend.stored.add(_settings(_todoAlarmId, future));

    await AlarmService.init();

    expect(backend.stopAllCalls, 1);
    expect(backend.stored, isEmpty);
  });

  test('OFF 清空已知闹钟，ON 后同一时刻会重新下发', () async {
    backend.stored.add(_settings(_todoAlarmId, future));
    await AlarmService.init();
    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    expect(backend.setCalls, isEmpty);

    await AlarmService.setEnabled(false);
    await AlarmService.debugSettled();
    expect(backend.stored, isEmpty);

    await AlarmService.setEnabled(true);
    await AlarmService.scheduleAlarm(
      id: 7,
      type: 'todo',
      dateTime: future,
      title: 'Title',
      body: 'Body',
    );
    expect(backend.setCalls, <int>[_todoAlarmId]);
  });

  test('reconcile 启用时返回 true，并写入传入的停止按钮文案', () async {
    final when = future;
    final active = await AlarmService.reconcile([
      AlarmRequest(
        id: _todoAlarmId,
        dateTime: when,
        title: '标题',
        body: '内容',
        stopButton: '停止',
      ),
    ]);

    expect(active, isTrue);
    expect(backend.stored.single.id, _todoAlarmId);
    expect(backend.stored.single.notificationSettings.stopButton, '停止');
    final status = await AlarmService.status();
    expect(status.count, 1);
    expect(status.nextAt, when);

    // 同一时刻但本地化文案变了，必须重写而不是沿用旧文案。
    backend.setCalls.clear();
    await AlarmService.reconcile([
      AlarmRequest(
        id: _todoAlarmId,
        dateTime: when,
        title: '标题',
        body: '内容',
        stopButton: 'Stop',
      ),
    ]);
    expect(backend.setCalls, <int>[_todoAlarmId]);
    expect(backend.stored.single.notificationSettings.stopButton, 'Stop');
  });

  test('reconcile 在关闭时返回 false 并清空已排闹钟', () async {
    await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ]);
    expect(backend.stored, isNotEmpty);

    await AlarmService.setEnabled(false);
    await AlarmService.debugSettled();
    final active = await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ]);
    expect(active, isFalse);
    expect(backend.stored, isEmpty);
  });

  test('status 忽略测试响铃槽位，并在没有未来闹钟时返回零', () async {
    await AlarmService.testRing(title: '测试', body: '内容', stopButton: '停止');
    expect(backend.stored.single.id, AlarmService.testAlarmId);
    expect((await AlarmService.status()).count, 0);

    final slot = DateTime.now().add(const Duration(hours: 2));
    await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: slot, title: 'T', body: 'B'),
    ]);
    final status = await AlarmService.status();
    expect(status.count, 1);
    expect(status.nextAt, slot);
  });

  test('testRing 关闭开关时也能响一次，且不改变用户偏好', () async {
    await AlarmService.setEnabled(false);
    await AlarmService.debugSettled();
    backend.stored.clear();
    final at = DateTime.now().add(const Duration(seconds: 5));

    final ok = await AlarmService.testRing(
      title: '测试',
      body: '内容',
      stopButton: '停止',
      at: at,
    );

    expect(ok, isTrue);
    expect(await AlarmService.isEnabled(), isFalse);
    expect(backend.stored.single.id, AlarmService.testAlarmId);
    expect(backend.stored.single.dateTime, at);
    expect(backend.stored.single.notificationSettings.stopButton, '停止');
  });

  test('reconcile 在开关关闭时也不取消临时测试响铃', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AlarmService.debugPrefKey: false,
    });
    AlarmService.debugReset();
    AlarmService.debugForceNative = true;
    backend = _FakeAlarmBackend();
    AlarmService.backend = backend;
    await AlarmService.init();
    await AlarmService.testRing(
      title: '测试',
      body: '内容',
      at: DateTime.now().add(const Duration(seconds: 5)),
    );

    final active = await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ]);

    expect(active, isFalse);
    expect(backend.stored.map((a) => a.id), <int>[AlarmService.testAlarmId]);
    expect(backend.stopAllCalls, 1, reason: '只为启动时的清理调用过一次');
  });

  test('reconcile 在开启时保留测试响铃并清理其他多余闹钟', () async {
    await AlarmService.testRing(
      title: '测试',
      body: '内容',
      at: DateTime.now().add(const Duration(seconds: 5)),
    );
    backend.stored.add(_settings(777777, future));

    final active = await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ]);

    expect(active, isTrue);
    expect(
      backend.stored.map((a) => a.id),
      unorderedEquals(<int>[AlarmService.testAlarmId, _todoAlarmId]),
    );
  });

  test('精确闹钟权限不可用时不排程、reconcile 返回 false 且清理残留闹钟', () async {
    backend.stored.add(_settings(_todoAlarmId, future));
    backend.stored.add(_settings(AlarmService.testAlarmId, future));
    AlarmService.canScheduleExactAlarms = () async => false;

    await AlarmService.scheduleAlarm(
      id: 9,
      type: 'todo',
      dateTime: future,
      title: 'T',
      body: 'B',
    );
    expect(backend.setCalls, isEmpty);

    final active = await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ]);
    expect(active, isFalse);
    expect(backend.setCalls, isEmpty);
    expect(backend.stored.map((a) => a.id), <int>[AlarmService.testAlarmId]);

    // 即使存储里仍有未来闹钟，权限不可用时 status 也不将其报为 active。
    backend.stored.add(_settings(_todoAlarmId, future));
    final status = await AlarmService.status();
    expect(status.count, 0);
    expect(status.nextAt, isNull);

    final testOk = await AlarmService.testRing(title: '测试', body: '内容');
    expect(testOk, isFalse);
    expect(backend.setCalls, isEmpty);
  });

  test('exactAlarmAllowed=false 或插件拒绝 set 时 reconcile 返回 false', () async {
    final denied = await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ], exactAlarmAllowed: false);
    expect(denied, isFalse);
    expect(backend.setCalls, isEmpty);

    backend.acceptSet = false;
    final rejected = await AlarmService.reconcile([
      AlarmRequest(id: _todoAlarmId, dateTime: future, title: 'T', body: 'B'),
    ]);
    expect(rejected, isFalse);
    expect(backend.setCalls, <int>[_todoAlarmId]);
    expect(backend.stored, isEmpty);
  });

  test('reconcile 部分闹钟 set 失败时撤回已排闹钟并返回 false', () async {
    const firstId = _todoAlarmId;
    const secondId = _todoAlarmId + 1;
    const thirdId = _todoAlarmId + 2;
    await AlarmService.testRing(
      title: '测试',
      body: '内容',
      at: DateTime.now().add(const Duration(seconds: 5)),
    );
    backend.setCalls.clear();
    backend.rejectIds.add(secondId);

    final active = await AlarmService.reconcile([
      AlarmRequest(id: firstId, dateTime: future, title: 'T1', body: 'B1'),
      AlarmRequest(id: secondId, dateTime: future, title: 'T2', body: 'B2'),
      AlarmRequest(id: thirdId, dateTime: future, title: 'T3', body: 'B3'),
    ]);

    expect(active, isFalse);
    expect(backend.setCalls, <int>[firstId, secondId]);
    expect(
      backend.stored.map((a) => a.id),
      <int>[AlarmService.testAlarmId],
      reason: '部分失败时已排的普通闹钟必须撤回，避免和回退的普通通知双响，同时保留测试响铃',
    );
  });

  test('AndroidManifest 只保留 SCHEDULE_EXACT_ALARM 并移除 USE_EXACT_ALARM', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final scheduleTag = RegExp(
      r'<uses-permission[^>]*android:name="android\.permission\.SCHEDULE_EXACT_ALARM"[^>]*/>',
    ).firstMatch(manifest);
    expect(scheduleTag, isNotNull);
    expect(scheduleTag!.group(0), isNot(contains('tools:node="remove"')));

    final useExactMatches = RegExp(
      r'<uses-permission[^>]*android:name="android\.permission\.USE_EXACT_ALARM"[^>]*/>',
    ).allMatches(manifest).toList();
    expect(useExactMatches, hasLength(1));
    expect(useExactMatches.single.group(0), contains('tools:node="remove"'));
    expect(manifest, contains('xmlns:tools="http://schemas.android.com/tools"'));
  });
}
