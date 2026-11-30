import 'dart:io';

import 'package:beamx/l10n/indirect_strings.dart';
import 'package:beamx/l10n/strings.dart';
import 'package:flutter_test/flutter_test.dart';

const _str = r"'(?:[^'\\\n]|\\.)*'";
final _call = RegExp('\\b(?:tr|msg)\\(\\s*((?:$_str\\s*)+)[,)]');
final _literal = RegExp(_str);
final _placeholder = RegExp(r'\{\w+\}');

String _unescape(String s) {
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (s[i] == r'\' && i + 1 < s.length) {
      final n = s[++i];
      out.write(switch (n) {
        'n' => '\n',
        't' => '\t',
        _ => n,
      });
    } else {
      out.write(s[i]);
    }
  }
  return out.toString();
}

/// Every text the code passes to tr() or msg() as a literal.
Set<String> _textsInCode() {
  final texts = <String>{...indirectStrings};
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    final name = f.uri.pathSegments.last;
    if (name.startsWith('strings') || name == 'indirect_strings.dart') {
      continue;
    }
    for (final m in _call.allMatches(f.readAsStringSync())) {
      texts.add(
        _literal
            .allMatches(m.group(1)!)
            .map(
              (l) =>
                  _unescape(l.group(0)!.substring(1, l.group(0)!.length - 1)),
            )
            .join(),
      );
    }
  }
  return texts;
}

List<String> _placeholders(String s) =>
    _placeholder.allMatches(s).map((m) => m.group(0)!).toList()..sort();

void main() {
  final texts = _textsInCode();

  test('the code has texts to translate', () {
    expect(texts.length, greaterThan(300));
  });

  test('texts use {placeholders}, not string interpolation', () {
    expect(texts.where((t) => t.contains(r'$')), isEmpty);
  });

  for (final code in ['hi', 'es']) {
    group(AppStrings.languages[code]!, () {
      final catalog = AppStrings.catalog(code);

      test('translates every text', () {
        expect(texts.where((t) => !catalog.containsKey(t)), isEmpty);
      });

      test('has no translations for texts that are gone', () {
        expect(catalog.keys.where((k) => !texts.contains(k)), isEmpty);
      });

      test('keeps the same placeholders', () {
        final wrong = [
          for (final e in catalog.entries)
            if (_placeholders(e.key).join() != _placeholders(e.value).join())
              e.key,
        ];
        expect(wrong, isEmpty);
      });

      test('has no empty translations', () {
        expect(catalog.entries.where((e) => e.value.trim().isEmpty), isEmpty);
      });
    });
  }

  group('tr', () {
    tearDown(() => AppStrings.use('en'));

    test('fills in placeholders', () {
      AppStrings.use('en');
      expect(
        tr('Send files to {name}', {'name': 'Laptop'}),
        'Send files to Laptop',
      );
    });

    test('translates into the chosen language', () {
      AppStrings.use('es');
      expect(tr('Cancel'), 'Cancelar');
      AppStrings.use('hi');
      expect(tr('Cancel'), 'रद्द करें');
    });

    test('falls back to English for unknown texts and languages', () {
      AppStrings.use('es');
      expect(tr('Not a real text'), 'Not a real text');
      expect(AppStrings.resolve('fr'), 'en');
    });

    test('reports whether the language changed', () {
      AppStrings.use('en');
      expect(AppStrings.use('es'), isTrue);
      expect(AppStrings.use('es'), isFalse);
    });
  });
}
