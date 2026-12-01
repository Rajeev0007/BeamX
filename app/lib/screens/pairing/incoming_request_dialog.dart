import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/strings.dart';
import '../../services/connection/incoming_request.dart';
import '../../services/input/input_injector.dart';

/// Asks whether to allow another device to connect. Declines automatically
/// if the request expires or the other device gives up.
Future<void> showIncomingRequestDialog(
  BuildContext context,
  IncomingRequest req,
) async {
  HapticFeedback.mediumImpact();
  final viewing = req.mode == StreamMode.view;
  var open = true;
  var trust = false;
  var control = false;
  BuildContext? dialog;
  // Close the dialog if the request expires or the other device gives up.
  // Only the dialog itself is popped, never a screen under it (a tap on
  // Decline may already have closed it).
  req.decided.then((_) {
    final d = dialog;
    if (open && d != null && d.mounted && ModalRoute.of(d)?.isCurrent == true) {
      open = false;
      Navigator.of(d).pop();
    }
  });
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (d) {
      dialog = d;
      final scheme = Theme.of(d).colorScheme;
      return StatefulBuilder(
        builder: (d, setState) => AlertDialog(
          icon: Icon(
            viewing ? Icons.visibility_rounded : Icons.cast_rounded,
            color: scheme.primary,
            size: 36,
          ),
          title: Text(
            viewing
                ? tr('{name} wants to view your screen', {'name': req.name})
                : tr('{name} wants to show their screen', {'name': req.name}),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                viewing
                    ? tr(
                        'They will see everything on your screen, including '
                        'notifications, until you stop sharing.',
                      )
                    : tr('Their screen will appear on this device.'),
              ),
              const SizedBox(height: 8),
              Text(
                req.alreadyTrusted
                    ? tr('Address: {address} · Trusted device', {
                        'address': req.address,
                      })
                    : tr('Address: {address}', {'address': req.address}),
              ),
              if (viewing && InputInjector.supported)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: control,
                  onChanged: (v) => setState(() => control = v ?? false),
                  title: Text(tr('Let them control this device')),
                  subtitle: Text(
                    tr(
                      'Mouse, keyboard or touch. You can turn it off any time.',
                    ),
                  ),
                ),
              if (!req.alreadyTrusted) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: trust,
                  onChanged: (v) => setState(() => trust = v ?? false),
                  title: Text(tr('Trust this device')),
                  subtitle: Text(
                    tr(
                      'Next time it can connect without a code. '
                      'You can remove it in Settings.',
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                open = false;
                Navigator.pop(d, false);
              },
              child: Text(tr('Decline')),
            ),
            FilledButton(
              onPressed: () {
                open = false;
                Navigator.pop(d, true);
              },
              child: Text(viewing ? tr('Allow and share') : tr('Allow')),
            ),
          ],
        ),
      );
    },
  );
  open = false;
  if (ok ?? false) {
    req.accept(trust: trust, control: control);
  } else {
    req.decline();
  }
}
