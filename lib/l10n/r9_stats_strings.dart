import 'dart:ui' show Locale;

/// Local statistics and review copy (Simplified Chinese and English).
class R9StatsStrings {
  const R9StatsStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get title => _t('统计与复盘', 'Review & stats');
  String get periodDay => _t('日', 'Day');
  String get periodWeek => _t('周', 'Week');
  String get periodMonth => _t('月', 'Month');
  String get loading => _t('加载中…', 'Loading…');
  String get loadFailed => _t('统计加载失败', 'Could not load stats');
  String get completedTitle => _t('本期完成', 'Completed');
  String completedDetail(int todos, int occurrences) => _en
      ? '$todos to-dos · $occurrences recurring'
      : '待办 $todos 项 · 重复 $occurrences 次';
  String get dueTitle => _t('本期到期任务', 'Due this period');
  String dueDetail(int completed, int total) => _en
      ? '$completed of $total completed'
      : '已完成 $completed / $total 项';
  String get rateTitle => _t('任务完成率', 'Completion rate');
  String get noDue => _t('本期没有到期任务', 'No deadlines this period');
  String get effortTitle => _t('完成工作量', 'Effort completed');
  String get effortNone => _t('未估算', 'Not estimated');
  String effortDetail(int estimated, int completed) => _en
      ? '$estimated of $completed with an estimate'
      : '$completed 项中 $estimated 项已估算';
  String get effortNoEstimate => _t(
    '本期完成的任务都没有估算时长',
    'No completed items had an estimate',
  );
  String effortValue(int minutes) {
    if (minutes <= 0) return effortNone;
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (_en) {
      if (hours == 0) return '$rest min';
      if (rest == 0) return '${hours}h';
      return '${hours}h ${rest}m';
    }
    if (hours == 0) return '$rest 分钟';
    if (rest == 0) return '$hours 小时';
    return '$hours 小时 $rest 分钟';
  }
  String get overdueNow => _t('当前逾期', 'Overdue now');
  String get backlogNow => _t('当前未完成积压', 'Open backlog');
  String get countUnit => _t('项', '');
  String count(int value) => _en ? '$value' : '$value 项';
  String get completionTrendDay => _t('近 7 天完成', 'Completed · last 7 days');
  String get completionTrendWeek => _t('近 8 周完成', 'Completed · last 8 weeks');
  String get completionTrendMonth => _t('近 6 个月完成', 'Completed · last 6 months');
  String get overdueTrend => _t('近 14 天逾期与积压', 'Overdue & backlog · last 14 days');
  String get overdueLegend => _t('逾期', 'Overdue');
  String get backlogLegend => _t('积压', 'Backlog');
  String get localNote => _t(
    '仅在本机汇总，不上传服务器。完成率按截止日落在本期的非重复任务计算。',
    'Aggregated on this device only. Completion rate uses non-recurring to-dos due in the period.',
  );
}
