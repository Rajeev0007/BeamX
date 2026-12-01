import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gamepads/gamepads.dart';

import '../../core/diag_log.dart';
import 'gamepad_mapper.dart';

/// Finds game controllers plugged into or paired with this device, and
/// while a [GamepadMapper] is set, sends their input to the other device.
///
/// Controllers are detected automatically: [connected] updates when one is
/// plugged in or switched off, during a session or before it.
class PhysicalGamepads {
  PhysicalGamepads._();

  static final instance = PhysicalGamepads._();

  /// Names of the controllers connected now.
  final ValueNotifier<List<String>> connected = ValueNotifier(const []);

  StreamSubscription<NormalizedGamepadEvent>? _events;
  StreamSubscription<GamepadConnectionEvent>? _connections;
  Timer? _ticker;
  DateTime _lastTick = DateTime.now();
  GamepadMapper? _mapper;
  bool _started = false;

  /// Starts watching for controllers. Safe to call more than once; does
  /// nothing where the platform has no controller support.
  Future<void> start() async {
    if (_started || kIsWeb) return;
    _started = true;
    try {
      _connections = Gamepads.connectionEvents.listen(
        (_) => _refresh(),
        onError: (Object _) {},
      );
      _events = Gamepads.normalizedEvents.listen(
        _onEvent,
        onError: (Object e) => DiagLog.add('controller event error: $e'),
      );
      await _refresh();
    } catch (e) {
      // No plugin on this platform (or in tests): no controllers.
      DiagLog.add('game controllers unavailable: $e');
    }
  }

  Future<void> _refresh() async {
    try {
      final list = await Gamepads.list();
      final names = [
        for (final g in list) g.name.trim().isEmpty ? 'Controller' : g.name,
      ];
      if (!listEquals(names, connected.value)) {
        DiagLog.add('game controllers: ${names.isEmpty ? 'none' : names}');
        connected.value = List.unmodifiable(names);
        // The last controller went away mid-game: let go of everything.
        if (names.isEmpty) _mapper?.releaseAll();
      }
    } catch (_) {}
  }

  void _onEvent(NormalizedGamepadEvent e) {
    final m = _mapper;
    if (m == null) return;
    final b = e.button, a = e.axis;
    if (b != null) m.button(b, e.value);
    if (a != null) m.axis(a, e.value);
    // A controller we hadn't listed yet (some report input first).
    if (connected.value.isEmpty) unawaited(_refresh());
  }

  /// Sends controller input through [mapper] until [detach] (or another
  /// [attach]).
  void attach(GamepadMapper mapper) {
    if (identical(_mapper, mapper)) return;
    _mapper?.releaseAll();
    _mapper = mapper;
    _lastTick = DateTime.now();
    _ticker ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
      final now = DateTime.now();
      _mapper?.tick(now.difference(_lastTick));
      _lastTick = now;
    });
  }

  /// Stops sending input, releasing anything held, if [mapper] is the one
  /// attached.
  void detach(GamepadMapper mapper) {
    if (!identical(_mapper, mapper)) return;
    mapper.releaseAll();
    _mapper = null;
    _ticker?.cancel();
    _ticker = null;
  }

  @visibleForTesting
  Future<void> stop() async {
    await _events?.cancel();
    await _connections?.cancel();
    _ticker?.cancel();
    _ticker = null;
    _started = false;
  }
}
