import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows TERMS.md, PRIVACY.md or NOTICE as bundled with the app.
class LegalScreen extends StatefulWidget {
  const LegalScreen({super.key, required this.title, required this.asset});

  final String title;
  final String asset;

  static void open(BuildContext context, String title, String file) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              LegalScreen(title: title, asset: 'assets/legal/$file'),
        ),
      );

  @override
  State<LegalScreen> createState() => _LegalScreenState();
}

class _LegalScreenState extends State<LegalScreen> {
  // Loaded once, not on every rebuild.
  late final Future<String> _text = rootBundle.loadString(widget.asset);

  /// Light Markdown cleanup for plain-text display.
  static String _plain(String md) => md
      .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (m) => m[1]!)
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'^#+ ', multiLine: true), '')
      .replaceAllMapped(RegExp(r'^_(.+)_$', multiLine: true), (m) => m[1]!);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: FutureBuilder<String>(
        future: _text,
        builder: (context, snap) => snap.hasData
            ? SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: SelectableText(
                      _plain(snap.data!),
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(height: 1.5),
                    ),
                  ),
                ),
              )
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
