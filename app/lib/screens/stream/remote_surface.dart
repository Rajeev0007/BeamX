import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/strings.dart';
import '../../models/swipe_action.dart';
import '../../services/session/data_link.dart';

/// Keys sent by name. Printable characters are sent as text instead.
final _keyNames = <LogicalKeyboardKey, String>{
  LogicalKeyboardKey.enter: 'enter',
  LogicalKeyboardKey.numpadEnter: 'enter',
  LogicalKeyboardKey.tab: 'tab',
  LogicalKeyboardKey.backspace: 'backspace',
  LogicalKeyboardKey.delete: 'delete',
  LogicalKeyboardKey.escape: 'escape',
  LogicalKeyboardKey.arrowLeft: 'left',
  LogicalKeyboardKey.arrowRight: 'right',
  LogicalKeyboardKey.arrowUp: 'up',
  LogicalKeyboardKey.arrowDown: 'down',
  LogicalKeyboardKey.home: 'home',
  LogicalKeyboardKey.end: 'end',
  LogicalKeyboardKey.pageUp: 'pageup',
  LogicalKeyboardKey.pageDown: 'pagedown',
  LogicalKeyboardKey.shiftLeft: 'shift',
  LogicalKeyboardKey.shiftRight: 'shift',
  LogicalKeyboardKey.controlLeft: 'ctrl',
  LogicalKeyboardKey.controlRight: 'ctrl',
  LogicalKeyboardKey.altLeft: 'alt',
  LogicalKeyboardKey.altRight: 'alt',
  LogicalKeyboardKey.metaLeft: 'meta',
  LogicalKeyboardKey.metaRight: 'meta',
  LogicalKeyboardKey.f1: 'f1',
  LogicalKeyboardKey.f2: 'f2',
  LogicalKeyboardKey.f3: 'f3',
  LogicalKeyboardKey.f4: 'f4',
  LogicalKeyboardKey.f5: 'f5',
  LogicalKeyboardKey.f6: 'f6',
  LogicalKeyboardKey.f7: 'f7',
  LogicalKeyboardKey.f8: 'f8',
  LogicalKeyboardKey.f9: 'f9',
  LogicalKeyboardKey.f10: 'f10',
  LogicalKeyboardKey.f11: 'f11',
  LogicalKeyboardKey.f12: 'f12',
};

const _modifierNames = {'shift', 'ctrl', 'alt', 'meta'};

/// Letter or digit name for shortcuts like Ctrl+C, or null.
String? _shortcutName(LogicalKeyboardKey k) {
  final label = k.keyLabel.toLowerCase();
  if (label.length == 1 && RegExp(r'[a-z0-9]').hasMatch(label)) return label;
  return null;
}

/// Sends mouse, touch and keyboard input on the video to the sharing device.
class RemoteSurface extends StatefulWidget {
  const RemoteSurface({
    super.key,
    required this.renderer,
    required this.link,
    required this.child,
    this.scrollSpeed = 1.0,
    this.platform = '',
    this.swipes = const SwipeShortcuts(),
  });

  /// The controlled device's platform. On computers, touch input uses
  /// gestures: tap = click, hold or drag = drag, two fingers = scroll,
  /// two-finger tap = right-click, three-finger swipes = [swipes].
  final String platform;

  /// What three-finger swipes do (Settings → Control & display).
  final SwipeShortcuts swipes;

  /// Multiplies scroll distances (Settings → Scroll speed).
  final double scrollSpeed;

  final RTCVideoRenderer renderer;
  final DataLink link;
  final Widget child;

  @override
  State<RemoteSurface> createState() => _RemoteSurfaceState();
}

class _RemoteSurfaceState extends State<RemoteSurface> {
  final _focus = FocusNode(debugLabel: 'remote-control');
  final Map<int, int> _buttonForPointer = {};
  final Set<String> _keysDown = {};
  DateTime _lastMove = DateTime(2000);
  Size _size = Size.zero;

  @override
  void dispose() {
    // Release anything still held on the other device (e.g. switching to
    // "watch only" in the middle of a drag): keys, mouse buttons and a
    // touch drag. The last pointer position is reused for the release.
    for (final k in _keysDown) {
      widget.link.sendInput({'e': 'key', 'k': k, 'd': false});
    }
    final at = _lastPointer;
    if (at != null) {
      for (final b in _buttonForPointer.values) {
        _send({'e': 'up', 'b': b, 'x': at.dx, 'y': at.dy});
      }
      if (_dragging) _send({'e': 'up', 'b': 0, 'x': at.dx, 'y': at.dy});
    }
    _holdTimer?.cancel();
    _focus.dispose();
    super.dispose();
  }

  /// Maps a point in this widget to 0–1 across the video picture, which is
  /// letterboxed to fit (contain).
  Offset? _norm(Offset p, {bool strict = false}) {
    final vw = widget.renderer.videoWidth.toDouble();
    final vh = widget.renderer.videoHeight.toDouble();
    if (vw <= 0 || vh <= 0 || _size.isEmpty) return null;
    final scale = math.min(_size.width / vw, _size.height / vh);
    final w = vw * scale, h = vh * scale;
    final nx = (p.dx - (_size.width - w) / 2) / w;
    final ny = (p.dy - (_size.height - h) / 2) / h;
    if (strict && (nx < 0 || nx > 1 || ny < 0 || ny > 1)) return null;
    return Offset(nx.clamp(0.0, 1.0), ny.clamp(0.0, 1.0));
  }

  /// The last position sent to the other device (0–1 coordinates).
  Offset? _lastPointer;

  void _send(Map<String, Object> e) {
    final x = e['x'], y = e['y'];
    if (x is double && y is double) _lastPointer = Offset(x, y);
    widget.link.sendInput(e);
  }

  bool get _gestures =>
      const {'windows', 'macos', 'linux'}.contains(widget.platform);
  bool _isTouch(PointerEvent e) =>
      _gestures && e.kind == PointerDeviceKind.touch;

  // ---------- Touch gestures (controlling a computer from a phone) ----------

  final Map<int, Offset> _touches = {};
  final Map<int, Offset> _touchStart = {};
  int _maxTouches = 0;
  DateTime _gestureStart = DateTime(2000);
  bool _dragging = false;
  bool _scrolled = false;
  Offset? _lastCentroid;
  Offset _scrollAccum = Offset.zero;
  Timer? _holdTimer;

  Offset get _centroid {
    var sum = Offset.zero;
    for (final p in _touches.values) {
      sum += p;
    }
    return sum / _touches.length.toDouble();
  }

  void _pointerAt(String kind, Offset local, {int b = 0}) {
    final p = _norm(local);
    if (p == null) return;
    _send({'e': kind, if (kind != 'move') 'b': b, 'x': p.dx, 'y': p.dy});
  }

  void _startDrag() {
    if (_dragging || _touches.length != 1) return;
    _dragging = true;
    _pointerAt('down', _touchStart.values.first);
  }

  void _touchDown(PointerDownEvent e) {
    _focus.requestFocus();
    _touches[e.pointer] = e.localPosition;
    _touchStart[e.pointer] = e.localPosition;
    if (_touches.length == 1) {
      _maxTouches = 1;
      _gestureStart = DateTime.now();
      _dragging = false;
      _scrolled = false;
      _scrollAccum = Offset.zero;
      _pointerAt('move', e.localPosition);
      _holdTimer = Timer(const Duration(milliseconds: 350), _startDrag);
    } else {
      _maxTouches = math.max(_maxTouches, _touches.length);
      _holdTimer?.cancel();
      if (_dragging) {
        _pointerAt('up', e.localPosition);
        _dragging = false;
      }
      _lastCentroid = _centroid;
    }
  }

  void _touchMove(PointerMoveEvent e) {
    if (!_touches.containsKey(e.pointer)) return;
    _touches[e.pointer] = e.localPosition;
    if (_touches.length == 1) {
      if (!_dragging &&
          (e.localPosition - _touchStart[e.pointer]!).distance > 10) {
        _holdTimer?.cancel();
        _startDrag();
      }
      if (_dragging) _onMove(e);
    } else if (_touches.length == 2) {
      final c = _centroid;
      final last = _lastCentroid ?? c;
      _lastCentroid = c;
      // Natural scrolling: moving fingers up scrolls the content down.
      _scrollAccum += (last - c) * (2.0 * widget.scrollSpeed);
      if (_scrollAccum.distance > 6) _scrolled = true;
      final now = DateTime.now();
      if (now.difference(_lastMove).inMilliseconds >= 16 &&
          _scrollAccum != Offset.zero) {
        _lastMove = now;
        _send({'e': 'wheel', 'dx': _scrollAccum.dx, 'dy': _scrollAccum.dy});
        _scrollAccum = Offset.zero;
      }
    }
  }

  void _touchUp(PointerEvent e) {
    final start = _touchStart.remove(e.pointer);
    final end = _touches.remove(e.pointer) ?? e.localPosition;
    if (_touches.isNotEmpty) {
      _lastCentroid = _centroid;
      return;
    }
    _holdTimer?.cancel();
    final quick = DateTime.now().difference(_gestureStart).inMilliseconds < 400;
    if (_maxTouches == 1) {
      if (_dragging) {
        _pointerAt('up', end);
      } else if (start != null && e is! PointerCancelEvent) {
        _pointerAt('down', start);
        _pointerAt('up', start);
      }
      _dragging = false;
    } else if (_maxTouches == 2 && !_scrolled && quick && start != null) {
      _pointerAt('down', start, b: 1);
      _pointerAt('up', start, b: 1);
    } else if (_maxTouches >= 3 && start != null) {
      _threeFingerSwipe(end - start);
    }
  }

  void _keys(List<String> combo) {
    for (final k in combo) {
      _send({'e': 'key', 'k': k, 'd': true});
    }
    for (final k in combo.reversed) {
      _send({'e': 'key', 'k': k, 'd': false});
    }
  }

  void _threeFingerSwipe(Offset d) {
    if (d.distance < 60) return;
    final g = widget.swipes;
    final action = d.dx.abs() > d.dy.abs()
        ? (d.dx > 0 ? g.right : g.left)
        : (d.dy < 0 ? g.up : g.down);
    final keys = action.keysFor(widget.platform);
    if (keys.isEmpty) return;
    _keys(keys);
    HapticFeedback.lightImpact();
  }

  // ---------- Mouse and direct touch ----------

  void _onDown(PointerDownEvent e) {
    if (_isTouch(e)) return _touchDown(e);
    _focus.requestFocus();
    final p = _norm(e.localPosition, strict: true);
    if (p == null) return;
    final b = (e.buttons & kSecondaryMouseButton) != 0
        ? 1
        : (e.buttons & kMiddleMouseButton) != 0
        ? 2
        : 0;
    _buttonForPointer[e.pointer] = b;
    _send({'e': 'down', 'b': b, 'x': p.dx, 'y': p.dy});
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_isTouch(e)) return _touchMove(e);
    _onMove(e);
  }

  void _onMove(PointerEvent e) {
    final now = DateTime.now();
    if (now.difference(_lastMove).inMilliseconds < 16) return; // ~60/s
    _lastMove = now;
    final p = _norm(e.localPosition);
    if (p != null) _send({'e': 'move', 'x': p.dx, 'y': p.dy});
  }

  void _onUp(PointerEvent e) {
    if (_isTouch(e)) return _touchUp(e);
    final b = _buttonForPointer.remove(e.pointer);
    if (b == null) return;
    // Always release: if the video size is briefly unknown (a resize or
    // reconnect), use the last position rather than leave the button held.
    final p = _norm(e.localPosition) ?? _lastPointer;
    if (p != null) _send({'e': 'up', 'b': b, 'x': p.dx, 'y': p.dy});
  }

  void _onSignal(PointerSignalEvent e) {
    if (e is PointerScrollEvent) {
      final k = widget.scrollSpeed;
      _send({
        'e': 'wheel',
        'dx': e.scrollDelta.dx * k,
        'dy': e.scrollDelta.dy * k,
      });
    }
  }

  /// Releases [names] on the other device if they are held there. Their
  /// later key-up events are then ignored.
  void _releaseModifiers(Set<String> names) {
    for (final k in names) {
      if (_keysDown.remove(k)) _send({'e': 'key', 'k': k, 'd': false});
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    final named = _keyNames[e.logicalKey];
    final hw = HardwareKeyboard.instance;
    final shortcut = hw.isControlPressed || hw.isAltPressed || hw.isMetaPressed;

    if (e is KeyUpEvent) {
      final name = named ?? _shortcutName(e.logicalKey);
      if (name != null && _keysDown.remove(name)) {
        _send({'e': 'key', 'k': name, 'd': false});
      }
      return KeyEventResult.handled;
    }

    // Key down or repeat.
    final char = e.character;
    final printable =
        char != null && char.isNotEmpty && char.codeUnitAt(0) >= 0x20;
    // Windows reports AltGr (used for @, €, { on many keyboards) as
    // Ctrl+Alt. With a printable character it's typing, not a shortcut.
    // Other systems report AltGr as its own key, so only Windows needs this.
    final altGr =
        Platform.isWindows &&
        hw.isControlPressed &&
        hw.isAltPressed &&
        !hw.isMetaPressed;
    if (named == null && printable && (!shortcut || altGr)) {
      // The other device must not see Ctrl+Alt held while the text arrives.
      if (altGr) _releaseModifiers(const {'ctrl', 'alt'});
      _send({'e': 'text', 's': char});
      return KeyEventResult.handled;
    }
    final name = named ?? _shortcutName(e.logicalKey);
    if (name == null) return KeyEventResult.handled;
    if (e is KeyRepeatEvent && _modifierNames.contains(name)) {
      return KeyEventResult.handled;
    }
    _keysDown.add(name);
    _send({'e': 'key', 'k': name, 'd': true});
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        _size = c.biggest;
        return Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onDown,
            onPointerMove: _onPointerMove,
            onPointerHover: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onUp,
            onPointerSignal: _onSignal,
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}

/// A small keyboard for phones and tablets, which have no physical keys.
Future<void> showRemoteKeyboard(BuildContext context, DataLink link) {
  final controller = TextEditingController();
  void key(String k) {
    link.sendInput({'e': 'key', 'k': k, 'd': true});
    link.sendInput({'e': 'key', 'k': k, 'd': false});
  }

  void sendText() {
    final t = controller.text;
    if (t.isNotEmpty) link.sendInput({'e': 'text', 's': t});
    controller.clear();
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(ctx).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) {
              sendText();
              key('enter');
            },
            decoration: InputDecoration(
              hintText: tr('Type here, then tap Send'),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              suffixIcon: IconButton(
                tooltip: tr('Send'),
                icon: const Icon(Icons.send_rounded),
                onPressed: sendText,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, k) in [
                (tr('⌫ Backspace'), 'backspace'),
                (tr('↵ Enter'), 'enter'),
                ('Tab', 'tab'),
                ('Esc', 'escape'),
                ('←', 'left'),
                ('→', 'right'),
                ('↑', 'up'),
                ('↓', 'down'),
              ])
                ActionChip(label: Text(label), onPressed: () => key(k)),
            ],
          ),
        ],
      ),
    ),
  ).whenComplete(controller.dispose);
}
