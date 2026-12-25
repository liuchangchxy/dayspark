import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('spaces', () {
    test('normalizes slugs and rejects unusable input', () {
      expect(normalizeSpaceSlug(' DaySpark App '), 'dayspark-app');
      expect(normalizeSpaceSlug('a__b'), 'a__b');
      expect(normalizeSpaceSlug('---'), isNull);
      expect(normalizeSpaceSlug('  '), isNull);
      expect(normalizeSpaceSlug('a' * 60)!.length, lessThanOrEqualTo(48));
    });

    test('recognizes built-in spaces and displays their names', () {
      expect(isBuiltInSpaceSlug(personalSpaceSlug), isTrue);
      expect(isBuiltInSpaceSlug(sharedSpaceSlug), isTrue);
      expect(isBuiltInSpaceSlug('dayspark'), isFalse);
      expect(spaceDisplayName(personalSpaceSlug), personalSpaceName);
      expect(spaceDisplayName(sharedSpaceSlug), sharedSpaceName);
      expect(spaceDisplayName('dayspark'), 'dayspark');
    });
  });
}
