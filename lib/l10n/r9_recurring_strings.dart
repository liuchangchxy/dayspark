import 'dart:ui' show Locale;

/// Recurring-items management copy (Simplified Chinese and English).
///
/// The page lists every repeating to-do and event with its frequency, next
/// occurrence and end condition, and offers pause/resume/end actions.
class R9RecurringStrings {
  const R9RecurringStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get title => _t('重复管理', 'Repeating items');
  String get intro => _t(
    '集中查看全部重复待办与重复日程。暂停后不再出现在今日、日历与提醒中；结束会保留历史。',
    'Review every repeating to-do and event. Paused series stay out of Today, Calendar and reminders; ending keeps their history.',
  );
  String get loading => _t('加载中…', 'Loading…');
  String get loadFailed => _t('重复任务加载失败', 'Could not load repeating items');
  String get emptyTitle => _t('还没有重复任务', 'No repeating items yet');
  String get emptyBody => _t(
    '在待办或日程中设置重复后，会集中显示在这里。',
    'Set a repeat rule on a to-do or event and it will appear here.',
  );

  String get sectionActive => _t('进行中', 'Active');
  String get sectionPaused => _t('已暂停', 'Paused');
  String get sectionReview => _t('需要确认', 'Needs review');
  String get sectionEnded => _t('已结束', 'Ended');

  String get statusActive => _t('进行中', 'Active');
  String get statusPaused => _t('已暂停', 'Paused');
  String get statusEnded => _t('已结束', 'Ended');
  String get statusNeedsConfirmation => _t('需确认', 'Needs confirmation');
  String get statusUnsupported => _t('不支持', 'Unsupported');

  String get rawRuleLabel => _t('原始规则', 'Raw rule');
  String get frequencyLabel => _t('频率', 'Frequency');
  String get nextLabel => _t('下次', 'Next');
  String get endLabel => _t('结束', 'Ends');
  String get noNext => _t('无后续', 'No upcoming');
  String get endNever => _t('永不', 'Never');
  String get endUnknown => _t('未知', 'Unknown');
  String endCount(int count) => _t('共 $count 次', '$count times');
  String endUntil(String date) => _t('至 $date', 'Until $date');

  String get legacyNote => _t(
    '旧版重复规则尚未确认时间语义；这里不会猜测时区或规则，也不能暂停或结束。',
    'This imported repeat rule has not been confirmed; its time zone and rule are never guessed here, and it cannot be paused or ended.',
  );
  String get unsupportedNote => _t(
    '这条重复规则包含当前版本不支持的写法，只能查看。',
    'This repeat rule uses parts this version does not support; it can only be viewed.',
  );

  String get select => _t('选择', 'Select');
  String get doneSelecting => _t('完成', 'Done');
  String get cancel => _t('取消', 'Cancel');
  String get edit => _t('编辑', 'Edit');
  String get pause => _t('暂停', 'Pause');
  String get resume => _t('恢复', 'Resume');
  String get endSeries => _t('结束系列', 'End series');

  String selected(int count) => _t('已选 $count 项', '$count selected');

  String get endTodoTitle => _t('结束这个系列？', 'End this series?');
  String get endTodoBody => _t(
    '系列停止产生新的发生，已经完成的记录保留。结束不可撤销，但之后可以编辑规则继续延长。',
    'The series stops producing new occurrences and completed records stay. Ending cannot be undone, but the rule can be extended later.',
  );
  String get endEventTitle => _t('结束这个日程系列？', 'End this event series?');
  String get endEventBody => _t(
    '只保留到现在的发生，之后不再出现新的日程。此操作不能撤销。',
    'Occurrences up to now stay; no new events will appear. This cannot be undone.',
  );
  String get confirmEnd => _t('结束系列', 'End series');
  String batchEndTitle(int count) =>
      _t('结束选中的 $count 个系列？', 'End $count selected series?');
  String get batchEndBody => _t(
    '选中的待办与日程会停止产生新的发生；已完成的历史记录保留。此操作不能撤销。',
    'Selected to-dos and events stop producing new occurrences; completed history stays. This cannot be undone.',
  );

  String get endedKept => _t('系列已结束；历史记录已保留', 'Series ended; history kept');
  String get endedDeleted => _t(
    '系列没有剩余发生，已移到回收站',
    'No occurrences remained; series moved to Trash',
  );
  String get pausedOne => _t('已暂停这个系列', 'Series paused');
  String get resumedOne => _t('已恢复这个系列', 'Series resumed');
  String pausedCount(int count) =>
      _t('已暂停 $count 个系列', 'Paused $count series');
  String resumedCount(int count) =>
      _t('已恢复 $count 个系列', 'Resumed $count series');
  String endedCount(int count, int deleted) => deleted > 0
      ? _t(
          '已结束 $count 个系列，其中 $deleted 个移到回收站',
          'Ended $count series; $deleted moved to Trash',
        )
      : _t('已结束 $count 个系列', 'Ended $count series');
  String partialFailed(int succeeded, int failed) =>
      _t('成功 $succeeded 个，失败 $failed 个', '$succeeded done, $failed failed');
  String get actionFailed => _t('操作没有完成，请重试', 'That did not complete. Retry.');
}
