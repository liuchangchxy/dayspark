// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'todo_templates_dao.dart';

// ignore_for_file: type=lint
mixin _$TodoTemplatesDaoMixin on DatabaseAccessor<AppDatabase> {
  $TodoTemplatesTable get todoTemplates => attachedDatabase.todoTemplates;
  TodoTemplatesDaoManager get managers => TodoTemplatesDaoManager(this);
}

class TodoTemplatesDaoManager {
  final _$TodoTemplatesDaoMixin _db;
  TodoTemplatesDaoManager(this._db);
  $$TodoTemplatesTableTableManager get todoTemplates =>
      $$TodoTemplatesTableTableManager(_db.attachedDatabase, _db.todoTemplates);
}
