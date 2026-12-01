import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/diag_log.dart';
import '../../core/format.dart';
import '../../core/platform.dart';
import '../../l10n/strings.dart';
import '../../models/settings.dart';
import '../../models/whiteboard.dart';
import '../input/input_injector.dart';
import '../platform/battery.dart';
import '../platform/prompts.dart';
import '../security/trust_store.dart';
import '../storage/settings_store.dart';
import 'file_transfer.dart';
import 'transfer_service.dart';

/// Files, clipboard, remote input and trust keys, sent over the WebRTC data
/// channel.
///
/// The data channel is end-to-end encrypted (DTLS) and authenticated by the
/// same pairing that protects the video. Everything received is untrusted
/// input and is size-limited and validated.
class DataLink implements FileTransferChannel {
  DataLink({
    required this.peerName,
    required this._settings,
    required TransferService transfers,
    required this._trust,
    required this.isSharer,
    bool allowControl = false,
    this.expectedPeerId,
    this.trustToSend,
    Prompts prompts = Prompts.dialogs,
  }) : controlAllowed = ValueNotifier(allowControl) {
    files = FileTransfer(
      peerName: peerName,
      channel: this,
      transfers: transfers,
      saveFolder: () => saveFolder,
      prompts: prompts,
    );
  }

  /// True on the device whose screen is shared (and may be controlled).
  final bool isSharer;

  /// Sharer: whether the viewer may control this device. Only the owner of
  /// this device can change it.
  final ValueNotifier<bool> controlAllowed;

  /// Sharer: what the user must do before control can work, if anything.
  final ValueNotifier<String?> controlProblem = ValueNotifier(null);

  /// Viewer: whether the other device lets us control it, and its platform.
  final ValueNotifier<RemoteControlStatus> remote = ValueNotifier(
    const RemoteControlStatus(allowed: false, platform: ''),
  );

  /// Session messages (quality, bye) arriving over the data channel.
  Future<void> Function(Map<String, dynamic>)? onSessionMessage;

  /// Sends a session message over the data channel.
  void sendSessionMessage(Map<String, Object?> m) =>
      sendJson({'t': 'session', 'm': m});

  /// File transfers in both directions.
  late final FileTransfer files;

  /// Drawings on the shared screen, shown on both devices.
  late final Whiteboard whiteboard = Whiteboard(send: sendJson);

  /// The other device's battery, if it's a phone or tablet that reports it.
  final ValueNotifier<BatteryLevel?> peerBattery = ValueNotifier(null);
  BatteryLevel? _sentBattery;
  int _ticks = 0;

  InputInjector? _injector;
  bool _injectorReady = false;

  /// Sharer: the capture source ID of the shared monitor, or null for the
  /// main screen.
  String? get controlledScreen => _controlledScreen;
  String? _controlledScreen;
  set controlledScreen(String? id) {
    _controlledScreen = id;
    _injector?.setScreen(id);
  }

  Timer? _controlTimer;

  static const _maxText = 256 * 1024;

  final String peerName;
  final SettingsStore _settings;
  final TrustStore _trust;

  /// The other device's permanent ID, if known from the handshake.
  final String? expectedPeerId;

  /// A trust key to give the other device once the channel opens.
  final Map<String, Object>? trustToSend;

  /// Where received files, screenshots and recordings go ('' = default).
  String get saveFolder => _settings.value.saveFolder;

  RTCDataChannel? _dc;

  /// Separate channel for mouse/touch/keys, so input never waits behind a
  /// file transfer on the main channel.
  RTCDataChannel? _inputDc;

  final ValueNotifier<bool> ready = ValueNotifier(false);
  bool _closed = false;

  /// Once a second: clipboard sync and the incoming-file watchdog.
  Timer? _tickTimer;

  // Clipboard
  String? _lastClip;

  void attach(RTCDataChannel dc) {
    _dc = dc;
    dc.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) {
        _onOpen();
      } else if (s == RTCDataChannelState.RTCDataChannelClosed) {
        DiagLog.add('data channel closed');
        ready.value = false;
      }
    };
    dc.onMessage = _onMessage;
    if (dc.state == RTCDataChannelState.RTCDataChannelOpen) _onOpen();
  }

  void attachInput(RTCDataChannel dc) {
    _inputDc = dc;
    dc.onMessage = _onMessage;
  }

  void _onOpen() {
    if (ready.value || _closed) return;
    ready.value = true;
    final t = trustToSend;
    if (t != null) sendJson({'t': 'trust', ...t});
    if (isSharer) {
      _injector ??= InputInjector.create()?..setScreen(_controlledScreen);
      _checkControl();
      // Re-check, so control starts working right after the user grants
      // the OS permission.
      _controlTimer?.cancel();
      _controlTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => _checkControl(),
      );
    }
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _pollClipboard();
      unawaited(files.tick().catchError((Object _) {}));
      if (++_ticks % 30 == 0) unawaited(_sendBattery());
    });
    unawaited(_sendBattery());
    files.pump();
  }

  /// Tells the other device this device's battery level, when it changes.
  Future<void> _sendBattery() async {
    try {
      final b = await Battery.read();
      if (b == null || b == _sentBattery || _closed) return;
      _sentBattery = b;
      await sendJson({
        't': 'battery',
        'level': b.percent,
        'charging': b.charging,
      });
    } catch (_) {
      // The channel closed meanwhile.
    }
  }

  // ---------- FileTransferChannel ----------

  @override
  bool get isOpen => _dc != null && ready.value && !_closed;

  /// Asks the native side: the cached [RTCDataChannel.bufferedAmount] is
  /// only updated by events that some platforms never send.
  @override
  Future<int> bufferedAmount() async {
    final dc = _dc;
    if (dc == null) return 0;
    try {
      return await dc.getBufferedAmount();
    } catch (_) {
      return dc.bufferedAmount ?? 0;
    }
  }

  @override
  Future<void> sendJson(Map<String, Object?> m) async {
    final dc = _dc;
    if (dc == null || !ready.value || _closed) return;
    try {
      await dc.send(RTCDataChannelMessage(jsonEncode(m)));
    } catch (e) {
      // Closing underneath us: messages are best effort then.
      DiagLog.add('data channel send failed: $e');
    }
  }

  @override
  Future<void> sendBinary(Uint8List data) async {
    final dc = _dc;
    if (dc == null) throw StateError(msg('Connection closed'));
    await dc.send(RTCDataChannelMessage.fromBinary(data));
  }

  /// Opens the system file picker and sends the chosen files.
  Future<void> pickAndSend() => files.pickAndSend();

  /// Sends files from disk, e.g. dragged onto the window.
  void sendPaths(List<String> paths) => files.sendPaths(paths);

  // ---------- Incoming messages ----------

  Future<void> _onMessage(RTCDataChannelMessage msg) async {
    if (_closed) return;
    if (msg.isBinary) {
      await files.handleChunk(msg.binary);
      return;
    }
    if (msg.text.length > _maxText + 1024) return;
    Object? m;
    try {
      m = jsonDecode(msg.text);
    } catch (_) {
      return;
    }
    if (m is! Map) return;
    switch (m['t']) {
      case 'session':
        final inner = m['m'];
        if (inner is Map<String, dynamic> &&
            inner['t'] is String &&
            const {'quality', 'bye'}.contains(inner['t'])) {
          await onSessionMessage?.call(inner);
        }
      case 'clip':
        _onClip(m['text']);
      case 'in' when isSharer:
        await _onInput(m);
      case 'control' when !isSharer:
        final allowed = m['allowed'], platform = m['platform'];
        remote.value = RemoteControlStatus(
          allowed: allowed == true,
          platform: platform is String && platform.length <= 16 ? platform : '',
        );
      case 'trust':
        _onTrust(m);
      case 'battery':
        peerBattery.value = BatteryLevel.fromJson(m['level'], m['charging']);
      default:
        if (!whiteboard.handle(m)) await files.handleMessage(m);
    }
  }

  // ---------- Trust ----------

  void _onTrust(Map<dynamic, dynamic> m) {
    final id = m['id'], name = m['name'], platform = m['platform'];
    final secret = m['secret'];
    if (id is! String || id != expectedPeerId) return;
    if (name is! String || platform is! String) return;
    if (secret is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(secret)) {
      return;
    }
    _trust.rememberKey(
      id: id,
      name: cleanText(name, 40),
      platform: cleanText(platform, 16, fallback: 'unknown'),
      secret: secret,
    );
  }

  // ---------- Remote control ----------

  /// Sharer: turn remote control of this device on or off.
  Future<void> setControlAllowed(bool allowed) async {
    controlAllowed.value = allowed;
    if (!allowed) await _injector?.reset();
    await _checkControl(force: true);
  }

  /// Sharer: releases held keys, buttons and touches (e.g. while the
  /// connection is interrupted).
  Future<void> releaseInput() async {
    try {
      await _injector?.reset();
    } catch (_) {}
  }

  /// Sharer: opens the OS setting that allows BeamX to control this device.
  Future<void> openControlSettings() async =>
      _injector?.openPermissionSettings();

  bool? _lastSentAllowed;

  Future<void> _checkControl({bool force = false}) async {
    if (!isSharer || _closed || !ready.value) return;
    final inj = _injector;
    _injectorReady = inj != null && await inj.isReady();
    controlProblem.value = !controlAllowed.value
        ? null
        : inj == null
        ? msg('This device can\'t be controlled remotely.')
        : _injectorReady
        ? null
        : inj.permissionHelp;
    final effective = controlAllowed.value && _injectorReady;
    if (force || effective != _lastSentAllowed) {
      _lastSentAllowed = effective;
      await sendJson({
        't': 'control',
        'allowed': effective,
        'platform': AppPlatform.name,
      });
    }
  }

  Future<void> _onInput(Map<dynamic, dynamic> m) async {
    final inj = _injector;
    if (!controlAllowed.value || !_injectorReady || inj == null) return;
    final input = RemoteInput.parse(m);
    if (input != null) await inj.handle(input);
  }

  /// Viewer: sends one input event. Ignored unless control is allowed.
  void sendInput(Map<String, Object> event) {
    if (isSharer || !remote.value.allowed) return;
    final input = _inputDc;
    if (input != null &&
        input.state == RTCDataChannelState.RTCDataChannelOpen) {
      input.send(RTCDataChannelMessage(jsonEncode({'t': 'in', ...event})));
    } else {
      sendJson({'t': 'in', ...event});
    }
  }

  // ---------- Clipboard ----------

  bool get _clipOut {
    final c = _settings.value.clipboardSync;
    return c == ClipboardSync.both || c == ClipboardSync.fromThisDevice;
  }

  bool get _clipIn {
    final c = _settings.value.clipboardSync;
    return c == ClipboardSync.both || c == ClipboardSync.toThisDevice;
  }

  Future<void> _pollClipboard() async {
    if (!_clipOut || !ready.value) return;
    // iPhones ask "Allow paste?" every time an app reads what another app
    // copied, and Android gives background apps nothing (and shows a
    // notice on every read). So phones read only while BeamX is in front,
    // and iPhones only receive.
    if (AppPlatform.isMobile) {
      if (defaultTargetPlatform == TargetPlatform.iOS) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
    }
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text == null || text.isEmpty || text == _lastClip) return;
      // The first read only records what's already there.
      final first = _lastClip == null;
      _lastClip = text;
      if (first || text.length > _maxText) return;
      await sendJson({'t': 'clip', 'text': text});
    } catch (_) {}
  }

  void _onClip(Object? text) {
    if (!_clipIn || text is! String || text.length > _maxText) return;
    _lastClip = text;
    Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    ready.value = false;
    _tickTimer?.cancel();
    _controlTimer?.cancel();
    await releaseInput();
    await files.close();
    for (final dc in [_dc, _inputDc]) {
      try {
        await dc?.close();
      } catch (_) {}
    }
  }
}

/// What the viewer knows about remote control of the sharing device.
@immutable
class RemoteControlStatus {
  const RemoteControlStatus({required this.allowed, required this.platform});
  final bool allowed;

  /// The sharing device's platform: windows, macos, linux or android.
  final String platform;
}
