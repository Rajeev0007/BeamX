import 'dart:ui' show Offset;

import 'package:gamepads/gamepads.dart';

/// Turns a physical game controller into keyboard and mouse input for the
/// controlled computer, using an on-screen gamepad layout (Settings →
/// Gamepad keys):
///
/// - D-pad and left stick: the layout's up/down/left/right keys
/// - A B X Y, Start, Back (Select), LB, RB: the layout's keys
/// - Right stick: moves the mouse; right trigger = left click, left
///   trigger = right click
///
/// Games that only read real controllers (XInput) won't see it; most PC
/// games and emulators accept the keys.
class GamepadMapper {
  GamepadMapper({required this.layout, required this.send});

  /// Control name ('A', 'up', 'LB', …) → key name sent to the other device.
  Map<String, String> layout;

  /// Sends one input event, e.g. `{'e': 'key', 'k': 'space', 'd': true}`.
  final void Function(Map<String, Object> event) send;

  /// Stick positions past this press a direction key…
  static const pressAt = 0.5;

  /// …and below this release it again (so a stick near the edge doesn't
  /// flicker).
  static const releaseAt = 0.35;

  /// The right stick ignores small movements.
  static const stickDeadzone = 0.15;

  /// Full right-stick tilt crosses the screen in this many seconds.
  static const secondsAcross = 1.5;

  /// Which sources hold each key down ('dpad', 'stick', 'A' …), so the
  /// d-pad and the stick can share a key without releasing each other.
  final Map<String, Set<String>> _holders = {};
  final Set<int> _buttonsDown = {};
  double _rx = 0, _ry = 0;

  /// The mouse position on the other device, 0–1.
  Offset cursor = const Offset(0.5, 0.5);

  static const _buttonControls = <GamepadButton, String>{
    GamepadButton.a: 'A',
    GamepadButton.b: 'B',
    GamepadButton.x: 'X',
    GamepadButton.y: 'Y',
    GamepadButton.start: 'Start',
    GamepadButton.back: 'Select',
    GamepadButton.leftBumper: 'LB',
    GamepadButton.rightBumper: 'RB',
    GamepadButton.dpadUp: 'up',
    GamepadButton.dpadDown: 'down',
    GamepadButton.dpadLeft: 'left',
    GamepadButton.dpadRight: 'right',
  };

  void _hold(String control, String source, bool down) {
    final key = layout[control];
    if (key == null) return;
    final holders = _holders.putIfAbsent(key, () => {});
    final was = holders.isNotEmpty;
    down ? holders.add(source) : holders.remove(source);
    final now = holders.isNotEmpty;
    if (was != now) send({'e': 'key', 'k': key, 'd': now});
  }

  void _mouse(int button, bool down) {
    final was = _buttonsDown.contains(button);
    if (was == down) return;
    down ? _buttonsDown.add(button) : _buttonsDown.remove(button);
    send({
      'e': down ? 'down' : 'up',
      'b': button,
      'x': cursor.dx,
      'y': cursor.dy,
    });
  }

  void button(GamepadButton b, double value) {
    final down = value >= 0.5;
    switch (b) {
      case GamepadButton.rightTrigger:
        _mouse(0, down);
      case GamepadButton.leftTrigger:
        _mouse(1, down);
      default:
        final control = _buttonControls[b];
        if (control != null) _hold(control, 'button:$control', down);
    }
  }

  /// Presses or releases a direction from a stick, with hysteresis: a
  /// direction is pressed past [pressAt] and stays pressed until [releaseAt].
  void _direction(String negative, String positive, double v) {
    bool held(String control) =>
        _holders[layout[control]]?.contains('stick') ?? false;
    bool next(String control, double amount) =>
        amount >= (held(control) ? releaseAt : pressAt);
    _hold(negative, 'stick', next(negative, -v));
    _hold(positive, 'stick', next(positive, v));
  }

  void axis(GamepadAxis a, double value) {
    final v = value.isFinite ? value.clamp(-1.0, 1.0) : 0.0;
    switch (a) {
      case GamepadAxis.leftStickX:
        _direction('left', 'right', v);
      case GamepadAxis.leftStickY:
        // Up is +1 on the controller.
        _direction('down', 'up', v);
      case GamepadAxis.rightStickX:
        _rx = v;
      case GamepadAxis.rightStickY:
        _ry = v;
      case GamepadAxis.rightTrigger:
        _mouse(0, v >= 0.5);
      case GamepadAxis.leftTrigger:
        _mouse(1, v >= 0.5);
    }
  }

  /// Moves the mouse by the right stick. Call about 60 times a second.
  void tick(Duration elapsed) {
    double eased(double v) {
      if (v.abs() < stickDeadzone) return 0;
      final t = (v.abs() - stickDeadzone) / (1 - stickDeadzone);
      return v.sign * t * t; // fine control near the centre
    }

    final dx = eased(_rx), dy = -eased(_ry);
    if (dx == 0 && dy == 0) return;
    final step = elapsed.inMicroseconds / 1e6 / secondsAcross;
    cursor = Offset(
      (cursor.dx + dx * step).clamp(0.0, 1.0),
      (cursor.dy + dy * step).clamp(0.0, 1.0),
    );
    send({'e': 'move', 'x': cursor.dx, 'y': cursor.dy});
  }

  /// Releases every key and button held by the controller.
  void releaseAll() {
    for (final e in _holders.entries) {
      if (e.value.isNotEmpty) send({'e': 'key', 'k': e.key, 'd': false});
    }
    _holders.clear();
    for (final b in _buttonsDown.toList()) {
      _mouse(b, false);
    }
    _rx = _ry = 0;
  }
}
