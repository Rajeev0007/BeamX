import 'dart:convert';

import 'package:beamx/models/settings.dart';
import 'package:beamx/services/storage/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no relay by default', () {
    expect(const BeamSettings().turnServer, isNull);
  });

  test('a relay becomes an ICE server with UDP and TCP', () {
    const s = BeamSettings(
      turnUrl: 'turn:relay.example.com:3478',
      turnUsername: 'me',
      turnPassword: 'secret',
    );
    expect(s.turnServer, {
      'urls': [
        'turn:relay.example.com:3478',
        'turn:relay.example.com:3478?transport=tcp',
      ],
      'username': 'me',
      'credential': 'secret',
    });
  });

  test('relay addresses are checked', () {
    expect(isValidTurnUrl(''), isTrue);
    expect(isValidTurnUrl('turn:1.2.3.4:3478'), isTrue);
    expect(isValidTurnUrl('turns:relay.example.com:443?transport=tcp'), isTrue);
    expect(isValidTurnUrl('http://relay.example.com'), isFalse);
    expect(isValidTurnUrl('turn:relay example'), isFalse);
    expect(BeamSettings.fromJson({'turnUrl': 'stun:x'}).turnUrl, '');
  });

  test('exported settings leave out the relay password', () {
    final store = SettingsStore.memory(
      const BeamSettings(turnUrl: 'turn:r.example:3478', turnPassword: 'pw'),
    );
    final out = jsonDecode(store.exportJson()) as Map;
    expect(out['turnUrl'], 'turn:r.example:3478');
    expect(out.containsKey('turnPassword'), isFalse);
  });
}
