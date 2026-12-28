import 'package:flutter/widgets.dart' show Offset, Rect, Size;

/// Distance between the cursor hot spot and the compact L0 capture window.
const Offset kCaptureCursorOffset = Offset(12, 12);

/// Picks the display work area that owns [cursor].
///
/// A cursor inside one work area always wins. Otherwise the nearest work area
/// by edge distance is used so a cursor on a taskbar edge or a detached
/// monitor gap still lands on a real display. Returns null for an empty list.
Rect? captureWorkAreaFor(Offset cursor, Iterable<Rect> workAreas) {
  Rect? nearest;
  var nearestDistance = double.infinity;
  for (final area in workAreas) {
    if (area.contains(cursor)) return area;
    final dx = cursor.dx < area.left
        ? area.left - cursor.dx
        : (cursor.dx > area.right ? cursor.dx - area.right : 0.0);
    final dy = cursor.dy < area.top
        ? area.top - cursor.dy
        : (cursor.dy > area.bottom ? cursor.dy - area.bottom : 0.0);
    final distance = dx * dx + dy * dy;
    if (distance < nearestDistance) {
      nearestDistance = distance;
      nearest = area;
    }
  }
  return nearest;
}

/// Places the compact L0 window beside [cursor] without leaving [workArea].
///
/// The window opens to the lower-right of the cursor. Near the right or bottom
/// edge it flips to the other side of the cursor, then clamps into the work
/// area so the whole window stays visible. A work area smaller than the window
/// anchors the window at its top-left corner.
Rect placeCaptureWindow({
  required Offset cursor,
  required Size windowSize,
  required Rect workArea,
  Offset offset = kCaptureCursorOffset,
}) {
  final maxX = workArea.right - windowSize.width;
  final maxY = workArea.bottom - windowSize.height;
  var x = cursor.dx + offset.dx;
  var y = cursor.dy + offset.dy;
  if (x > maxX) x = cursor.dx - windowSize.width - offset.dx;
  if (y > maxY) y = cursor.dy - windowSize.height - offset.dy;
  x = maxX < workArea.left
      ? workArea.left
      : x.clamp(workArea.left, maxX).toDouble();
  y = maxY < workArea.top
      ? workArea.top
      : y.clamp(workArea.top, maxY).toDouble();
  return Rect.fromLTWH(x, y, windowSize.width, windowSize.height);
}
