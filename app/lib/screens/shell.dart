import 'package:material_ui/material_ui.dart';

import '../app/app_scope.dart';
import '../l10n/strings.dart';
import '../services/connection/connection_service.dart';
import '../services/session/beam_session.dart';
import '../widgets/liquid_nav.dart';
import 'devices/devices_screen.dart';
import 'legal/terms_gate.dart';
import 'pairing/incoming_request_dialog.dart';
import 'profiles/profiles_screen.dart';
import 'settings/settings_screen.dart';
import 'stream/stream_screen.dart';
import 'transfers/transfers_screen.dart';

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const _destinations = [
  _Destination('Devices', Icons.devices_outlined, Icons.devices_rounded),
  _Destination('Transfers', Icons.swap_vert_outlined, Icons.swap_vert_rounded),
  _Destination(
    'Profiles',
    Icons.dashboard_customize_outlined,
    Icons.dashboard_customize_rounded,
  ),
  _Destination('Settings', Icons.settings_outlined, Icons.settings_rounded),
];

/// Main layout. Uses a bottom bar on phones, a side rail on tablets and
/// small windows, and an extended rail with labels on large screens.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  ConnectionService? _connection;
  BeamSession? _shownSession;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_connection != null) return;
    final scope = AppScope.of(context);
    final c = scope.connection;
    _connection = c;
    c.pending.addListener(_onPending);
    c.session.addListener(_onSession);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (await ensureTermsAccepted(context)) scope.services.start();
    });
  }

  @override
  void dispose() {
    _connection?.pending.removeListener(_onPending);
    _connection?.session.removeListener(_onSession);
    super.dispose();
  }

  /// Another device asked to connect: ask the user.
  void _onPending() {
    final req = _connection?.pending.value;
    if (req == null || !mounted) return;
    showIncomingRequestDialog(context, req);
  }

  /// A session started: open the streaming screen.
  void _onSession() {
    final s = _connection?.session.value;
    if (s == null || s == _shownSession || !mounted) return;
    _shownSession = s;
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (context, animation, secondary) =>
            StreamScreen(session: s),
        transitionsBuilder: (context, a, secondary, child) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
            scale: Tween(
              begin: 0.96,
              end: 1.0,
            ).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _page(int i) => switch (i) {
    0 => const DevicesScreen(),
    1 => const TransfersScreen(),
    2 => const ProfilesScreen(),
    _ => const SettingsScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final bar = useBottomBar(size);
    final extended = size.width >= 1100;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final body = AnimatedSwitcher(
      duration: Duration(milliseconds: reduce ? 0 : 320),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
          scale: Tween(begin: 0.985, end: 1.0).animate(anim),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_index), child: _page(_index)),
    );
    // Very wide windows: keep lines readable instead of stretching.
    final page = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1240),
        child: body,
      ),
    );
    final destinations = [
      for (final d in _destinations)
        LiquidDestination(tr(d.label), d.icon, d.selectedIcon),
    ];
    void select(int i) => setState(() => _index = i);

    if (bar) {
      final bottom = MediaQuery.paddingOf(context).bottom;
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Expanded(child: page),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  14,
                  6,
                  14,
                  bottom > 0 ? bottom : 12,
                ),
                child: LiquidNav(
                  destinations: destinations,
                  index: _index,
                  onSelect: select,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
              child: LiquidNav(
                axis: Axis.vertical,
                extended: extended,
                showLabels: !extended,
                destinations: destinations,
                index: _index,
                onSelect: select,
                leading: BeamMark(withName: extended),
              ),
            ),
            Expanded(child: page),
          ],
        ),
      ),
    );
  }
}
