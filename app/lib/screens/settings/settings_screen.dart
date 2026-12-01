import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../l10n/strings.dart';
import '../../widgets/app_footer.dart';
import '../../widgets/page_header.dart';
import '../../widgets/liquid.dart';
import 'settings_entries.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).settings;
    final visible = settingsEntries.where((e) => e.matches(_query)).toList();
    final sections = <String, List<SettingsEntry>>{};
    for (final e in visible) {
      sections.putIfAbsent(e.section, () => []).add(e);
    }

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final s = store.value;
        return ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            PageHeader(
              title: tr('Settings'),
              subtitle: tr('Profile: {name}', {'name': tr(s.activeProfile)}),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: SearchBar(
                hintText: tr('Search settings'),
                leading: const Icon(Icons.search_rounded),
                elevation: const WidgetStatePropertyAll(0),
                onChanged: (v) => setState(() => _query = v.trim()),
              ),
            ),
            if (sections.isEmpty)
              Padding(
                padding: const EdgeInsets.all(48),
                child: Center(child: Text(tr('No settings match your search'))),
              ),
            for (final entry in sections.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 20, 24, 8),
                child: Text(
                  tr(entry.key).toUpperCase(),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: GlassCard(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final e in entry.value)
                        KeyedSubtree(
                          key: ValueKey(e.title),
                          child: e.build(context, store, s),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const AppFooter(),
          ],
        );
      },
    );
  }
}
