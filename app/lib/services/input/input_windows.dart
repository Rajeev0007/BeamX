import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'input_injector.dart';

// Win32 SendInput bindings (user32.dll), written directly with dart:ffi.

final class _MouseInput extends Struct {
  @Int32()
  external int dx;
  @Int32()
  external int dy;
  @Uint32()
  external int mouseData;
  @Uint32()
  external int dwFlags;
  @Uint32()
  external int time;
  @IntPtr()
  external int dwExtraInfo;
}

final class _KeybdInput extends Struct {
  @Uint16()
  external int wVk;
  @Uint16()
  external int wScan;
  @Uint32()
  external int dwFlags;
  @Uint32()
  external int time;
  @IntPtr()
  external int dwExtraInfo;
}

final class _InputUnion extends Union {
  external _MouseInput mi;
  external _KeybdInput ki;
}

final class _Input extends Struct {
  @Uint32()
  external int type;
  external _InputUnion u;
}

typedef _SendInputC = Uint32 Function(Uint32, Pointer<_Input>, Int32);
typedef _SendInputDart = int Function(int, Pointer<_Input>, int);
typedef _MetricsC = Int32 Function(Int32);
typedef _MetricsDart = int Function(int);
typedef _EnumDevicesC = Int32 Function(
  Pointer<Utf16>,
  Uint32,
  Pointer<Uint8>,
  Uint32,
);
typedef _EnumDevicesDart = int Function(
  Pointer<Utf16>,
  int,
  Pointer<Uint8>,
  int,
);
typedef _EnumSettingsC = Int32 Function(Pointer<Utf16>, Uint32, Pointer<Uint8>);
typedef _EnumSettingsDart = int Function(Pointer<Utf16>, int, Pointer<Uint8>);

// GetSystemMetrics: the virtual desktop spanning every monitor.
const _smXVirtual = 76, _smYVirtual = 77, _smCxVirtual = 78, _smCyVirtual = 79;
const _virtualDesk = 0x4000;
const _enumCurrentSettings = 0xFFFFFFFF;

// DISPLAY_DEVICEW and DEVMODEW sizes and field offsets (wingdi.h).
const _displayDeviceSize = 840, _deviceNameOffset = 4;
const _stateFlagsOffset = 324, _displayActive = 0x1;
const _devModeSize = 220, _dmSizeOffset = 68;
const _dmPositionX = 76,
    _dmPositionY = 80,
    _dmPelsWidth = 172,
    _dmPelsHeight = 176;

/// A monitor's position and size in virtual-desktop pixels.
typedef _MonitorRect = ({int left, int top, int width, int height});

const _inputMouse = 0;
const _inputKeyboard = 1;
const _move = 0x0001;
const _absolute = 0x8000;
const _wheel = 0x0800;
const _hwheel = 0x1000;
const _btnDown = [0x0002, 0x0008, 0x0020]; // left, right, middle
const _btnUp = [0x0004, 0x0010, 0x0040];
const _keyUp = 0x0002;
const _unicode = 0x0004;
const _extended = 0x0001;

const _vk = <String, int>{
  'backspace': 0x08, 'tab': 0x09, 'enter': 0x0D, 'shift': 0x10, //
  'ctrl': 0x11, 'alt': 0x12, 'escape': 0x1B, 'space': 0x20,
  'pageup': 0x21, 'pagedown': 0x22, 'end': 0x23, 'home': 0x24,
  'left': 0x25, 'up': 0x26, 'right': 0x27, 'down': 0x28,
  'delete': 0x2E, 'meta': 0x5B,
  'media_play': 0xB3, 'media_next': 0xB0, 'media_prev': 0xB1,
  'vol_mute': 0xAD, 'vol_down': 0xAE, 'vol_up': 0xAF,
};

const _extendedKeys = {
  'pageup', 'pagedown', 'end', 'home', 'left', 'up', 'right', 'down', //
  'delete', 'meta', 'media_play', 'media_next', 'media_prev', 'vol_mute',
  'vol_down', 'vol_up',
};

int? _vkFor(String key) {
  final v = _vk[key];
  if (v != null) return v;
  if (key.length == 1) {
    final c = key.codeUnitAt(0);
    if (c >= 0x61 && c <= 0x7A) return c - 0x20; // a-z → VK_A..VK_Z
    if (c >= 0x30 && c <= 0x39) return c; // 0-9
  }
  if (key.startsWith('f')) {
    final n = int.tryParse(key.substring(1));
    if (n != null && n >= 1 && n <= 12) return 0x70 + n - 1;
  }
  return null;
}

/// Mouse and keyboard control of the main Windows screen via SendInput.
///
/// Windows blocks input into apps running as administrator unless BeamX
/// also runs as administrator.
class WindowsInput implements InputInjector {
  static final _user32 = DynamicLibrary.open('user32.dll');
  late final _SendInputDart _send = _user32
      .lookupFunction<_SendInputC, _SendInputDart>('SendInput');
  late final _MetricsDart _metrics = _user32
      .lookupFunction<_MetricsC, _MetricsDart>('GetSystemMetrics');

  /// The shared monitor, or null for the main one.
  _MonitorRect? _target;
  final Set<int> _heldKeys = {};
  final Set<int> _heldButtons = {};

  @override
  Future<bool> isReady() async => true;

  @override
  String get permissionHelp => '';

  @override
  Future<void> openPermissionSettings() async {}

  void _mouse(int flags, {int dx = 0, int dy = 0, int data = 0}) {
    final p = calloc<_Input>();
    try {
      p.ref.type = _inputMouse;
      p.ref.u.mi
        ..dx = dx
        ..dy = dy
        ..mouseData = data
        ..dwFlags = flags;
      _send(1, p, sizeOf<_Input>());
    } finally {
      calloc.free(p);
    }
  }

  void _key({int vk = 0, int scan = 0, required int flags}) {
    final p = calloc<_Input>();
    try {
      p.ref.type = _inputKeyboard;
      p.ref.u.ki
        ..wVk = vk
        ..wScan = scan
        ..dwFlags = flags;
      _send(1, p, sizeOf<_Input>());
    } finally {
      calloc.free(p);
    }
  }

  /// flutter_webrtc (libwebrtc) names Windows screens by their
  /// EnumDisplayDevices index.
  @override
  void setScreen(String? sourceId) {
    final index = sourceId == null ? null : int.tryParse(sourceId);
    _target = index == null ? null : _monitorRect(index);
  }

  _MonitorRect? _monitorRect(int index) {
    final dd = calloc<Uint8>(_displayDeviceSize);
    final dm = calloc<Uint8>(_devModeSize);
    try {
      final enumDevices = _user32
          .lookupFunction<_EnumDevicesC, _EnumDevicesDart>(
            'EnumDisplayDevicesW',
          );
      final enumSettings = _user32
          .lookupFunction<_EnumSettingsC, _EnumSettingsDart>(
            'EnumDisplaySettingsW',
          );
      dd.cast<Uint32>().value = _displayDeviceSize;
      if (enumDevices(nullptr, index, dd, 0) == 0) return null;
      final flags = (dd + _stateFlagsOffset).cast<Uint32>().value;
      if ((flags & _displayActive) == 0) {
        return null;
      }
      (dm + _dmSizeOffset).cast<Uint16>().value = _devModeSize;
      final name = (dd + _deviceNameOffset).cast<Utf16>();
      if (enumSettings(name, _enumCurrentSettings, dm) == 0) return null;
      final rect = (
        left: (dm + _dmPositionX).cast<Int32>().value,
        top: (dm + _dmPositionY).cast<Int32>().value,
        width: (dm + _dmPelsWidth).cast<Uint32>().value,
        height: (dm + _dmPelsHeight).cast<Uint32>().value,
      );
      return rect.width > 0 && rect.height > 0 ? rect : null;
    } catch (_) {
      return null;
    } finally {
      calloc.free(dd);
      calloc.free(dm);
    }
  }

  void _moveTo(double x, double y) {
    final t = _target;
    if (t == null) {
      // 0–65535 across the main monitor.
      _mouse(
        _move | _absolute,
        dx: (x * 65535).round(),
        dy: (y * 65535).round(),
      );
      return;
    }
    // A pixel on the shared monitor, as 0–65535 across the virtual desktop.
    final vx = _metrics(_smXVirtual), vy = _metrics(_smYVirtual);
    final vw = _metrics(_smCxVirtual), vh = _metrics(_smCyVirtual);
    if (vw <= 1 || vh <= 1) return;
    final px = t.left + x * (t.width - 1), py = t.top + y * (t.height - 1);
    _mouse(
      _move | _absolute | _virtualDesk,
      dx: ((px - vx) * 65535 / (vw - 1)).round(),
      dy: ((py - vy) * 65535 / (vh - 1)).round(),
    );
  }

  @override
  Future<void> handle(RemoteInput input) async {
    switch (input) {
      case PointerMove(:final x, :final y):
        _moveTo(x, y);
      case PointerButton(:final x, :final y, :final button, :final down):
        _moveTo(x, y);
        _mouse(down ? _btnDown[button] : _btnUp[button]);
        down ? _heldButtons.add(button) : _heldButtons.remove(button);
      case Wheel(:final dx, :final dy):
        // Flutter reports pixels (positive = down/right); Windows wants
        // multiples of 120 (positive = up/right).
        if (dy != 0) _mouse(_wheel, data: (-dy * 1.2).round() & 0xFFFFFFFF);
        if (dx != 0) _mouse(_hwheel, data: (dx * 1.2).round() & 0xFFFFFFFF);
      case KeyPress(:final key, :final down):
        final vk = _vkFor(key);
        if (vk == null) return;
        final ext = _extendedKeys.contains(key) ? _extended : 0;
        _key(vk: vk, flags: ext | (down ? 0 : _keyUp));
        down ? _heldKeys.add(vk) : _heldKeys.remove(vk);
      case TypeText(:final text):
        for (final unit in text.codeUnits) {
          if (unit == 0x0A) {
            _key(vk: 0x0D, flags: 0);
            _key(vk: 0x0D, flags: _keyUp);
            continue;
          }
          _key(scan: unit, flags: _unicode);
          _key(scan: unit, flags: _unicode | _keyUp);
        }
      case NavAction():
        break;
    }
  }

  @override
  Future<void> reset() async {
    for (final b in _heldButtons) {
      _mouse(_btnUp[b]);
    }
    _heldButtons.clear();
    for (final vk in _heldKeys) {
      _key(vk: vk, flags: _keyUp);
    }
    _heldKeys.clear();
  }
}
