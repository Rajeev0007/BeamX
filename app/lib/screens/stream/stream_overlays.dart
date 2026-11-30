import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../l10n/strings.dart';
import '../../services/platform/battery.dart';
import '../../services/session/beam_session.dart';

/// Dims the stream with a spinner while connecting or reconnecting.
class ConnectingOverlay extends StatelessWidget {
  const ConnectingOverlay({super.key, this.text = 'Connecting…'});
  final String text;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              tr(text),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}

/// Always visible while this device's screen is shared, so sharing can
/// never happen silently.
class SharingPill extends StatelessWidget {
  const SharingPill({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.red.shade600,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.fiber_manual_record,
              size: 12,
              color: Colors.white,
            ),
            const SizedBox(width: 6),
            Text(
              tr('Your screen is being shared'),
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live resolution, frame rate, bitrate and ping.
class StatsOverlay extends StatelessWidget {
  const StatsOverlay({super.key, required this.session});
  final BeamSession session;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(
      color: Colors.white,
      fontSize: 13,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    return ValueListenableBuilder<StreamStats>(
      valueListenable: session.stats,
      builder: (context, st, _) {
        String n(num? v, [String unit = '']) =>
            v == null ? '—' : '${v.round()}$unit';
        final mbps = st.kbps == null
            ? '—'
            : (st.kbps! / 1000).toStringAsFixed(1);
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Video  ${st.width ?? '—'}×${st.height ?? '—'}'
                '${st.codec == null ? '' : ' · ${st.codec}'}',
                style: style,
              ),
              Text('FPS    ${n(st.fps)}', style: style),
              Text('Rate   $mbps Mbps', style: style),
              Text('Ping   ${n(st.rttMs, ' ms')}', style: style),
            ],
          ),
        );
      },
    );
  }
}

/// Sharer: explains what to allow in the OS before remote control works.
class ControlProblemBanner extends StatelessWidget {
  const ControlProblemBanner({super.key, required this.session});
  final BeamSession session;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: session.link.controlProblem,
      builder: (context, problem, _) {
        if (problem == null) return const SizedBox.shrink();
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Material(
              color: Colors.amber.shade800,
              borderRadius: BorderRadius.circular(16),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.white,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '${tr('Remote control needs permission.')} '
                        '${tr(problem)}',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    TextButton(
                      onPressed: session.link.openControlSettings,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                      ),
                      child: Text(tr('Open settings')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The other device's battery, when it's a phone or tablet that sends it.
class BatteryChip extends StatelessWidget {
  const BatteryChip({super.key, required this.battery});
  final ValueListenable<BatteryLevel?> battery;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BatteryLevel?>(
      valueListenable: battery,
      builder: (context, b, _) {
        if (b == null) return const SizedBox.shrink();
        final low = b.percent <= 15 && !b.charging;
        final icon = b.charging
            ? Icons.battery_charging_full_rounded
            : low
            ? Icons.battery_alert_rounded
            : Icons.battery_std_rounded;
        return Tooltip(
          message: b.charging
              ? tr('Other device: {percent}%, charging', {'percent': b.percent})
              : tr('Other device: {percent}%', {'percent': b.percent}),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: low ? Colors.redAccent : Colors.white,
                ),
                const SizedBox(width: 4),
                Text(
                  '${b.percent}%',
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
