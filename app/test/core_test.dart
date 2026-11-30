import 'package:beamx/core/format.dart';
import 'package:beamx/core/internet_id.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatBytes', () {
    test('uses the right unit', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1023), '1023 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(20 * 1024 * 1024), '20 MB');
      expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
    });
  });

  test('formatCode groups six digits', () {
    expect(formatCode('123456'), '123 456');
    expect(formatCode('12345'), '12345');
  });

  group('cleanText', () {
    test('removes control characters and trims', () {
      expect(cleanText('  Phone\u0000\n\u007F ', 40), 'Phone');
    });
    test('limits the length', () {
      expect(cleanText('x' * 50, 40), 'x' * 40);
    });
    test('falls back when nothing is left', () {
      expect(cleanText('\u0001\u0002', 40), 'Unnamed device');
      expect(cleanText('', 16, fallback: 'unknown'), 'unknown');
    });
  });

  group('InternetId', () {
    test('matches the server formula (server/beamx-signal.mjs)', () {
      // Values printed by shortIdFor() in the server.
      expect(InternetId.of('0123456789abcdef0123456789abcdef'), '261404022');
      expect(InternetId.of('a' * 32), '761859110');
    });
    test('formats and validates', () {
      expect(InternetId.format('123456789'), '123 456 789');
      expect(InternetId.isValid('123456789'), isTrue);
      expect(InternetId.isValid('12345678'), isFalse);
      expect(InternetId.isValid('12345678a'), isFalse);
    });
  });
}
