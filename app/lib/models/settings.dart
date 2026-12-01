import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';
import 'swipe_action.dart';

export 'swipe_action.dart';

/// Values of [BeamSettings.language]: 'system' or a language code.
const supportedLanguages = {'system', 'en', 'hi', 'es'};

enum ConnectionMode { auto, usb, wifi, hotspot, internet }

enum VideoCodec { h264, h265, av1 }

enum Encoder { gpu, cpu }

enum AudioOutput { receiver, sender, both }

enum ClipboardSync { off, both, toThisDevice, fromThisDevice }

/// The app's look (Settings → Appearance → Style).
enum ThemeStyle {
  /// Glass panels over softly moving colour.
  liquid,

  /// Glass panels over still colour: the same look, less battery.
  frost,

  /// Plain panels, no transparency: lightest on older devices.
  solid,

  /// Pure black with plain panels, for OLED screens. Always dark.
  midnight,
}

extension ThemeStyleInfo on ThemeStyle {
  bool get glass => this == ThemeStyle.liquid || this == ThemeStyle.frost;
  bool get moving => this == ThemeStyle.liquid;

  String get label => switch (this) {
    ThemeStyle.liquid => tr('Liquid'),
    ThemeStyle.frost => tr('Frost'),
    ThemeStyle.solid => tr('Solid'),
    ThemeStyle.midnight => tr('Midnight'),
  };
}

extension ConnectionModeLabel on ConnectionMode {
  String get label => switch (this) {
    ConnectionMode.auto => tr('Auto (best available)'),
    ConnectionMode.usb => tr('USB cable'),
    ConnectionMode.wifi => tr('Same Wi-Fi'),
    ConnectionMode.hotspot => tr('Hotspot / Wi-Fi Direct'),
    ConnectionMode.internet => tr('Internet (anywhere)'),
  };
}

extension VideoCodecLabel on VideoCodec {
  String get label => switch (this) {
    VideoCodec.h264 => tr('H.264 (most compatible)'),
    VideoCodec.h265 => tr('H.265 (better quality)'),
    VideoCodec.av1 => tr('AV1 (best quality, newer devices)'),
  };
}

extension AudioOutputLabel on AudioOutput {
  String get label => switch (this) {
    AudioOutput.receiver => tr('Viewing device'),
    AudioOutput.sender => tr('Sharing device'),
    AudioOutput.both => tr('Both devices'),
  };
}

extension ClipboardSyncLabel on ClipboardSync {
  String get label => switch (this) {
    ClipboardSync.off => tr('Off'),
    ClipboardSync.both => tr('Both directions'),
    ClipboardSync.toThisDevice => tr('Only into this device'),
    ClipboardSync.fromThisDevice => tr('Only from this device'),
  };
}

/// Every user-adjustable option in BeamX. Immutable; use [copyWith].
@immutable
class BeamSettings {
  const BeamSettings({
    this.deviceName = 'My device',
    this.themeMode = ThemeMode.system,
    this.accentIndex = 0,
    this.themeStyle = ThemeStyle.liquid,
    this.resolution = 1080,
    this.fps = 60,
    this.autoBitrate = true,
    this.bitrateMbps = 12,
    this.codec = VideoCodec.h264,
    this.encoder = Encoder.gpu,
    this.audioEnabled = true,
    this.audioOutput = AudioOutput.receiver,
    this.micSharing = false,
    this.connectionMode = ConnectionMode.auto,
    this.port = 47800,
    this.signalingServer = '',
    this.turnUrl = '',
    this.turnUsername = '',
    this.turnPassword = '',
    this.autoConnectTrusted = true,
    this.pointerSpeed = 1.0,
    this.viewOnly = false,
    this.showStatsOverlay = false,
    this.screenOffWhileMirroring = false,
    this.alwaysOnTop = false,
    this.requireApproval = true,
    this.clipboardSync = ClipboardSync.both,
    this.discoverable = true,
    this.activeProfile = 'Balanced',
    this.passwordAccess = false,
    this.passwordAsk = false,
    this.passwordControl = true,
    this.internetEnabled = false,
    this.saveFolder = '',
    this.orientation = 'auto',
    this.gamepadPreset = 'arrows',
    this.swipeLeft = SwipeAction.previousApp,
    this.swipeRight = SwipeAction.nextApp,
    this.swipeUp = SwipeAction.allWindows,
    this.swipeDown = SwipeAction.desktop,
    this.language = 'system',
  });

  final String deviceName;
  final ThemeMode themeMode;
  final int accentIndex;

  /// The look: glass or plain panels, moving or still background.
  final ThemeStyle themeStyle;

  // Streaming
  final int resolution; // vertical pixels, e.g. 1080
  final int fps;
  final bool autoBitrate;
  final double bitrateMbps;
  final VideoCodec codec;
  final Encoder encoder;

  // Audio
  final bool audioEnabled;
  final AudioOutput audioOutput;
  final bool micSharing;

  // Connection
  final ConnectionMode connectionMode;
  final int port;
  final String signalingServer;

  /// A relay (TURN) server for internet connections, e.g.
  /// `turn:relay.example.com:3478` ('' = none). Lets devices connect when
  /// a direct path is blocked (mobile data, strict Wi-Fi).
  final String turnUrl;
  final String turnUsername;
  final String turnPassword;

  /// The relay as a WebRTC ICE server, or null if none is set.
  Map<String, dynamic>? get turnServer {
    final url = turnUrl.trim();
    if (url.isEmpty) return null;
    // TCP and TLS variants of the same address help on networks that
    // block UDP.
    final urls = <String>{url};
    if (url.startsWith('turn:') && !url.contains('transport=')) {
      urls.add('$url?transport=tcp');
    }
    return {
      'urls': urls.toList(),
      if (turnUsername.isNotEmpty) 'username': turnUsername,
      if (turnPassword.isNotEmpty) 'credential': turnPassword,
    };
  }

  final bool autoConnectTrusted;

  // Control & display
  final double pointerSpeed;
  final bool viewOnly;
  final bool showStatsOverlay;
  final bool screenOffWhileMirroring;
  final bool alwaysOnTop;

  // Security & privacy
  final bool requireApproval;
  final ClipboardSync clipboardSync;
  final bool discoverable;

  final String activeProfile;

  // Access from anywhere
  /// Let devices connect with this device's ID and the owner's password.
  final bool passwordAccess;

  /// Still show the Allow prompt for password connections.
  final bool passwordAsk;

  /// Password connections may control this device.
  final bool passwordControl;

  /// Stay connected to the internet server so others can reach this device.
  final bool internetEnabled;

  /// Folder for received files, screenshots and recordings ('' = default).
  final String saveFolder;

  /// Phones: 'auto', 'portrait' or 'landscape'.
  final String orientation;

  /// Gamepad key layout: 'arrows' or 'wasd'.
  final String gamepadPreset;

  /// Three-finger swipes when controlling a computer from a touch screen.
  final SwipeAction swipeLeft;
  final SwipeAction swipeRight;
  final SwipeAction swipeUp;
  final SwipeAction swipeDown;

  SwipeShortcuts get swipes => SwipeShortcuts(
    left: swipeLeft,
    right: swipeRight,
    up: swipeUp,
    down: swipeDown,
  );

  /// App language: 'system' or a code from AppStrings.languages.
  final String language;

  BeamSettings copyWith({
    String? deviceName,
    ThemeMode? themeMode,
    int? accentIndex,
    ThemeStyle? themeStyle,
    int? resolution,
    int? fps,
    bool? autoBitrate,
    double? bitrateMbps,
    VideoCodec? codec,
    Encoder? encoder,
    bool? audioEnabled,
    AudioOutput? audioOutput,
    bool? micSharing,
    ConnectionMode? connectionMode,
    int? port,
    String? signalingServer,
    String? turnUrl,
    String? turnUsername,
    String? turnPassword,
    bool? autoConnectTrusted,
    double? pointerSpeed,
    bool? viewOnly,
    bool? showStatsOverlay,
    bool? screenOffWhileMirroring,
    bool? alwaysOnTop,
    bool? requireApproval,
    ClipboardSync? clipboardSync,
    bool? discoverable,
    String? activeProfile,
    bool? passwordAccess,
    bool? passwordAsk,
    bool? passwordControl,
    bool? internetEnabled,
    String? saveFolder,
    String? orientation,
    String? gamepadPreset,
    SwipeAction? swipeLeft,
    SwipeAction? swipeRight,
    SwipeAction? swipeUp,
    SwipeAction? swipeDown,
    String? language,
  }) {
    return BeamSettings(
      deviceName: deviceName ?? this.deviceName,
      themeMode: themeMode ?? this.themeMode,
      accentIndex: accentIndex ?? this.accentIndex,
      themeStyle: themeStyle ?? this.themeStyle,
      resolution: resolution ?? this.resolution,
      fps: fps ?? this.fps,
      autoBitrate: autoBitrate ?? this.autoBitrate,
      bitrateMbps: bitrateMbps ?? this.bitrateMbps,
      codec: codec ?? this.codec,
      encoder: encoder ?? this.encoder,
      audioEnabled: audioEnabled ?? this.audioEnabled,
      audioOutput: audioOutput ?? this.audioOutput,
      micSharing: micSharing ?? this.micSharing,
      connectionMode: connectionMode ?? this.connectionMode,
      port: port ?? this.port,
      signalingServer: signalingServer ?? this.signalingServer,
      turnUrl: turnUrl ?? this.turnUrl,
      turnUsername: turnUsername ?? this.turnUsername,
      turnPassword: turnPassword ?? this.turnPassword,
      autoConnectTrusted: autoConnectTrusted ?? this.autoConnectTrusted,
      pointerSpeed: pointerSpeed ?? this.pointerSpeed,
      viewOnly: viewOnly ?? this.viewOnly,
      showStatsOverlay: showStatsOverlay ?? this.showStatsOverlay,
      screenOffWhileMirroring:
          screenOffWhileMirroring ?? this.screenOffWhileMirroring,
      alwaysOnTop: alwaysOnTop ?? this.alwaysOnTop,
      requireApproval: requireApproval ?? this.requireApproval,
      clipboardSync: clipboardSync ?? this.clipboardSync,
      discoverable: discoverable ?? this.discoverable,
      activeProfile: activeProfile ?? this.activeProfile,
      passwordAccess: passwordAccess ?? this.passwordAccess,
      passwordAsk: passwordAsk ?? this.passwordAsk,
      passwordControl: passwordControl ?? this.passwordControl,
      internetEnabled: internetEnabled ?? this.internetEnabled,
      saveFolder: saveFolder ?? this.saveFolder,
      orientation: orientation ?? this.orientation,
      gamepadPreset: gamepadPreset ?? this.gamepadPreset,
      swipeLeft: swipeLeft ?? this.swipeLeft,
      swipeRight: swipeRight ?? this.swipeRight,
      swipeUp: swipeUp ?? this.swipeUp,
      swipeDown: swipeDown ?? this.swipeDown,
      language: language ?? this.language,
    );
  }

  Map<String, Object> toJson() => {
    'deviceName': deviceName,
    'themeMode': themeMode.name,
    'accentIndex': accentIndex,
    'themeStyle': themeStyle.name,
    'resolution': resolution,
    'fps': fps,
    'autoBitrate': autoBitrate,
    'bitrateMbps': bitrateMbps,
    'codec': codec.name,
    'encoder': encoder.name,
    'audioEnabled': audioEnabled,
    'audioOutput': audioOutput.name,
    'micSharing': micSharing,
    'connectionMode': connectionMode.name,
    'port': port,
    'signalingServer': signalingServer,
    'turnUrl': turnUrl,
    'turnUsername': turnUsername,
    'turnPassword': turnPassword,
    'autoConnectTrusted': autoConnectTrusted,
    'pointerSpeed': pointerSpeed,
    'viewOnly': viewOnly,
    'showStatsOverlay': showStatsOverlay,
    'screenOffWhileMirroring': screenOffWhileMirroring,
    'alwaysOnTop': alwaysOnTop,
    'requireApproval': requireApproval,
    'clipboardSync': clipboardSync.name,
    'discoverable': discoverable,
    'activeProfile': activeProfile,
    'passwordAccess': passwordAccess,
    'passwordAsk': passwordAsk,
    'passwordControl': passwordControl,
    'internetEnabled': internetEnabled,
    'saveFolder': saveFolder,
    'orientation': orientation,
    'gamepadPreset': gamepadPreset,
    'swipeLeft': swipeLeft.name,
    'swipeRight': swipeRight.name,
    'swipeUp': swipeUp.name,
    'swipeDown': swipeDown.name,
    'language': language,
  };

  /// Tolerant parser: unknown or malformed values fall back to defaults,
  /// so a corrupted or older settings file never crashes the app.
  factory BeamSettings.fromJson(Map<String, dynamic> j) {
    const d = BeamSettings();
    T pick<T>(String key, T fallback) {
      final v = j[key];
      if (v is T) return v;
      if (fallback is double && v is num) return v.toDouble() as T;
      return fallback;
    }

    E pickEnum<E extends Enum>(String key, List<E> values, E fallback) {
      final v = j[key];
      for (final e in values) {
        if (e.name == v) return e;
      }
      return fallback;
    }

    // Imported files are untrusted: numbers outside the range the app can
    // use (e.g. port 0, which made the connection server fail to start)
    // fall back to the default.
    int pickInt(String key, int fallback, int min, int max) {
      final v = pick(key, fallback);
      return v >= min && v <= max ? v : fallback;
    }

    double pickDouble(String key, double fallback, double min, double max) {
      final v = pick(key, fallback);
      return v.isFinite && v >= min && v <= max ? v : fallback;
    }

    String pickOneOf(String key, String fallback, Set<String> allowed) {
      final v = pick(key, fallback);
      return allowed.contains(v) ? v : fallback;
    }

    final name = pick('deviceName', d.deviceName).trim();
    return BeamSettings(
      deviceName: name.isEmpty
          ? d.deviceName
          : (name.length > 40 ? name.substring(0, 40) : name),
      themeMode: pickEnum('themeMode', ThemeMode.values, d.themeMode),
      accentIndex: pickInt('accentIndex', d.accentIndex, 0, 63),
      // Older builds saved an on/off switch for glass.
      themeStyle: j['glassEffects'] == false && j['themeStyle'] == null
          ? ThemeStyle.solid
          : pickEnum('themeStyle', ThemeStyle.values, d.themeStyle),
      resolution: pickInt('resolution', d.resolution, 360, 2160),
      fps: pickInt('fps', d.fps, 10, 120),
      autoBitrate: pick('autoBitrate', d.autoBitrate),
      bitrateMbps: pickDouble('bitrateMbps', d.bitrateMbps, 1, 80),
      codec: pickEnum('codec', VideoCodec.values, d.codec),
      encoder: pickEnum('encoder', Encoder.values, d.encoder),
      audioEnabled: pick('audioEnabled', d.audioEnabled),
      audioOutput: pickEnum('audioOutput', AudioOutput.values, d.audioOutput),
      micSharing: pick('micSharing', d.micSharing),
      connectionMode: pickEnum(
        'connectionMode',
        ConnectionMode.values,
        d.connectionMode,
      ),
      port: pickInt('port', d.port, 1024, 65535),
      signalingServer: _serverOrEmpty(
        pick('signalingServer', d.signalingServer),
      ),
      turnUrl: _turnUrlOrEmpty(pick('turnUrl', d.turnUrl)),
      turnUsername: _short(pick('turnUsername', d.turnUsername), 256),
      turnPassword: _short(pick('turnPassword', d.turnPassword), 256),
      autoConnectTrusted: pick('autoConnectTrusted', d.autoConnectTrusted),
      pointerSpeed: pickDouble('pointerSpeed', d.pointerSpeed, 0.2, 3),
      viewOnly: pick('viewOnly', d.viewOnly),
      showStatsOverlay: pick('showStatsOverlay', d.showStatsOverlay),
      screenOffWhileMirroring: pick(
        'screenOffWhileMirroring',
        d.screenOffWhileMirroring,
      ),
      alwaysOnTop: pick('alwaysOnTop', d.alwaysOnTop),
      requireApproval: pick('requireApproval', d.requireApproval),
      clipboardSync: pickEnum(
        'clipboardSync',
        ClipboardSync.values,
        d.clipboardSync,
      ),
      discoverable: pick('discoverable', d.discoverable),
      activeProfile: pick('activeProfile', d.activeProfile),
      passwordAccess: pick('passwordAccess', d.passwordAccess),
      passwordAsk: pick('passwordAsk', d.passwordAsk),
      passwordControl: pick('passwordControl', d.passwordControl),
      internetEnabled: pick('internetEnabled', d.internetEnabled),
      saveFolder: pick('saveFolder', d.saveFolder),
      orientation: pickOneOf('orientation', d.orientation, const {
        'auto',
        'portrait',
        'landscape',
      }),
      gamepadPreset: pickOneOf('gamepadPreset', d.gamepadPreset, const {
        'arrows',
        'wasd',
      }),
      swipeLeft: pickEnum('swipeLeft', SwipeAction.values, d.swipeLeft),
      swipeRight: pickEnum('swipeRight', SwipeAction.values, d.swipeRight),
      swipeUp: pickEnum('swipeUp', SwipeAction.values, d.swipeUp),
      swipeDown: pickEnum('swipeDown', SwipeAction.values, d.swipeDown),
      language: pickOneOf('language', d.language, supportedLanguages),
    );
  }
}

String _short(String s, int max) => s.length > max ? s.substring(0, max) : s;

/// Keeps [s] only if it's an encrypted (wss://) server address.
String _serverOrEmpty(String s) {
  final u = Uri.tryParse(s.trim());
  return u != null && u.scheme == 'wss' && u.host.isNotEmpty ? s.trim() : '';
}

/// Keeps [s] only if it's a valid relay address.
String _turnUrlOrEmpty(String s) => isValidTurnUrl(s.trim()) ? s.trim() : '';

/// True for `turn:host[:port][?transport=udp|tcp]` and `turns:…` (or '').
bool isValidTurnUrl(String s) =>
    s.isEmpty ||
    RegExp(r'^turns?:[A-Za-z0-9.\-\[\]:]+(\?transport=(udp|tcp))?$')
        .hasMatch(s);
