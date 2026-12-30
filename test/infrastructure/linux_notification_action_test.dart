import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';

void main() {
  test('Linux default action label follows the in-app locale', () async {
    final en = await AppLocalizations.delegate.load(const Locale('en'));
    final zh = await AppLocalizations.delegate.load(const Locale('zh'));
    expect(linuxDefaultActionName(en), 'Open');
    expect(linuxDefaultActionName(zh), '打开');
  });
}
