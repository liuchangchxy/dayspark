import 'package:dayspark/infrastructure/platform/capture_window_placement.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const window = Size(420, 180);
  const workArea = Rect.fromLTWH(0, 0, 1920, 1040);

  group('capture window placement (R12 B3.6)', () {
    test('opens to the lower-right of the cursor when there is room', () {
      final rect = placeCaptureWindow(
        cursor: const Offset(400, 300),
        windowSize: window,
        workArea: workArea,
      );
      expect(rect, const Rect.fromLTWH(412, 312, 420, 180));
    });

    test('flips to the left of the cursor near the right edge', () {
      final rect = placeCaptureWindow(
        cursor: const Offset(1800, 300),
        windowSize: window,
        workArea: workArea,
      );
      expect(rect.left, 1800 - 420 - 12);
      expect(rect.right, lessThanOrEqualTo(workArea.right));
      expect(rect.top, 312);
    });

    test('flips above the cursor near the bottom edge', () {
      final rect = placeCaptureWindow(
        cursor: const Offset(400, 1020),
        windowSize: window,
        workArea: workArea,
      );
      expect(rect.top, 1020 - 180 - 12);
      expect(rect.bottom, lessThanOrEqualTo(workArea.bottom));
      expect(rect.left, 412);
    });

    test('flips both axes at the bottom-right corner and stays inside', () {
      final rect = placeCaptureWindow(
        cursor: const Offset(1910, 1030),
        windowSize: window,
        workArea: workArea,
      );
      expect(rect.left, 1910 - 420 - 12);
      expect(rect.top, 1030 - 180 - 12);
      expect(workArea.contains(rect.topLeft), isTrue);
      expect(workArea.contains(rect.bottomRight), isTrue);
    });

    test('clamps into a secondary display with a negative origin', () {
      const leftDisplay = Rect.fromLTWH(-1920, 0, 1920, 1040);
      final rect = placeCaptureWindow(
        cursor: const Offset(-1900, 100),
        windowSize: window,
        workArea: leftDisplay,
      );
      // Opens to the right of the cursor on the negative-origin display.
      expect(rect.left, -1888);
      expect(rect.top, 112);
      expect(leftDisplay.contains(rect.topLeft), isTrue);
      expect(leftDisplay.contains(rect.bottomRight), isTrue);
    });

    test('anchors at the work-area origin when the area is smaller', () {
      const tiny = Rect.fromLTWH(10, 20, 300, 100);
      final rect = placeCaptureWindow(
        cursor: const Offset(50, 50),
        windowSize: window,
        workArea: tiny,
      );
      expect(rect.topLeft, const Offset(10, 20));
    });

    test('clamps a cursor beyond the far edge back inside', () {
      final rect = placeCaptureWindow(
        cursor: const Offset(5000, 5000),
        windowSize: window,
        workArea: workArea,
      );
      expect(rect, const Rect.fromLTWH(1500, 860, 420, 180));
    });

    test('picks the work area that contains the cursor', () {
      const displays = [
        Rect.fromLTWH(0, 0, 1920, 1040),
        Rect.fromLTWH(1920, 0, 1920, 1040),
      ];
      expect(
        captureWorkAreaFor(const Offset(2500, 500), displays),
        displays[1],
      );
      expect(
        captureWorkAreaFor(const Offset(10, 10), displays),
        displays[0],
      );
    });

    test('picks the nearest work area when the cursor is outside all', () {
      const displays = [
        Rect.fromLTWH(0, 0, 1920, 1040),
        Rect.fromLTWH(1920, 0, 1920, 1040),
      ];
      // On the taskbar below the first display.
      expect(
        captureWorkAreaFor(const Offset(500, 1060), displays),
        displays[0],
      );
      // In a gap to the right of the second display.
      expect(
        captureWorkAreaFor(const Offset(3900, 300), displays),
        displays[1],
      );
      expect(captureWorkAreaFor(const Offset(0, 0), const <Rect>[]), isNull);
    });
  });
}
