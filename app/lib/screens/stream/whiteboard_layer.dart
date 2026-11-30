import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/video_fit.dart';
import '../../models/whiteboard.dart';

/// Shows the shared drawings over the video, lined up with the picture.
/// While [drawing] is on, dragging draws in [color] (and input doesn't go
/// to the other device).
class WhiteboardLayer extends StatefulWidget {
  const WhiteboardLayer({
    super.key,
    required this.board,
    required this.renderer,
    required this.drawing,
    required this.color,
  });

  final Whiteboard board;
  final RTCVideoRenderer renderer;
  final bool drawing;
  final Color color;

  @override
  State<WhiteboardLayer> createState() => _WhiteboardLayerState();
}

class _WhiteboardLayerState extends State<WhiteboardLayer> {
  String? _stroke;
  Size _size = Size.zero;

  Rect? get _rect =>
      videoRect(_size, widget.renderer.videoWidth, widget.renderer.videoHeight);

  Point<double>? _toPicture(Offset p) {
    final r = _rect;
    if (r == null) return null;
    return Point(
      ((p.dx - r.left) / r.width).clamp(0.0, 1.0),
      ((p.dy - r.top) / r.height).clamp(0.0, 1.0),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        _size = c.biggest;
        final paint = ListenableBuilder(
          listenable: Listenable.merge([widget.board, widget.renderer]),
          builder: (context, _) => CustomPaint(
            size: Size.infinite,
            painter: _StrokesPainter(widget.board.strokes, _rect),
          ),
        );
        if (!widget.drawing) return IgnorePointer(child: paint);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) {
            final p = _toPicture(d.localPosition);
            if (p != null) {
              _stroke = widget.board.begin(p, widget.color.toARGB32());
            }
          },
          onPanUpdate: (d) {
            final id = _stroke, p = _toPicture(d.localPosition);
            if (id != null && p != null) widget.board.extend(id, p);
          },
          onPanEnd: (_) => _stroke = null,
          onPanCancel: () => _stroke = null,
          child: MouseRegion(cursor: SystemMouseCursors.precise, child: paint),
        );
      },
    );
  }
}

class _StrokesPainter extends CustomPainter {
  _StrokesPainter(this.strokes, this.rect);

  final List<Stroke> strokes;
  final Rect? rect;

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect;
    if (r == null) return;
    for (final s in strokes) {
      final paint = Paint()
        ..color = Color(s.color)
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      Offset at(Point<double> p) =>
          Offset(r.left + p.x * r.width, r.top + p.y * r.height);
      if (s.points.length == 1) {
        canvas.drawCircle(
          at(s.points.first),
          2,
          paint..style = PaintingStyle.fill,
        );
        continue;
      }
      final path = Path()..moveTo(at(s.points.first).dx, at(s.points.first).dy);
      for (final p in s.points.skip(1)) {
        final o = at(p);
        path.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  // Strokes change in place, so always repaint when asked.
  @override
  bool shouldRepaint(_StrokesPainter old) => true;
}
