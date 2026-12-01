import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../l10n/strings.dart';
import '../../models/peer_device.dart';
import '../../widgets/pressable.dart';
import '../pairing/pairing_sheet.dart';
import '../../widgets/liquid.dart';

/// A nearby device in the Devices grid, with a signal dot that turns orange
/// and red as its announcements stop arriving.
class DeviceCard extends StatelessWidget {
  const DeviceCard({super.key, required this.peer});
  final PeerDevice peer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final trusted = AppScope.of(context).connection.isTrustedBy(peer);

    return Pressable(
      onTap: () => showPairingSheet(context, peer: peer),
      child: GlassCard(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(peer.icon, color: scheme.onSecondaryContainer),
                  ),
                  const Spacer(),
                  _SignalDot(lastSeen: peer.lastSeen),
                ],
              ),
              const Spacer(),
              Text(
                peer.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                '${peer.platformLabel} · ${peer.address}',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    trusted ? Icons.verified_user_rounded : Icons.wifi_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    trusted ? tr('Trusted · no code') : tr('Same Wi-Fi'),
                    style: TextStyle(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Green, orange or red by how long ago the device was last heard from.
/// Only this dot ticks every second, not the whole Devices screen.
class _SignalDot extends StatefulWidget {
  const _SignalDot({required this.lastSeen});
  final DateTime lastSeen;

  @override
  State<_SignalDot> createState() => _SignalDotState();
}

class _SignalDotState extends State<_SignalDot> {
  late final Timer _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final age = DateTime.now().difference(widget.lastSeen).inSeconds;
    final color = age <= 3
        ? Colors.green
        : age <= 6
        ? Colors.orange
        : Colors.red;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
