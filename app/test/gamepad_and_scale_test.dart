import 'package:beamx/screens/stream/remote_extras.dart';
import 'package:beamx/services/input/gamepad_mapper.dart';
import 'package:beamx/services/input/input_injector.dart';
import 'package:beamx/services/session/encoding.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamepads/gamepads.dart';

void main() {
  group('encodeScale', () {
    // The encoded size every hardware encoder accepts at 1080p: short side
    // ≤ 1080, long side ≤ 1920.
    void fits(int w, int h, int target) {
      final s = encodeScale(w, h, target);
      final ew = w / s, eh = h / s;
      final short = ew < eh ? ew : eh, long = ew < eh ? eh : ew;
      expect(short, lessThanOrEqualTo(target + 0.5), reason: '$w×$h');
      expect(long, lessThanOrEqualTo(target * 16 / 9 + 0.5), reason: '$w×$h');
      expect(s, greaterThanOrEqualTo(1));
    }

    test('common screens fit at every resolution', () {
      const screens = [
        (1920, 1080), (2560, 1440), (3840, 2160), (1366, 768), //
        (3440, 1440), (5120, 1440), (1280, 1024), (2880, 1800),
        (1080, 2400), (1440, 3200), (720, 1600), (2400, 1080),
        (1668, 2388), (2048, 1536), (1170, 2532), (640, 480),
      ];
      for (final (w, h) in screens) {
        for (final t in [480, 720, 1080, 1440, 2160]) {
          fits(w, h, t);
        }
      }
    });

    test('never scales up and keeps 1080p screens sharp', () {
      expect(encodeScale(1280, 720, 1080), 1);
      expect(encodeScale(1920, 1080, 1080), 1);
      expect(encodeScale(3840, 2160, 1080), 2);
    });

    test('tall phones are scaled by their long side', () {
      // 1080×2400 at 1080p → 864×1920 instead of a frame encoders refuse.
      expect(encodeScale(1080, 2400, 1080), closeTo(1.25, 1e-9));
      // The same scale in landscape after rotating.
      expect(encodeScale(2400, 1080, 1080), closeTo(1.25, 1e-9));
    });

    test('unknown sizes leave the picture alone', () {
      expect(encodeScale(0, 0, 1080), 1);
    });
  });

  group('GamepadMapper', () {
    late List<Map<String, Object>> sent;
    late GamepadMapper m;

    setUp(() {
      sent = [];
      m = GamepadMapper(layout: gamepadLayouts['arrows']!, send: sent.add);
    });

    List<Object?> keys() => [
      for (final e in sent)
        if (e['e'] == 'key') '${e['k']}${e['d'] == true ? '↓' : '↑'}',
    ];

    test('buttons press the layout keys', () {
      m.button(GamepadButton.a, 1);
      m.button(GamepadButton.a, 0);
      m.button(GamepadButton.start, 1);
      expect(keys(), ['space↓', 'space↑', 'escape↓']);
    });

    test('the stick presses directions with hysteresis', () {
      m.axis(GamepadAxis.leftStickX, 0.3); // too little
      m.axis(GamepadAxis.leftStickX, 0.7); // right
      m.axis(GamepadAxis.leftStickX, 0.4); // still held
      m.axis(GamepadAxis.leftStickX, 0.2); // released
      m.axis(GamepadAxis.leftStickY, 0.9); // up is +1
      expect(keys(), ['right↓', 'right↑', 'up↓']);
    });

    test('d-pad and stick share a key without releasing each other', () {
      m.button(GamepadButton.dpadLeft, 1);
      m.axis(GamepadAxis.leftStickX, -0.9);
      m.button(GamepadButton.dpadLeft, 0); // stick still holds it
      m.axis(GamepadAxis.leftStickX, 0);
      expect(keys(), ['left↓', 'left↑']);
    });

    test('right stick moves the mouse and triggers click', () {
      m.axis(GamepadAxis.rightStickX, 1);
      m.tick(const Duration(milliseconds: 750)); // half the screen
      expect(m.cursor.dx, closeTo(1.0, 1e-9)); // clamped at the edge
      m.axis(GamepadAxis.rightTrigger, 1);
      m.axis(GamepadAxis.rightTrigger, 0.9); // no repeat
      m.axis(GamepadAxis.rightTrigger, 0);
      expect([for (final e in sent) e['e']], ['move', 'down', 'up']);
      expect(sent[1]['b'], 0);
    });

    test('a resting right stick sends nothing', () {
      m.axis(GamepadAxis.rightStickY, 0.1);
      m.tick(const Duration(milliseconds: 16));
      expect(sent, isEmpty);
    });

    test('releaseAll lets go of everything held', () {
      m.button(GamepadButton.x, 1);
      m.axis(GamepadAxis.leftTrigger, 1);
      sent.clear();
      m.releaseAll();
      expect(sent, [
        {'e': 'key', 'k': 'ctrl', 'd': false},
        {'e': 'up', 'b': 1, 'x': 0.5, 'y': 0.5},
      ]);
    });

    test('every layout key is one the other device accepts', () {
      for (final layout in gamepadLayouts.values) {
        expect(remoteKeyNames.containsAll(layout.values), isTrue);
      }
    });
  });
}
