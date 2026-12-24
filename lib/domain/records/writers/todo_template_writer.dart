import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/todo_template.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:drift/drift.dart';

/// Local-only writer for reusable to-do templates (R12 #3).
///
/// Templates are not a [RecordType] and never touch `RecordScope` or
/// `SyncOutbox`: they stay on this device and travel only through backups.
final class TodoTemplateWriter {
  const TodoTemplateWriter._();

  static Future<int> create(
    AppDatabase db, {
    required String title,
    String? notes,
    int priority = 0,
    int? effortMinutes,
    int? calendarId,
    List<String> tagNames = const [],
    List<TodoTemplateSubtask> subtasks = const [],
    int sortOrder = 0,
  }) async {
    final cleanTitle = _requireTitle(title);
    final now = DateTime.now();
    return db.todoTemplatesDao.insertRow(
      TodoTemplatesCompanion.insert(
        title: cleanTitle,
        notes: Value(_cleanNotes(notes)),
        priority: Value(_cleanPriority(priority)),
        effortMinutes: Value(normalizeEffortMinutes(effortMinutes)),
        calendarId: Value(calendarId),
        tagsJson: Value(encodeTemplateTags(tagNames)),
        subtasksJson: Value(encodeTemplateSubtasks(subtasks)),
        sortOrder: Value(sortOrder),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );
  }

  static Future<void> update(
    AppDatabase db,
    int id, {
    required String title,
    String? notes,
    int priority = 0,
    int? effortMinutes,
    int? calendarId,
    List<String> tagNames = const [],
    List<TodoTemplateSubtask> subtasks = const [],
  }) async {
    final existing = await db.todoTemplatesDao.findById(id);
    if (existing == null) {
      throw StateError('TodoTemplate $id does not exist.');
    }
    final cleanTitle = _requireTitle(title);
    await db.todoTemplatesDao.updateRow(
      id,
      TodoTemplatesCompanion(
        title: Value(cleanTitle),
        notes: Value(_cleanNotes(notes)),
        priority: Value(_cleanPriority(priority)),
        effortMinutes: Value(normalizeEffortMinutes(effortMinutes)),
        calendarId: Value(calendarId),
        tagsJson: Value(encodeTemplateTags(tagNames)),
        subtasksJson: Value(encodeTemplateSubtasks(subtasks)),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  static Future<void> softDelete(AppDatabase db, int id) async {
    final existing = await db.todoTemplatesDao.findById(id);
    if (existing == null) {
      throw StateError('TodoTemplate $id does not exist.');
    }
    await db.todoTemplatesDao.softDelete(id, DateTime.now());
  }

  static Future<void> restore(AppDatabase db, int id) async {
    final existing = await db.todoTemplatesDao.findById(id);
    if (existing == null) {
      throw StateError('TodoTemplate $id does not exist.');
    }
    await db.todoTemplatesDao.restore(id);
  }

  static String _requireTitle(String title) {
    final clean = title.trim();
    if (clean.isEmpty) {
      throw ArgumentError.value(title, 'title', 'must not be empty');
    }
    if (clean.length > 200) {
      throw ArgumentError.value(title, 'title', 'must be at most 200 chars');
    }
    return clean;
  }

  static String? _cleanNotes(String? notes) {
    final clean = notes?.trim();
    return clean == null || clean.isEmpty ? null : clean;
  }

  static int _cleanPriority(int priority) =>
      priority < 0 ? 0 : (priority > 3 ? 3 : priority);
}
