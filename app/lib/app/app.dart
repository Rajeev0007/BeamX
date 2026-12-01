import 'package:material_ui/material_ui.dart';

import '../models/settings.dart';
import '../screens/shell.dart';
import '../services/platform/prompts.dart';
import 'app_scope.dart';
import '../widgets/liquid.dart';
import 'app_theme.dart';

class BeamXApp extends StatelessWidget {
  const BeamXApp({super.key, required this.services});

  final AppServices services;

  @override
  Widget build(BuildContext context) {
    final settings = services.settings;
    return AppScope(
      services: services,
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, child) {
          final s = settings.value;
          final seed = AppTheme.accent(s.accentIndex);
          final style = s.themeStyle;
          final midnight = style == ThemeStyle.midnight;
          return MaterialApp(
            title: 'BeamX',
            navigatorKey: navigatorKey,
            debugShowCheckedModeBanner: false,
            // Midnight is always dark.
            themeMode: midnight ? ThemeMode.dark : s.themeMode,
            // Cached, so changing an unrelated setting hands MaterialApp
            // the same theme and nothing re-animates.
            theme: AppTheme.of(seed, Brightness.light),
            darkTheme: AppTheme.of(seed, Brightness.dark, midnight: midnight),
            themeAnimationDuration: const Duration(milliseconds: 350),
            // The glass look and its moving background, under every page.
            builder: (context, page) => LiquidStyle(
              glass: style.glass,
              moving: style.moving,
              child: LiquidBackground(child: page ?? const SizedBox()),
            ),
            home: child,
          );
        },
        // Built once, so theme changes don't reset navigation state.
        child: const AppShell(),
      ),
    );
  }
}
