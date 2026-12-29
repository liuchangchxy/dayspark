import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('build_web_sw.mjs denylists .well-known and devices routes', () {
    final source = File('tool/build_web_sw.mjs').readAsStringSync();
    final match = RegExp(
      r'const navigateFallbackDenylist = \[([\s\S]*?)\];',
    ).firstMatch(source);
    expect(match, isNotNull, reason: 'navigateFallbackDenylist array missing');

    final patterns = RegExp(r'/(.+?)/,')
        .allMatches(match!.group(1)!)
        .map((m) => RegExp(m.group(1)!))
        .toList();

    bool isDenied(String path) => patterns.any((re) => re.hasMatch(path));

    expect(isDenied('/.well-known'), isTrue);
    expect(isDenied('/.well-known/oauth-authorization-server'), isTrue);
    expect(isDenied('/devices'), isTrue);
    expect(isDenied('/devices/abc'), isTrue);

    expect(isDenied('/.well-known-other'), isFalse);
    expect(isDenied('/devices-other'), isFalse);
    expect(isDenied('/'), isFalse);
    expect(isDenied('/inbox'), isFalse);
  });
}
