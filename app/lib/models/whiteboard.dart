import 'dart:math';

import 'package:flutter/foundation.dart';

/// One pen stroke. Points are 0–1 across the shared picture, so they line
/// up on both devices whatever their window size.
class Stroke {
  Stroke(this.id, this.color);

  final String id;

  /// ARGB colour.
  final int color;
  final List<Point<double>> points = [];
}

/// Drawings on top of the shared screen, kept in sync between the two
/// devices over the data channel. Both sides can draw.
///
/// Messages: `{'t': 'draw', 'id', 'c', 'p': [x, y, …]}` adds points to a
/// stroke (starting it if new), `{'t': 'draw-clear'}` removes everything.
/// Everything received is validated and size-limited.
class Whiteboard extends ChangeNotifier {
  Whiteboard({this.send});

  static const maxStrokes = 300;
  static const maxPointsPerStroke = 2000;
  static const _maxPointsPerMessage = 200;

  /// Sends a message to the other device.
  void Function(Map<String, Object?> message)? send;

  final List<Stroke> _strokes = [];
  final Map<String, Stroke> _byId = {};
  final _random = Random();

  List<Stroke> get strokes => List.unmodifiable(_strokes);
  bool get isEmpty => _strokes.isEmpty;

  /// Starts a stroke at [p] in [color]. Returns its ID for [extend], or
  /// null if the board is full.
  String? begin(Point<double> p, int color) {
    if (_strokes.length >= maxStrokes) return null;
    final id = List.generate(
      8,
      (_) => _random.nextInt(16).toRadixString(16),
    ).join();
    final s = Stroke(id, color)..points.add(p);
    _strokes.add(s);
    _byId[id] = s;
    send?.call({
      't': 'draw',
      'id': id,
      'c': color,
      'p': [p.x, p.y],
    });
    notifyListeners();
    return id;
  }

  /// Adds [p] to the stroke [id] from [begin].
  void extend(String id, Point<double> p) {
    final s = _byId[id];
    if (s == null || s.points.length >= maxPointsPerStroke) return;
    s.points.add(p);
    send?.call({
      't': 'draw',
      'id': id,
      'c': s.color,
      'p': [p.x, p.y],
    });
    notifyListeners();
  }

  /// Removes every drawing, on both devices.
  void clear() {
    _clearLocal();
    send?.call({'t': 'draw-clear'});
  }

  void _clearLocal() {
    _strokes.clear();
    _byId.clear();
    notifyListeners();
  }

  /// Applies a message from the other device. Returns false if it isn't a
  /// whiteboard message.
  bool handle(Map<dynamic, dynamic> m) {
    switch (m['t']) {
      case 'draw-clear':
        _clearLocal();
        return true;
      case 'draw':
        final id = m['id'], c = m['c'], p = m['p'];
        if (id is! String || id.isEmpty || id.length > 16) return true;
        if (c is! int || c < 0 || c > 0xFFFFFFFF) return true;
        if (p is! List || p.isEmpty || p.length.isOdd) return true;
        if (p.length > _maxPointsPerMessage * 2) return true;
        final points = <Point<double>>[];
        for (var i = 0; i < p.length; i += 2) {
          final x = p[i], y = p[i + 1];
          if (x is! num || y is! num || !x.isFinite || !y.isFinite) {
            return true;
          }
          points.add(
            Point(x.toDouble().clamp(0.0, 1.0), y.toDouble().clamp(0.0, 1.0)),
          );
        }
        var s = _byId[id];
        if (s == null) {
          if (_strokes.length >= maxStrokes) return true;
          s = Stroke(id, c);
          _strokes.add(s);
          _byId[id] = s;
        }
        final room = maxPointsPerStroke - s.points.length;
        s.points.addAll(points.take(room < 0 ? 0 : room));
        notifyListeners();
        return true;
    }
    return false;
  }
}
