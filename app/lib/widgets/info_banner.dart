import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

/// A rounded warning box, e.g. "Can't receive connections on port …".
class InfoBanner extends StatelessWidget {
  const InfoBanner({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, color: scheme.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(color: scheme.onErrorContainer)),
          ),
        ],
      ),
    );
  }
}

/// Shows an [InfoBanner] while [message] holds text, and nothing otherwise.
class InfoBannerListener extends StatelessWidget {
  const InfoBannerListener({
    super.key,
    required this.message,
    this.padding = const EdgeInsets.fromLTRB(24, 12, 24, 0),
  });

  final ValueListenable<String?> message;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: message,
      builder: (context, text, _) => text == null
          ? const SizedBox.shrink()
          : Padding(
              padding: padding,
              child: InfoBanner(text: text),
            ),
    );
  }
}
