import 'package:beamx/app/app_theme.dart';
import 'package:beamx/models/settings.dart';
import 'package:beamx/screens/settings/settings_rows.dart';
import 'package:beamx/widgets/liquid.dart';
import 'package:beamx/widgets/liquid_nav.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _destinations = [
  // Long Hindi labels, to catch overflow on small phones.
  LiquidDestination('डिवाइस', Icons.devices_outlined, Icons.devices_rounded),
  LiquidDestination('ट्रांसफ़र', Icons.swap_vert_outlined, Icons.swap_vert),
  LiquidDestination('प्रोफ़ाइलें', Icons.dashboard_outlined, Icons.dashboard),
  LiquidDestination('सेटिंग्स', Icons.settings_outlined, Icons.settings),
];

Widget _app(Widget child, {bool glass = true, bool dark = false}) =>
    MaterialApp(
      theme: AppTheme.build(AppTheme.accents.first, Brightness.light),
      darkTheme: AppTheme.build(AppTheme.accents.first, Brightness.dark),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, page) => LiquidStyle(
        glass: glass,
        child: LiquidBackground(child: page!),
      ),
      home: Scaffold(backgroundColor: Colors.transparent, body: child),
    );

Future<void> _size(WidgetTester t, double w, double h) async {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  test('every accent builds a light and a dark theme', () {
    for (final a in AppTheme.accents) {
      for (final b in Brightness.values) {
        final theme = AppTheme.build(a, b);
        expect(theme.colorScheme.brightness, b);
      }
    }
    expect(AppTheme.accent(99), AppTheme.accents.last);
  });

  for (final (w, h) in [(320.0, 640.0), (412.0, 915.0), (600.0, 960.0)]) {
    testWidgets('bottom bar fits a ${w.round()} px phone', (t) async {
      await _size(t, w, h);
      var selected = 0;
      await t.pumpWidget(
        _app(
          StatefulBuilder(
            builder: (context, setState) => Align(
              alignment: Alignment.bottomCenter,
              child: LiquidNav(
                destinations: _destinations,
                index: selected,
                onSelect: (i) => setState(() => selected = i),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('सेटिंग्स'));
      await t.pumpAndSettle();
      expect(selected, 3);
      expect(t.takeException(), isNull);
    });
  }

  for (final (w, h, extended) in [
    (800.0, 600.0, false),
    (1440.0, 900.0, true),
    (900.0, 320.0, false), // short window: the rail scrolls
  ]) {
    testWidgets('side rail fits ${w.round()}×${h.round()}', (t) async {
      await _size(t, w, h);
      await t.pumpWidget(
        _app(
          Row(
            children: [
              LiquidNav(
                axis: Axis.vertical,
                extended: extended,
                showLabels: !extended,
                destinations: _destinations,
                index: 1,
                onSelect: (_) {},
                leading: BeamMark(withName: extended),
              ),
            ],
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(LiquidNav), findsOneWidget);
    });
  }

  testWidgets('phone landscape uses the rail, portrait the bar', (t) async {
    expect(useBottomBar(const Size(400, 860)), isTrue);
    expect(useBottomBar(const Size(860, 400)), isFalse);
    expect(useBottomBar(const Size(1024, 768)), isFalse);
  });

  for (final glass in [true, false]) {
    for (final dark in [false, true]) {
      testWidgets('glass card (glass: $glass, dark: $dark)', (t) async {
        var taps = 0;
        await t.pumpWidget(
          _app(
            Center(
              child: LiquidPressable(
                onTap: () => taps++,
                child: const GlassCard(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('Laptop'),
                  ),
                ),
              ),
            ),
            glass: glass,
            dark: dark,
          ),
        );
        // Cards never blur: a backdrop blur per card made switching
        // options and scrolling stutter.
        expect(find.byType(BackdropFilter), findsNothing);
        await t.tap(find.text('Laptop'));
        await t.pumpAndSettle();
        expect(taps, 1);
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('only the bottom bar blurs', (t) async {
    await _size(t, 412, 915);
    await t.pumpWidget(
      _app(
        Align(
          alignment: Alignment.bottomCenter,
          child: LiquidNav(
            destinations: _destinations,
            index: 0,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    await t.pumpWidget(
      _app(
        Align(
          alignment: Alignment.bottomCenter,
          child: LiquidNav(
            destinations: _destinations,
            index: 0,
            onSelect: (_) {},
          ),
        ),
        glass: false,
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  test('themes are cached, so settings changes do not re-animate', () {
    final a = AppTheme.accents.first;
    expect(
      identical(
        AppTheme.of(a, Brightness.dark),
        AppTheme.of(a, Brightness.dark),
      ),
      isTrue,
    );
    expect(
      identical(
        AppTheme.of(a, Brightness.dark),
        AppTheme.of(a, Brightness.dark, midnight: true),
      ),
      isFalse,
    );
  });

  test('Midnight is pure black and dark', () {
    for (final b in Brightness.values) {
      final t = AppTheme.build(AppTheme.accents.first, b, midnight: true);
      expect(t.brightness, Brightness.dark);
      expect(t.scaffoldBackgroundColor, Colors.black);
    }
  });

  for (final style in ThemeStyle.values) {
    testWidgets('${style.name} style tile', (t) async {
      var taps = 0;
      await t.pumpWidget(
        _app(
          Center(
            child: StyleTile(
              style: style,
              selected: style == ThemeStyle.liquid,
              onTap: () => taps++,
            ),
          ),
        ),
      );
      await t.tap(find.byType(StyleTile));
      await t.pumpAndSettle();
      expect(taps, 1);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the background rests while a stream covers it', (t) async {
    await t.pumpWidget(_app(const SizedBox()));
    LiquidBackground.coveredBy.value++;
    await t.pump(const Duration(seconds: 1));
    LiquidBackground.coveredBy.value--;
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
    // No timers may be left running when the test ends.
    await t.pumpWidget(const SizedBox());
  });
}
