import 'dart:math' as math;
import 'dart:ui';

/// Where a [videoWidth]×[videoHeight] picture appears inside [box] when
/// scaled to fit ("contain", with letterboxing). Null until the size of
/// the video is known.
Rect? videoRect(Size box, num videoWidth, num videoHeight) {
  if (videoWidth <= 0 || videoHeight <= 0 || box.isEmpty) return null;
  final scale = math.min(box.width / videoWidth, box.height / videoHeight);
  final w = videoWidth * scale, h = videoHeight * scale;
  return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
}
