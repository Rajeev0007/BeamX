import 'package:material_ui/material_ui.dart';

import '../../l10n/strings.dart';
import '../../services/security/password_auth.dart';

/// Asks for a new access password twice and returns only its derived key.
class PasswordDialog extends StatefulWidget {
  const PasswordDialog({super.key, required this.hostId});
  final String hostId;

  @override
  State<PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<PasswordDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  bool _show = false;
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final weak = PasswordAuth.weakness(_a.text);
    if (weak != null) {
      setState(() => _error = weak);
      return;
    }
    if (_a.text != _b.text) {
      setState(() => _error = tr('Passwords don\'t match'));
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    final key = await PasswordAuth.deriveKey(_a.text, widget.hostId);
    if (mounted) Navigator.pop(context, key);
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String label) => InputDecoration(
      labelText: label,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      suffixIcon: IconButton(
        icon: Icon(
          _show ? Icons.visibility_off_rounded : Icons.visibility_rounded,
        ),
        onPressed: () => setState(() => _show = !_show),
      ),
    );
    return AlertDialog(
      icon: const Icon(Icons.key_rounded, size: 36),
      title: Text(tr('Set access password')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              tr(
                'Anyone with this device\'s ID and this password can '
                'connect. Use a long password you don\'t use anywhere else.',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _a,
              obscureText: !_show,
              enabled: !_working,
              autofocus: true,
              decoration: deco(tr('Password')),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _b,
              obscureText: !_show,
              enabled: !_working,
              onSubmitted: (_) => _save(),
              decoration: deco(tr('Repeat password')),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _working ? null : _save,
          child: _working
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : Text(tr('Save')),
        ),
      ],
    );
  }
}
