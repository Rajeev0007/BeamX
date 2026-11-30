import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/format.dart';
import '../../l10n/strings.dart';
import '../../services/internet/internet_relay.dart';

/// This device's name, ID, pairing code and reachability, at the top of
/// the Devices screen.
class ThisDeviceCard extends StatelessWidget {
  const ThisDeviceCard({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final store = scope.settings;
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final on = scheme.onPrimaryContainer;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final s = store.value;
          final id = InternetId.format(scope.connection.myId);
          return Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                colors: [scheme.primaryContainer, scheme.tertiaryContainer],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s.deviceName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleSmall?.copyWith(color: on),
                      ),
                    ),
                    Switch(
                      value: s.discoverable,
                      onChanged: (v) =>
                          store.update((x) => x.copyWith(discoverable: v)),
                    ),
                  ],
                ),
                Text(tr('Your ID'), style: t.labelLarge?.copyWith(color: on)),
                Row(
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SelectableText(
                          id,
                          style: t.headlineMedium?.copyWith(
                            color: on,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 2,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('Copy ID'),
                      color: on,
                      icon: const Icon(Icons.copy_rounded),
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: scope.connection.myId),
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(tr('ID copied'))),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ValueListenableBuilder<String>(
                      valueListenable: scope.pairing.code,
                      builder: (context, code, _) => _Chip(
                        icon: Icons.pin_rounded,
                        text: tr('Code {code}', {'code': formatCode(code)}),
                      ),
                    ),
                    if (s.passwordAccess)
                      ValueListenableBuilder<bool>(
                        valueListenable: scope.trust.passwordSet,
                        builder: (context, set, _) => set
                            ? _Chip(
                                icon: Icons.key_rounded,
                                text: tr('Password on'),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ValueListenableBuilder<RelayStatus>(
                      valueListenable: scope.connection.relayStatus,
                      builder: (context, r, _) => _Chip(
                        icon: r.state == RelayState.online
                            ? Icons.public_rounded
                            : Icons.public_off_rounded,
                        text: switch (r.state) {
                          RelayState.off => tr('Local network only'),
                          RelayState.connecting => tr(
                            'Connecting to internet…',
                          ),
                          RelayState.online => tr('Reachable from anywhere'),
                          RelayState.error => tr('Internet: {status}', {
                            'status': tr(r.message ?? msg('offline')),
                          }),
                        },
                      ),
                    ),
                    _Chip(
                      icon: s.discoverable
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_rounded,
                      text: s.discoverable
                          ? tr('Visible nearby')
                          : tr('Hidden'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.onPrimaryContainer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: on.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: on),
          const SizedBox(width: 6),
          Text(
            text,
            style: TextStyle(color: on, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
