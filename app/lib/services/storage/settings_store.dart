import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/profile.dart';
import '../../models/settings.dart';

export '../../models/profile.dart' show CustomProfile;

/// Holds the current settings and saves every change to disk.
class SettingsStore extends ValueNotifier<BeamSettings> {
  SettingsStore._(this._prefs, super.value) {
    _lastJson = _savedJson = jsonEncode(value.toJson());
  }

  final SharedPreferences? _prefs;

  static const _key = 'beamx.settings.v1';
  static const _profilesKey = 'beamx.customProfiles.v1';

  /// Profiles the user saved: name → streaming settings.
  final ValueNotifier<List<CustomProfile>> customProfiles = ValueNotifier(
    const [],
  );

  void _loadProfiles() {
    try {
      final list = jsonDecode(_prefs?.getString(_profilesKey) ?? '[]');
      if (list is List) {
        customProfiles.value = List.unmodifiable([
          for (final j in list)
            if (j is Map<String, dynamic> &&
                j['name'] is String &&
                j['s'] is Map<String, dynamic>)
              CustomProfile(
                j['name'] as String,
                j['s'] as Map<String, dynamic>,
              ),
        ]);
      }
    } catch (_) {}
  }

  void _saveProfiles() => _prefs?.setString(
    _profilesKey,
    jsonEncode([
      for (final p in customProfiles.value) {'name': p.name, 's': p.values},
    ]),
  );

  /// Saves the current streaming settings as a profile called [name].
  void saveProfile(String name) {
    final v = value.toJson();
    final picked = {for (final k in CustomProfile.keys) k: v[k]};
    customProfiles.value = List.unmodifiable([
      ...customProfiles.value.where((p) => p.name != name),
      CustomProfile(name, picked),
    ]);
    _saveProfiles();
    update((s) => s.copyWith(activeProfile: name));
  }

  void deleteProfile(String name) {
    customProfiles.value = List.unmodifiable(
      customProfiles.value.where((p) => p.name != name),
    );
    _saveProfiles();
  }

  void applyProfile(CustomProfile p) {
    final merged = {...value.toJson(), ...p.values, 'activeProfile': p.name};
    update((_) => BeamSettings.fromJson(merged));
  }

  static Future<SettingsStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    var settings = BeamSettings(deviceName: defaultDeviceName());
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        settings = BeamSettings.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (e) {
        debugPrint('BeamX: ignoring unreadable settings ($e)');
      }
    }
    return SettingsStore._(prefs, settings).._loadProfiles();
  }

  /// In-memory store for tests.
  @visibleForTesting
  factory SettingsStore.memory([BeamSettings initial = const BeamSettings()]) =>
      SettingsStore._(null, initial);

  void update(BeamSettings Function(BeamSettings) change) {
    final next = change(value);
    final json = jsonEncode(next.toJson());
    // Nothing changed (e.g. the same chip tapped again): no rebuild.
    if (json == _lastJson) return;
    _lastJson = json;
    value = next;
    if (_prefs == null) return; // in memory: nothing to save
    // A single change (a tap) is saved at once. Sliders send a change for
    // every pixel: while changes keep coming, save once they settle.
    final now = DateTime.now();
    final burst = now.difference(_lastChange) < _settle;
    _lastChange = now;
    _saveTimer?.cancel();
    if (burst) {
      _saveTimer = Timer(_settle, flush);
    } else {
      unawaited(flush());
    }
  }

  static const _settle = Duration(milliseconds: 300);
  DateTime _lastChange = DateTime.fromMillisecondsSinceEpoch(0);

  String? _lastJson;
  String? _savedJson;
  Timer? _saveTimer;

  /// Writes pending changes now (also called when the app is paused).
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final json = _lastJson;
    final prefs = _prefs;
    if (prefs == null || json == null || json == _savedJson) return;
    _savedJson = json;
    try {
      if (!await prefs.setString(_key, json)) _savedJson = null;
    } catch (_) {
      _savedJson = null; // retried on the next save
    }
  }

  /// Settings that belong to this device and aren't exported or imported:
  /// the relay password (exports end up in chats and notes), the name (two
  /// devices with one name get mixed up) and the folder path (it doesn't
  /// exist on another device).
  static const _deviceOnly = {'turnPassword', 'deviceName', 'saveFolder'};

  /// The settings as JSON, without [_deviceOnly] settings.
  String exportJson() => const JsonEncoder.withIndent('  ')
      .convert(value.toJson()..removeWhere((k, _) => _deviceOnly.contains(k)));

  /// Applies an export on top of the current settings. Returns false if
  /// [json] isn't a BeamX settings export (any other JSON on the clipboard
  /// used to reset every setting).
  bool importJson(String json) {
    try {
      final map = jsonDecode(json);
      if (map is! Map<String, dynamic>) return false;
      final known = const BeamSettings().toJson().keys.toSet();
      if (map.keys.where(known.contains).length < 5) return false;
      update(
        (current) => BeamSettings.fromJson({
          ...current.toJson(),
          ...map..removeWhere((k, _) => _deviceOnly.contains(k)),
        }),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void reset() => update((_) => BeamSettings(deviceName: defaultDeviceName()));

  /// A friendly first-run name, e.g. "DESKTOP-42 (Windows)" or "Android phone".
  static String defaultDeviceName() {
    if (kIsWeb) return 'Browser';
    if (Platform.isAndroid) return 'Android phone';
    if (Platform.isIOS) return 'iPhone';
    final host = Platform.localHostname;
    final os = Platform.isWindows
        ? 'Windows'
        : Platform.isMacOS
        ? 'Mac'
        : 'Linux';
    return host.isEmpty || host == 'localhost' ? '$os PC' : '$host ($os)';
  }
}
