/// Small text helpers shared by services and screens.
library;

/// "1.5 MB", "820 KB", "12 B".
String formatBytes(int b) {
  if (b < 1024) return '$b B';
  const units = ['KB', 'MB', 'GB'];
  var v = b / 1024;
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${units[i]}';
}

/// Formats a 6-digit pairing code "123456" as "123 456".
String formatCode(String c) =>
    c.length == 6 ? '${c.substring(0, 3)} ${c.substring(3)}' : c;

final _controlChars = RegExp(r'[\u0000-\u001F\u007F]');

/// Cleans untrusted text from another device for display: removes control
/// characters, trims, and limits it to [maxLength] characters. Returns
/// [fallback] if nothing is left.
String cleanText(
  String s,
  int maxLength, {
  String fallback = 'Unnamed device',
}) {
  final cleaned = s.replaceAll(_controlChars, '').trim();
  final short = cleaned.length > maxLength
      ? cleaned.substring(0, maxLength)
      : cleaned;
  return short.isEmpty ? fallback : short;
}
