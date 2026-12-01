import 'package:beamx/models/settings.dart';
import 'package:beamx/models/stream_quality.dart';
import 'package:beamx/services/storage/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

void main() {
  group('BeamSettings', () {
    test('survives a JSON round trip', () {
      const s = BeamSettings(
        deviceName: 'Desk',
        themeMode: ThemeMode.dark,
        resolution: 1440,
        fps: 120,
        bitrateMbps: 30,
        codec: VideoCodec.av1,
        port: 50000,
        clipboardSync: ClipboardSync.toThisDevice,
        orientation: 'landscape',
        gamepadPreset: 'wasd',
      );
      final back = BeamSettings.fromJson(s.toJson());
      expect(back.toJson(), s.toJson());
    });

    test('ignores unknown and malformed values', () {
      final s = BeamSettings.fromJson({
        'fps': 'fast',
        'codec': 'mpeg2',
        'themeMode': 7,
        'unknown': true,
      });
      const d = BeamSettings();
      expect(s.fps, d.fps);
      expect(s.codec, d.codec);
      expect(s.themeMode, d.themeMode);
    });

    test('rejects values outside the usable range', () {
      final s = BeamSettings.fromJson({
        'port': 0,
        'resolution': 100000,
        'fps': 1,
        'bitrateMbps': 500,
        'pointerSpeed': -1,
        'orientation': 'sideways',
        'gamepadPreset': 'joystick',
        'deviceName': '   ',
      });
      const d = BeamSettings();
      expect(s.port, d.port);
      expect(s.resolution, d.resolution);
      expect(s.fps, d.fps);
      expect(s.bitrateMbps, d.bitrateMbps);
      expect(s.pointerSpeed, d.pointerSpeed);
      expect(s.orientation, d.orientation);
      expect(s.gamepadPreset, d.gamepadPreset);
      expect(s.deviceName, d.deviceName);
    });

    test('accepts whole numbers for decimal settings', () {
      expect(BeamSettings.fromJson({'bitrateMbps': 20}).bitrateMbps, 20.0);
    });

    test('limits the device name to 40 characters', () {
      expect(
        BeamSettings.fromJson({'deviceName': 'n' * 60}).deviceName,
        'n' * 40,
      );
    });
  });

  group('Theme style', () {
    test('round trips every style', () {
      for (final style in ThemeStyle.values) {
        final s = BeamSettings(themeStyle: style);
        expect(BeamSettings.fromJson(s.toJson()).themeStyle, style);
      }
    });

    test('old "glass effects off" loads as Solid', () {
      expect(
        BeamSettings.fromJson({'glassEffects': false}).themeStyle,
        ThemeStyle.solid,
      );
      expect(
        BeamSettings.fromJson({'glassEffects': true}).themeStyle,
        ThemeStyle.liquid,
      );
      expect(BeamSettings.fromJson({}).themeStyle, ThemeStyle.liquid);
    });

    test('only Liquid moves; only Liquid and Frost are glass', () {
      expect(ThemeStyle.values.where((s) => s.moving), [ThemeStyle.liquid]);
      expect(ThemeStyle.values.where((s) => s.glass), [
        ThemeStyle.liquid,
        ThemeStyle.frost,
      ]);
    });
  });

  group('SettingsStore', () {
    test('a change that changes nothing does not rebuild', () {
      final store = SettingsStore.memory();
      var notified = 0;
      store.addListener(() => notified++);
      store.update((s) => s.copyWith(themeStyle: s.themeStyle));
      expect(notified, 0);
      store.update((s) => s.copyWith(themeStyle: ThemeStyle.frost));
      expect(notified, 1);
      store.update((s) => s.copyWith(themeStyle: ThemeStyle.frost));
      expect(notified, 1);
      store.dispose();
    });

    test('importing other JSON changes nothing', () {
      final store = SettingsStore.memory(
        const BeamSettings(deviceName: 'Desk', port: 50123),
      );
      expect(store.importJson('{}'), isFalse);
      expect(store.importJson('{"name":"app","version":"1.0.0"}'), isFalse);
      expect(store.importJson('[1,2]'), isFalse);
      expect(store.importJson('not json'), isFalse);
      expect(store.value.deviceName, 'Desk');
      expect(store.value.port, 50123);
    });

    test('import keeps this device\'s name, folder and relay password', () {
      final from = SettingsStore.memory(
        const BeamSettings(
          deviceName: 'Other PC',
          saveFolder: r'C:\Users\other',
          fps: 30,
          themeStyle: ThemeStyle.midnight,
        ),
      );
      final export = from.exportJson();
      expect(export.contains('Other PC'), isFalse);
      expect(export.contains('saveFolder'), isFalse);

      final to = SettingsStore.memory(
        const BeamSettings(
          deviceName: 'Phone',
          saveFolder: '/sdcard/BeamX',
          turnPassword: 'secret',
        ),
      );
      expect(to.importJson(export), isTrue);
      expect(to.value.fps, 30);
      expect(to.value.themeStyle, ThemeStyle.midnight);
      expect(to.value.deviceName, 'Phone');
      expect(to.value.saveFolder, '/sdcard/BeamX');
      expect(to.value.turnPassword, 'secret');
    });

    test('an imported server must be an encrypted address', () {
      expect(
        BeamSettings.fromJson({'signalingServer': 'ws://evil.example'})
            .signalingServer,
        '',
      );
      expect(
        BeamSettings.fromJson({
          'signalingServer': 'wss://1-2-3-4.sslip.io/beamx',
        }).signalingServer,
        'wss://1-2-3-4.sslip.io/beamx',
      );
    });
  });

  group('StreamQuality', () {
    const fallback = StreamQuality(
      resolution: 1080,
      fps: 60,
      autoBitrate: true,
      mbps: 12,
      codec: VideoCodec.h264,
      audio: true,
    );

    test('clamps untrusted values', () {
      final q = StreamQuality.fromJson({
        'resolution': 99999,
        'fps': 1000,
        'mbps': 0.1,
        'codec': 'av1',
        'audio': false,
      }, fallback);
      expect(q.resolution, 2160);
      expect(q.fps, 120);
      expect(q.mbps, 1);
      expect(q.codec, VideoCodec.av1);
      expect(q.audio, isFalse);
    });

    test('keeps the fallback for missing or wrong types', () {
      expect(StreamQuality.fromJson('nope', fallback), fallback);
      expect(StreamQuality.fromJson({'fps': 'x'}, fallback).fps, 60);
    });

    test('automatic bitrate grows with resolution and frame rate', () {
      StreamQuality q(int r, int fps) => StreamQuality(
        resolution: r,
        fps: fps,
        autoBitrate: true,
        mbps: 1,
        codec: VideoCodec.h264,
        audio: false,
      );
      // 1080p30 ≈ 8 Mbps, as documented.
      expect(q(1080, 30).maxBitrate, closeTo(8.0e6, 0.2e6));
      expect(q(1080, 60).maxBitrate, greaterThan(q(1080, 30).maxBitrate));
      expect(q(2160, 120).maxBitrate, 60e6); // ceiling
      expect(q(360, 10).maxBitrate, 2e6); // floor
    });

    test('manual bitrate uses the chosen Mbps', () {
      final q = StreamQuality.fromJson({
        'autoBitrate': false,
        'mbps': 25,
      }, fallback);
      expect(q.maxBitrate, 25e6);
    });
  });
}
