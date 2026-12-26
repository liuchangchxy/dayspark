import 'dart:convert';

import 'package:charset/charset.dart';
import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:excel_plus/excel_plus.dart';

import 'tabular_import_model.dart';

/// Which logical field a header cell names.
enum _Column {
  title,
  date,
  time,
  reminder,
  description,
  priority,
  status,
  completed,
  effort,
  tags,
  subtasks,
}

/// Header aliases, keyed by [_normalizeHeader] output (lowercase, no
/// whitespace, punctuation, or parenthetical notes).
const Map<String, _Column> _headerAliases = {
  // title
  '标题': _Column.title,
  '名称': _Column.title,
  '任务': _Column.title,
  '待办': _Column.title,
  '待办事项': _Column.title,
  '事项': _Column.title,
  '任务名称': _Column.title,
  '待办名称': _Column.title,
  '标题名称': _Column.title,
  '事件标题': _Column.title,
  '事件内容': _Column.title,
  'title': _Column.title,
  'summary': _Column.title,
  'name': _Column.title,
  'task': _Column.title,
  'todo': _Column.title,
  'subject': _Column.title,
  'taskname': _Column.title,
  'todoname': _Column.title,
  // due date
  '日期': _Column.date,
  '截止日期': _Column.date,
  '到期日': _Column.date,
  '到期日期': _Column.date,
  '截止': _Column.date,
  '截止日': _Column.date,
  '截止时间': _Column.date,
  '待办日期': _Column.date,
  '计划日期': _Column.date,
  'date': _Column.date,
  'due': _Column.date,
  'duedate': _Column.date,
  'deadline': _Column.date,
  'dueat': _Column.date,
  'duedatetime': _Column.date,
  // time of day
  '时间': _Column.time,
  '时刻': _Column.time,
  '具体时间': _Column.time,
  '截止时刻': _Column.time,
  'time': _Column.time,
  'duetime': _Column.time,
  'timeofday': _Column.time,
  // reminder
  '提醒': _Column.reminder,
  '提醒时间': _Column.reminder,
  '提前提醒': _Column.reminder,
  '提醒提前': _Column.reminder,
  '提醒提前时间': _Column.reminder,
  'reminder': _Column.reminder,
  'remind': _Column.reminder,
  'remindertime': _Column.reminder,
  'remindbefore': _Column.reminder,
  'alert': _Column.reminder,
  // description
  '描述': _Column.description,
  '备注': _Column.description,
  '说明': _Column.description,
  '详情': _Column.description,
  '详细描述': _Column.description,
  '内容描述': _Column.description,
  'description': _Column.description,
  'desc': _Column.description,
  'notes': _Column.description,
  'note': _Column.description,
  'details': _Column.description,
  'detail': _Column.description,
  'memo': _Column.description,
  // priority
  '优先级': _Column.priority,
  '重要程度': _Column.priority,
  '紧急程度': _Column.priority,
  '重要级别': _Column.priority,
  'priority': _Column.priority,
  'prio': _Column.priority,
  'importance': _Column.priority,
  // status
  '状态': _Column.status,
  'status': _Column.status,
  'state': _Column.status,
  // completed flag
  '是否完成': _Column.completed,
  '已完成': _Column.completed,
  '完成': _Column.completed,
  '完成状态': _Column.completed,
  '是否已完成': _Column.completed,
  'completed': _Column.completed,
  'done': _Column.completed,
  'isdone': _Column.completed,
  'finished': _Column.completed,
  // effort
  '工作量': _Column.effort,
  '预计时长': _Column.effort,
  '预计耗时': _Column.effort,
  '预计用时': _Column.effort,
  '时长': _Column.effort,
  '耗时': _Column.effort,
  '预计分钟': _Column.effort,
  '分钟数': _Column.effort,
  'effort': _Column.effort,
  'effortminutes': _Column.effort,
  'estimate': _Column.effort,
  'estimatedminutes': _Column.effort,
  'minutes': _Column.effort,
  'duration': _Column.effort,
  // tags
  '标签': _Column.tags,
  '分类': _Column.tags,
  '分类标签': _Column.tags,
  '标签分类': _Column.tags,
  '类别': _Column.tags,
  'tags': _Column.tags,
  'tag': _Column.tags,
  'category': _Column.tags,
  'categories': _Column.tags,
  'labels': _Column.tags,
  'label': _Column.tags,
  // subtasks
  '子任务': _Column.subtasks,
  '子待办': _Column.subtasks,
  '检查项': _Column.subtasks,
  '子项': _Column.subtasks,
  '清单': _Column.subtasks,
  '子任务列表': _Column.subtasks,
  'subtasks': _Column.subtasks,
  'subtask': _Column.subtasks,
  'checklist': _Column.subtasks,
  'steps': _Column.subtasks,
  'step': _Column.subtasks,
  'children': _Column.subtasks,
};

/// Parses Excel (.xlsx/.xls) and CSV bytes into validated, canonical rows.
///
/// Pure: it never touches the database or the clock. The same data produces
/// the same [ParsedTabularImport.sourceHash] whether it arrives as CSV or as
/// xlsx, which is what lets the checkpoint recognise a re-import.
class TabularImportParser {
  const TabularImportParser._();

  static ParsedTabularImport parseBytes(List<int> bytes, {String? fileName}) {
    if (bytes.isEmpty) {
      throw const TabularImportFormatException('empty file');
    }
    final extension = _extensionOf(fileName);
    final bool excel;
    if (extension == 'xlsx' || extension == 'xls') {
      excel = true;
    } else if (extension == 'csv' || extension == 'txt' || extension == 'tsv') {
      excel = false;
    } else {
      excel = _looksLikeExcel(bytes);
    }
    return excel ? _parseExcel(bytes) : _parseCsv(bytes);
  }

  static String? _extensionOf(String? fileName) {
    if (fileName == null) return null;
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return null;
    return fileName.substring(dot + 1).toLowerCase();
  }

  /// ZIP local header (`PK`) or legacy OLE compound file magic.
  static bool _looksLikeExcel(List<int> bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07)) {
      return true;
    }
    const ole = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
    if (bytes.length >= ole.length) {
      var matches = true;
      for (var i = 0; i < ole.length; i++) {
        if (bytes[i] != ole[i]) {
          matches = false;
          break;
        }
      }
      if (matches) return true;
    }
    return false;
  }

  static ParsedTabularImport _parseCsv(List<int> bytes) {
    final text = _decodeCsvText(bytes);
    final List<List<dynamic>> decoded;
    try {
      decoded = Csv(autoDetect: true, skipEmptyLines: true).decode(text);
    } catch (error) {
      throw TabularImportFormatException('csv: $error');
    }
    final grid = <List<_RawCell>>[
      for (final row in decoded)
        <_RawCell>[for (final cell in row) _RawCell(text: cell?.toString() ?? '')],
    ];
    return _parseGrid(grid, format: 'csv');
  }

  /// Decodes CSV bytes: UTF-8 (with or without BOM), UTF-16 with BOM, and
  /// GBK — the encoding Excel on a Chinese Windows writes by default.
  static String _decodeCsvText(List<int> bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3));
    }
    if (bytes.length >= 2 &&
        ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
            (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
      return utf16.decode(bytes);
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return gbk.decode(bytes, allowMalformed: true);
    }
  }

  static ParsedTabularImport _parseExcel(List<int> bytes) {
    final Excel excel;
    try {
      excel = Excel.decodeBytes(bytes);
    } catch (error) {
      throw TabularImportFormatException('xlsx: $error');
    }
    List<List<_RawCell>>? grid;
    try {
      for (final sheet in excel.tables.values) {
        final rows = sheet.rows;
        if (rows.isEmpty) continue;
        final candidate = <List<_RawCell>>[
          for (final row in rows)
            <_RawCell>[
              for (final data in row) _RawCell.fromCellValue(data?.value),
            ],
        ];
        if (candidate.any((row) => row.any((cell) => !cell.isEmpty))) {
          grid = candidate;
          break;
        }
      }
    } catch (error) {
      throw TabularImportFormatException('xlsx: $error');
    }
    if (grid == null) {
      throw const TabularImportFormatException('xlsx: empty workbook');
    }
    return _parseGrid(grid, format: 'xlsx');
  }

  static ParsedTabularImport _parseGrid(
    List<List<_RawCell>> grid, {
    required String format,
  }) {
    var headerIndex = -1;
    var columns = <_Column, int>{};
    final scanLimit = grid.length < 10 ? grid.length : 10;
    for (var i = 0; i < scanLimit; i++) {
      final row = grid[i];
      if (row.every((cell) => cell.isEmpty)) continue;
      final mapped = _mapHeader(row);
      if (mapped.containsKey(_Column.title)) {
        headerIndex = i;
        columns = mapped;
        break;
      }
    }
    if (headerIndex < 0) {
      throw const TabularImportFormatException('no title column in header');
    }

    final rows = <TabularImportRow>[];
    final failures = <TabularImportFailure>[];
    for (var i = headerIndex + 1; i < grid.length; i++) {
      final cells = grid[i];
      if (cells.every((cell) => cell.isEmpty)) continue;
      final rowNumber = i + 1;
      final outcome = _parseRow(cells, columns, rowNumber);
      if (outcome.failure != null) {
        failures.add(outcome.failure!);
      } else {
        rows.add(outcome.row!);
      }
    }

    // Identical rows in one file are distinct tasks; occurrence keeps their
    // import identities apart while staying stable across re-imports.
    final seen = <String, int>{};
    final withOccurrence = <TabularImportRow>[];
    for (final row in rows) {
      final hash = row.contentHash;
      final occurrence = seen[hash] ?? 0;
      seen[hash] = occurrence + 1;
      withOccurrence.add(row.withOccurrence(occurrence));
    }

    final digest = sha256.convert(
      utf8.encode(withOccurrence.map((row) => row.canonicalJson).join('\n')),
    );
    return ParsedTabularImport(
      format: format,
      rows: withOccurrence,
      failures: failures,
      sourceHash: digest.toString(),
    );
  }

  static Map<_Column, int> _mapHeader(List<_RawCell> row) {
    final mapped = <_Column, int>{};
    for (var i = 0; i < row.length; i++) {
      final raw = row[i].text;
      if (raw.trim().isEmpty) continue;
      final column = _headerAliases[_normalizeHeader(raw)];
      if (column != null) mapped.putIfAbsent(column, () => i);
    }
    return mapped;
  }

  static String _normalizeHeader(String raw) {
    var value = raw.trim().toLowerCase();
    value = value.replaceAll(RegExp(r'[（(][^)）]*[)）]'), '');
    value = value.replaceAll(RegExp(r'[\s_\-*/\\*＊:：]+'), '');
    return value;
  }

  static _RowOutcome _parseRow(
    List<_RawCell> cells,
    Map<_Column, int> columns,
    int rowNumber,
  ) {
    _RawCell cell(_Column column) {
      final index = columns[column];
      if (index == null || index < 0 || index >= cells.length) {
        return const _RawCell();
      }
      return cells[index];
    }

    final summary = cell(_Column.title).text.trim();
    try {
      if (summary.isEmpty) {
        throw _RowError(TabularImportFailureReason.emptyTitle, '');
      }

      final descriptionText = cell(_Column.description).text.trim();
      final description = descriptionText.isEmpty ? null : descriptionText;

      // Date and time of day.
      final dateCell = cell(_Column.date);
      DateTime? dueDate;
      var dateHasTime = false;
      if (dateCell.date != null) {
        final value = dateCell.date!;
        dueDate = DateTime(
          value.year,
          value.month,
          value.day,
          value.hour,
          value.minute,
          value.second,
        );
        dateHasTime =
            value.hour != 0 || value.minute != 0 || value.second != 0;
      } else {
        final dateText = dateCell.text.trim();
        if (dateText.isNotEmpty) {
          final parsed = _parseDateText(dateText);
          if (parsed == null) {
            throw _RowError(TabularImportFailureReason.badDate, summary);
          }
          dueDate = parsed.date;
          dateHasTime = parsed.hasTime;
        }
      }

      final timeCell = cell(_Column.time);
      var dueHasTime = dateHasTime;
      if (!timeCell.isEmpty) {
        final time = _parseTimeCell(timeCell);
        if (time == null) {
          throw _RowError(TabularImportFailureReason.badTime, summary);
        }
        if (dueDate == null) {
          throw _RowError(TabularImportFailureReason.timeWithoutDate, summary);
        }
        if (dateHasTime &&
            (dueDate.hour != time.hour || dueDate.minute != time.minute)) {
          throw _RowError(TabularImportFailureReason.timeConflict, summary);
        }
        dueDate = DateTime(
          dueDate.year,
          dueDate.month,
          dueDate.day,
          time.hour,
          time.minute,
        );
        dueHasTime = true;
      }

      final priority = _parsePriority(cell(_Column.priority), summary);

      var status = TabularImportRowStatus.open;
      final statusCell = cell(_Column.status);
      final completedCell = cell(_Column.completed);
      if (!statusCell.isEmpty) {
        final parsed = _parseStatus(statusCell, summary);
        if (parsed == null) {
          throw _RowError(TabularImportFailureReason.badStatus, summary);
        }
        status = parsed;
      } else if (!completedCell.isEmpty) {
        final parsed = _parseCompleted(completedCell, summary);
        if (parsed == null) {
          throw _RowError(TabularImportFailureReason.badStatus, summary);
        }
        status = parsed;
      }

      final effortMinutes = _parseEffort(cell(_Column.effort), summary);
      final tags = _parseTags(cell(_Column.tags));
      final subtasks = _parseSubtasks(cell(_Column.subtasks));
      final reminders = _parseReminders(
        cell(_Column.reminder).text,
        dueDate,
        summary,
      );

      return _RowOutcome.ok(
        TabularImportRow(
          row: rowNumber,
          summary: summary,
          description: description,
          dueDate: dueDate,
          dueHasTime: dueHasTime,
          priority: priority,
          status: status,
          effortMinutes: effortMinutes,
          tags: tags,
          subtasks: subtasks,
          reminders: reminders,
        ),
      );
    } on _RowError catch (error) {
      return _RowOutcome.fail(
        TabularImportFailure(
          row: rowNumber,
          summary: summary,
          reason: error.reason,
        ),
      );
    }
  }

  static final RegExp _datePattern = RegExp(
    r'^(\d{4})[.\-/年](\d{1,2})[.\-/月](\d{1,2})日?'
    r'(?:[ T](\d{1,2})[:：时点](\d{1,2})(?:[:：分](\d{1,2})秒?)?)?$',
  );
  static final RegExp _compactDatePattern = RegExp(r'^(\d{4})(\d{2})(\d{2})$');

  static ({DateTime date, bool hasTime})? _parseDateText(String text) {
    final match = _datePattern.firstMatch(text) ?? _compactDatePattern.firstMatch(text);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    if (year < 1900 || year > 2200) return null;
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    final hourRaw = match.group(4);
    final minuteRaw = match.group(5);
    if (hourRaw == null && minuteRaw == null) {
      return (date: date, hasTime: false);
    }
    final hour = int.parse(hourRaw!);
    final minute = int.parse(minuteRaw!);
    if (hour > 23 || minute > 59) return null;
    final secondRaw = match.group(6);
    final second = secondRaw == null ? 0 : int.parse(secondRaw);
    if (second > 59) return null;
    return (
      date: DateTime(year, month, day, hour, minute, second),
      hasTime: true,
    );
  }

  static final RegExp _colonTime = RegExp(
    r'^(\d{1,2})[:：](\d{2})(?:[:：]\d{2})?$',
  );
  static final RegExp _chineseTime = RegExp(r'^(\d{1,2})[点时](?:(\d{1,2})分?)?$');
  static final RegExp _compactTime = RegExp(r'^(\d{1,2})(\d{2})$');
  static final RegExp _hourOnly = RegExp(r'^(\d{1,2})$');

  static ({int hour, int minute})? _parseTimeText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    int? hour;
    int? minute;
    final colon = _colonTime.firstMatch(trimmed);
    if (colon != null) {
      hour = int.parse(colon.group(1)!);
      minute = int.parse(colon.group(2)!);
    } else {
      final chinese = _chineseTime.firstMatch(trimmed);
      if (chinese != null) {
        hour = int.parse(chinese.group(1)!);
        minute = chinese.group(2) == null ? 0 : int.parse(chinese.group(2)!);
      } else {
        final compact = _compactTime.firstMatch(trimmed);
        if (compact != null) {
          hour = int.parse(compact.group(1)!);
          minute = int.parse(compact.group(2)!);
        } else {
          final hourOnly = _hourOnly.firstMatch(trimmed);
          if (hourOnly != null) {
            hour = int.parse(hourOnly.group(1)!);
            minute = 0;
          }
        }
      }
    }
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return (hour: hour, minute: minute);
  }

  static ({int hour, int minute})? _parseTimeCell(_RawCell cell) {
    if (cell.time != null) return cell.time;
    final number = cell.number;
    if (number != null) {
      if (number >= 0 && number < 1) {
        final totalMinutes = (number * 24 * 60).round();
        if (totalMinutes >= 1440) return (hour: 23, minute: 59);
        return (hour: totalMinutes ~/ 60, minute: totalMinutes % 60);
      }
      if (number == number.roundToDouble()) {
        final value = number.round();
        if (value >= 0 && value <= 23) return (hour: value, minute: 0);
        if (value >= 100 && value <= 2359) {
          final hour = value ~/ 100;
          final minute = value % 100;
          if (hour <= 23 && minute <= 59) return (hour: hour, minute: minute);
        }
      }
      return null;
    }
    return _parseTimeText(cell.text);
  }

  static int _parsePriority(_RawCell cell, String summary) {
    if (cell.isEmpty) return 0;
    final number = cell.number;
    if (number != null) {
      if (number == number.roundToDouble() &&
          number >= 0 &&
          number <= 3) {
        return number.toInt();
      }
      throw _RowError(TabularImportFailureReason.badPriority, summary);
    }
    final text = cell.text.trim();
    if (text.isEmpty) return 0;
    final numeric = int.tryParse(text);
    if (numeric != null) {
      if (numeric >= 0 && numeric <= 3) return numeric;
      throw _RowError(TabularImportFailureReason.badPriority, summary);
    }
    switch (text.toLowerCase()) {
      case '无':
      case '没有':
      case 'none':
        return 0;
      case '低':
      case '低优先级':
      case 'low':
        return 1;
      case '中':
      case '中优先级':
      case '普通':
      case '正常':
      case 'medium':
      case 'normal':
        return 2;
      case '高':
      case '高优先级':
      case '重要':
      case '紧急':
      case 'high':
      case 'urgent':
        return 3;
    }
    throw _RowError(TabularImportFailureReason.badPriority, summary);
  }

  static TabularImportRowStatus? _parseStatus(_RawCell cell, String summary) {
    if (cell.boolean != null) {
      return cell.boolean!
          ? TabularImportRowStatus.completed
          : TabularImportRowStatus.open;
    }
    final text = cell.text.trim();
    if (text.isEmpty) return null;
    switch (text.toLowerCase()) {
      case 'needs-action':
      case 'needsaction':
      case 'open':
      case 'todo':
      case '未完成':
      case '待办':
      case '待处理':
      case '未开始':
      case '进行中':
      case 'active':
        return TabularImportRowStatus.open;
      case 'completed':
      case 'complete':
      case 'done':
      case 'finished':
      case '已完成':
      case '完成':
      case '已办':
        return TabularImportRowStatus.completed;
      case 'cancelled':
      case 'canceled':
      case '已取消':
      case '取消':
      case '作废':
        return TabularImportRowStatus.cancelled;
    }
    throw _RowError(TabularImportFailureReason.badStatus, summary);
  }

  static TabularImportRowStatus? _parseCompleted(
    _RawCell cell,
    String summary,
  ) {
    if (cell.boolean != null) {
      return cell.boolean!
          ? TabularImportRowStatus.completed
          : TabularImportRowStatus.open;
    }
    final number = cell.number;
    if (number != null) {
      if (number == 1) return TabularImportRowStatus.completed;
      if (number == 0) return TabularImportRowStatus.open;
      throw _RowError(TabularImportFailureReason.badStatus, summary);
    }
    final text = cell.text.trim();
    if (text.isEmpty) return null;
    switch (text.toLowerCase()) {
      case 'yes':
      case 'true':
      case '1':
      case 'y':
      case '是':
      case '已完成':
      case '完成':
      case '√':
      case '✓':
      case '✔':
      case 'done':
        return TabularImportRowStatus.completed;
      case 'no':
      case 'false':
      case '0':
      case 'n':
      case '否':
      case '未完成':
      case '待办':
      case '未开始':
      case 'open':
        return TabularImportRowStatus.open;
    }
    throw _RowError(TabularImportFailureReason.badStatus, summary);
  }

  static final RegExp _effortPattern = RegExp(
    r'^(\d+(?:\.\d+)?)\s*(分钟|分|min|mins|m|小时|时|h|hr|hours?)?$',
    caseSensitive: false,
  );

  static int? _parseEffort(_RawCell cell, String summary) {
    if (cell.isEmpty) return null;
    final number = cell.number;
    if (number != null) {
      if (number == number.roundToDouble() && number >= 0) {
        final value = number.toInt();
        return value == 0 ? null : value;
      }
      throw _RowError(TabularImportFailureReason.badEffort, summary);
    }
    final text = cell.text.trim();
    if (text.isEmpty) return null;
    final match = _effortPattern.firstMatch(text);
    if (match == null) {
      throw _RowError(TabularImportFailureReason.badEffort, summary);
    }
    final value = double.parse(match.group(1)!);
    final unit = (match.group(2) ?? '').toLowerCase();
    final isHours = unit == '小时' ||
        unit == '时' ||
        unit == 'h' ||
        unit == 'hr' ||
        unit == 'hour' ||
        unit == 'hours';
    final minutes = (value * (isHours ? 60 : 1)).round();
    if (minutes <= 0) return null;
    return minutes;
  }

  static final RegExp _tagSeparator = RegExp(r'[;；,，、|]+');

  static List<String> _parseTags(_RawCell cell) {
    final text = cell.text.trim();
    if (text.isEmpty) return const [];
    final seen = <String>{};
    final tags = <String>[];
    for (final part in text.split(_tagSeparator)) {
      var name = part.trim();
      while (name.startsWith('#')) {
        name = name.substring(1).trim();
      }
      if (name.isEmpty) continue;
      if (name.length > 50) name = name.substring(0, 50);
      if (seen.add(name)) tags.add(name);
    }
    return tags;
  }

  static final RegExp _subtaskSeparator = RegExp(
    r'\[end\]|[\r\n]+|[;；|]+',
    caseSensitive: false,
  );
  static final RegExp _listMarker = RegExp(r'^[-*•]\s*');
  static final RegExp _checkboxMarker = RegExp(r'^\[( |x|X)\]\s*');

  static List<TabularSubtask> _parseSubtasks(_RawCell cell) {
    final text = cell.text.trim();
    if (text.isEmpty) return const [];
    final subtasks = <TabularSubtask>[];
    for (final raw in text.split(_subtaskSeparator)) {
      var item = raw.trim();
      if (item.isEmpty) continue;
      item = item.replaceFirst(_listMarker, '');
      var completed = false;
      final checkbox = _checkboxMarker.firstMatch(item);
      if (checkbox != null) {
        completed = checkbox.group(1)!.toLowerCase() == 'x';
        item = item.substring(checkbox.end).trim();
      } else if (item.startsWith('☑') || item.startsWith('✓') || item.startsWith('✔')) {
        completed = true;
        item = item.substring(1).trim();
      } else if (item.startsWith('☐')) {
        item = item.substring(1).trim();
      }
      if (item.isEmpty) continue;
      subtasks.add(TabularSubtask(summary: item, completed: completed));
    }
    return subtasks;
  }

  static final RegExp _reminderSeparator = RegExp(r'[;；|、]+');
  static final RegExp _reminderOffsetPattern = RegExp(
    r'^(?:提前\s*|-?\s*)(\d+(?:\.\d+)?)\s*(分钟|分|min|mins|m|小时|时|h|hr|hours?|天|d)$',
    caseSensitive: false,
  );

  static List<DateTime> _parseReminders(
    String raw,
    DateTime? dueDate,
    String summary,
  ) {
    if (raw.trim().isEmpty) return const [];
    final triggers = <DateTime>[];
    for (final token in raw.split(_reminderSeparator)) {
      final text = token.trim();
      if (text.isEmpty) continue;
      final time = _parseTimeText(text);
      if (time != null) {
        if (dueDate == null) {
          throw _RowError(
            TabularImportFailureReason.reminderWithoutDate,
            summary,
          );
        }
        triggers.add(
          DateTime(
            dueDate.year,
            dueDate.month,
            dueDate.day,
            time.hour,
            time.minute,
          ),
        );
        continue;
      }
      final offset = _parseReminderOffset(text);
      if (offset != null) {
        if (dueDate == null) {
          throw _RowError(
            TabularImportFailureReason.reminderWithoutDate,
            summary,
          );
        }
        triggers.add(dueDate.subtract(offset));
        continue;
      }
      throw _RowError(TabularImportFailureReason.badReminder, summary);
    }
    final unique = <int, DateTime>{
      for (final trigger in triggers) trigger.millisecondsSinceEpoch: trigger,
    }.values.toList()..sort();
    return unique;
  }

  static Duration? _parseReminderOffset(String text) {
    final match = _reminderOffsetPattern.firstMatch(text);
    if (match == null) return null;
    final value = double.parse(match.group(1)!);
    final unit = match.group(2)!.toLowerCase();
    final double minutes;
    if (unit == '小时' || unit == '时' || unit == 'h' || unit == 'hr' || unit == 'hour' || unit == 'hours') {
      minutes = value * 60;
    } else if (unit == '天' || unit == 'd') {
      minutes = value * 24 * 60;
    } else {
      minutes = value;
    }
    final rounded = minutes.round();
    if (rounded <= 0) return null;
    return Duration(minutes: rounded);
  }
}

class _RowError implements Exception {
  const _RowError(this.reason, this.summary);

  final TabularImportFailureReason reason;
  final String summary;
}

class _RowOutcome {
  const _RowOutcome.ok(TabularImportRow this.row) : failure = null;
  const _RowOutcome.fail(TabularImportFailure this.failure) : row = null;

  final TabularImportRow? row;
  final TabularImportFailure? failure;
}

/// A cell reduced to the value kinds the importer cares about, whether it
/// came from a CSV string or a typed Excel cell.
class _RawCell {
  const _RawCell({
    this.text = '',
    this.date,
    this.boolean,
    this.number,
    this.time,
  });

  final String text;
  final DateTime? date;
  final bool? boolean;
  final num? number;
  final ({int hour, int minute})? time;

  bool get isEmpty =>
      text.trim().isEmpty &&
      date == null &&
      boolean == null &&
      number == null &&
      time == null;

  static _RawCell fromCellValue(CellValue? value) {
    if (value == null) return const _RawCell();
    switch (value) {
      case TextCellValue():
        return _RawCell(text: value.value.toString());
      case IntCellValue():
        return _RawCell(text: '${value.value}', number: value.value);
      case DoubleCellValue():
        final number = value.value;
        final text = number == number.roundToDouble()
            ? '${number.round()}'
            : '$number';
        return _RawCell(text: text, number: number);
      case BoolCellValue():
        return _RawCell(text: value.value ? 'true' : 'false', boolean: value.value);
      case DateCellValue():
        return _RawCell(
          text: '${value.year.toString().padLeft(4, '0')}-'
              '${value.month.toString().padLeft(2, '0')}-'
              '${value.day.toString().padLeft(2, '0')}',
          date: DateTime(value.year, value.month, value.day),
        );
      case DateTimeCellValue():
        return _RawCell(
          text: '${value.year.toString().padLeft(4, '0')}-'
              '${value.month.toString().padLeft(2, '0')}-'
              '${value.day.toString().padLeft(2, '0')} '
              '${value.hour.toString().padLeft(2, '0')}:'
              '${value.minute.toString().padLeft(2, '0')}',
          date: DateTime(
            value.year,
            value.month,
            value.day,
            value.hour,
            value.minute,
            value.second,
          ),
        );
      case TimeCellValue():
        return _RawCell(
          text: '${value.hour.toString().padLeft(2, '0')}:'
              '${value.minute.toString().padLeft(2, '0')}',
          time: (hour: value.hour, minute: value.minute),
        );
      case FormulaCellValue():
        final cached = value.cachedValue;
        if (cached == null) return const _RawCell();
        final number = num.tryParse(cached);
        return _RawCell(text: cached, number: number);
      case CellErrorValue():
        return _RawCell(text: value.value);
    }
  }
}
