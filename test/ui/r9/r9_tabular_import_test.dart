import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

class _FakeFilePicker extends FilePicker {
  _FakeFilePicker(this.result);

  FilePickerResult? result;
  int calls = 0;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    calls++;
    return result;
  }
}

FilePickerResult _pickCsv(String name, String content) {
  final bytes = Uint8List.fromList(utf8.encode(content));
  return FilePickerResult([
    PlatformFile(name: name, size: bytes.length, bytes: bytes),
  ]);
}

/// While a data-settings action awaits a sheet, the page shows a spinner, so
/// `pumpAndSettle` never settles. Pump a fixed number of frames instead.
Future<void> _pumpSheet(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  r9TestWidgets('the data section shows the tabular import card', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'data'},
    );
    expect(find.text('Import Excel / CSV'), findsOneWidget);
    expect(find.text('Export Excel'), findsOneWidget);
    expect(find.text('Import ICS'), findsOneWidget);
  });

  r9TestWidgets(
    'picking a CSV previews, confirms, imports and re-imports idempotently',
    (tester) async {
      final picker = _FakeFilePicker(
        _pickCsv(
          'plan.csv',
          'Title,Date,Priority,Done,Effort,Tags,Subtasks\r\n'
              'Write weekly report,2026-12-30,high,no,30,"work;weekly","- [ ] collect\r\n- [x] write"\r\n'
              'Buy milk,2026-12-31,low,yes,10,shopping,\r\n'
              'Bad row,not-a-date,,,,,\r\n',
        ),
      );
      FilePicker.platform = picker;
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        initialQuery: const {'open': 'settings', 'section': 'data'},
      );

      await tester.tap(find.text('Import Excel / CSV'));
      await _pumpSheet(tester);
      // Calendar picker: choose Personal.
      await tester.tap(find.text('Personal').last);
      await _pumpSheet(tester);

      // Preview sheet: counts and failure are shown before anything is written.
      expect(find.text('Import preview'), findsOneWidget);
      expect(find.text('plan.csv'), findsOneWidget);
      expect(find.text('CSV'), findsOneWidget);
      expect(find.text('Valid rows'), findsOneWidget);
      expect(find.text('2'), findsWidgets);
      expect(find.text('1'), findsWidgets);
      expect(find.textContaining('Row 4'), findsOneWidget);
      expect(await db.select(db.todos).get(), isEmpty);

      await tester.tap(find.text('Import Excel / CSV').last);
      await _pumpSheet(tester);

      // Result sheet.
      expect(find.text('Import result'), findsOneWidget);
      final todos = await db.select(db.todos).get();
      final parents = todos.where((t) => t.parentId == null).toList();
      expect(parents, hasLength(2));
      expect(todos.where((t) => t.parentId != null), hasLength(2));
      final checkpoints = await db.select(db.importCheckpoints).get();
      expect(checkpoints, hasLength(1));
      expect(checkpoints.single.completed, isTrue);
      expect(checkpoints.single.rowEnd, 2);
      expect(await db.select(db.syncOutbox).get(), isNotEmpty);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Import the same file again: everything is already committed.
      await tester.tap(find.text('Import Excel / CSV'));
      await _pumpSheet(tester);
      await tester.tap(find.text('Personal').last);
      await _pumpSheet(tester);
      expect(find.text('Import preview'), findsOneWidget);
      expect(find.text('Committed earlier'), findsOneWidget);
      expect(find.text('This file is fully imported'), findsOneWidget);
      // No confirm action is offered for a completed import.
      expect(find.text('Import Excel / CSV'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect((await db.select(db.todos).get()).length, todos.length);
      expect(await db.select(db.importCheckpoints).get(), hasLength(1));
    },
  );

  r9TestWidgets('an unreadable spreadsheet shows the format error toast', (
    tester,
  ) async {
    final picker = _FakeFilePicker(
      FilePickerResult([
        PlatformFile(
          name: 'broken.csv',
          size: 10,
          bytes: Uint8List.fromList(utf8.encode('foo,bar\n1,2\n')),
        ),
      ]),
    );
    FilePicker.platform = picker;
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'data'},
    );

    await tester.tap(find.text('Import Excel / CSV'));
    await _pumpSheet(tester);
    await tester.tap(find.text('Personal').last);
    await _pumpSheet(tester);

    expect(
      find.textContaining('Could not read this spreadsheet'),
      findsOneWidget,
    );
    expect(await db.select(db.todos).get(), isEmpty);
    expect(await db.select(db.importCheckpoints).get(), isEmpty);
  });

  r9TestWidgets('cancelling the calendar picker writes nothing', (
    tester,
  ) async {
    final picker = _FakeFilePicker(
      _pickCsv('plan.csv', 'Title\r\nOne\r\n'),
    );
    FilePicker.platform = picker;
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'data'},
    );

    await tester.tap(find.text('Import Excel / CSV'));
    await _pumpSheet(tester);
    expect(find.text('Choose a target calendar'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(await db.select(db.todos).get(), isEmpty);
    expect(await db.select(db.importCheckpoints).get(), isEmpty);
  });
}
