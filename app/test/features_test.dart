import 'dart:math';

import 'package:beamx/core/video_fit.dart';
import 'package:beamx/models/settings.dart';
import 'package:beamx/models/whiteboard.dart';
import 'package:beamx/services/input/input_injector.dart';
import 'package:beamx/services/platform/battery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Rect, Size;

void main() {
  group('Whiteboard', () {
    test('drawing on one device shows up on the other', () {
      final b = Whiteboard();
      final a = Whiteboard(send: (m) => b.handle(m));
      final id = a.begin(const Point(0.1, 0.2), 0xFFFF0000)!;
      a.extend(id, const Point(0.3, 0.4));
      expect(b.strokes.single.points, [
        const Point(0.1, 0.2),
        const Point(0.3, 0.4),
      ]);
      expect(b.strokes.single.color, 0xFFFF0000);
      a.clear();
      expect(a.isEmpty, isTrue);
      expect(b.isEmpty, isTrue);
    });

    test('ignores invalid messages', () {
      final b = Whiteboard();
      expect(
        b.handle({
          't': 'draw',
          'id': 'x',
          'c': 1,
          'p': [0.5],
        }),
        isTrue,
      );
      expect(
        b.handle({
          't': 'draw',
          'id': 'x',
          'c': -1,
          'p': [0.5, 0.5],
        }),
        isTrue,
      );
      expect(
        b.handle({
          't': 'draw',
          'id': 'x' * 40,
          'c': 1,
          'p': [0, 0],
        }),
        isTrue,
      );
      expect(
        b.handle({
          't': 'draw',
          'id': 'x',
          'c': 1,
          'p': ['a', 0],
        }),
        isTrue,
      );
      expect(b.isEmpty, isTrue);
      expect(b.handle({'t': 'clip'}), isFalse); // not a drawing message
    });

    test('clamps points to the picture', () {
      final b = Whiteboard();
      b.handle({
        't': 'draw',
        'id': 's',
        'c': 1,
        'p': [5, -3],
      });
      expect(b.strokes.single.points.single, const Point(1.0, 0.0));
    });

    test('limits the number of strokes and points', () {
      final b = Whiteboard();
      for (var i = 0; i < Whiteboard.maxStrokes + 10; i++) {
        b.handle({
          't': 'draw',
          'id': 's$i',
          'c': 1,
          'p': [0.5, 0.5],
        });
      }
      expect(b.strokes.length, Whiteboard.maxStrokes);
      final points = [
        for (var i = 0; i < 200; i++) ...[0.5, 0.5],
      ];
      final c = Whiteboard();
      for (var i = 0; i < 20; i++) {
        c.handle({'t': 'draw', 'id': 'long', 'c': 1, 'p': points});
      }
      expect(c.strokes.single.points.length, Whiteboard.maxPointsPerStroke);
    });
  });

  test('videoRect letterboxes the picture', () {
    expect(
      videoRect(const Size(200, 100), 100, 100),
      const Rect.fromLTWH(50, 0, 100, 100),
    );
    expect(
      videoRect(const Size(100, 200), 200, 100),
      const Rect.fromLTWH(0, 75, 100, 50),
    );
    expect(videoRect(const Size(100, 100), 0, 0), isNull);
  });

  group('battery messages', () {
    test('valid readings', () {
      expect(
        BatteryLevel.fromJson(80, true),
        const BatteryLevel(80, charging: true),
      );
    });
    test('invalid readings are ignored', () {
      expect(BatteryLevel.fromJson(101, true), isNull);
      expect(BatteryLevel.fromJson(-1, false), isNull);
      expect(BatteryLevel.fromJson('50', false), isNull);
      expect(BatteryLevel.fromJson(50, 'yes'), isNull);
    });
  });

  group('three-finger swipes', () {
    test('defaults switch apps and show windows', () {
      const s = BeamSettings();
      expect(s.swipeRight.keysFor('windows'), ['alt', 'tab']);
      expect(s.swipeLeft.keysFor('macos'), ['meta', 'shift', 'tab']);
      expect(s.swipeUp.keysFor('linux'), ['meta']);
      expect(s.swipeDown.keysFor('windows'), ['meta', 'd']);
    });

    test('every action uses only keys the other device accepts', () {
      for (final a in SwipeAction.values) {
        for (final p in ['windows', 'macos', 'linux']) {
          expect(
            remoteKeyNames.containsAll(a.keysFor(p)),
            isTrue,
            reason: '$a on $p',
          );
        }
      }
      expect(SwipeAction.none.keysFor('windows'), isEmpty);
    });

    test('are saved and loaded with the settings', () {
      const s = BeamSettings(
        swipeLeft: SwipeAction.closeWindow,
        swipeUp: SwipeAction.none,
        language: 'hi',
      );
      final back = BeamSettings.fromJson(s.toJson());
      expect(back.swipeLeft, SwipeAction.closeWindow);
      expect(back.swipeUp, SwipeAction.none);
      expect(back.language, 'hi');
      expect(BeamSettings.fromJson({'language': 'klingon'}).language, 'system');
    });
  });
}
