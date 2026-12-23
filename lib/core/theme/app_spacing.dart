import 'package:flutter/material.dart';

/// v030 spacing: a 4 / 8 rhythm, four steps.
@immutable
abstract final class AppSpacing {
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
}

/// v030 radii. Cards 10, fields/buttons 8, chips 6, sheets 18, dialogs 12.
@immutable
abstract final class AppRadii {
  static const double sm = 6;
  static const double lg = 10;
  static const double sheet = 18;

  static BorderRadius get chip => BorderRadius.circular(sm);
  static BorderRadius get control => BorderRadius.circular(8);
  static BorderRadius get card => BorderRadius.circular(lg);
  static BorderRadius get dialog => BorderRadius.circular(12);
  static BorderRadius get sheetTop => const BorderRadius.vertical(
    top: Radius.circular(AppRadii.sheet),
  );
}
