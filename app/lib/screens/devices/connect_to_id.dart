import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/internet_id.dart';
import '../../l10n/strings.dart';
import '../pairing/pairing_sheet.dart';
import '../../widgets/liquid.dart';

/// "Connect to ID" box: type another device's ID to reach it nearby or
/// over the internet.
class ConnectToId extends StatefulWidget {
  const ConnectToId({super.key});

  @override
  State<ConnectToId> createState() => _ConnectToIdState();
}

class _ConnectToIdState extends State<ConnectToId> {
  final _c = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final id = _c.text.replaceAll(' ', '');
    if (!InternetId.isValid(id)) {
      setState(() => _error = tr('Enter the 9-digit ID'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final peer = await AppScope.of(context).connection.resolveId(id);
      if (!mounted) return;
      setState(() => _busy = false);
      await showPairingSheet(context, peer: peer);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      child: GlassCard(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _c,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                    LengthLimitingTextInputFormatter(11),
                  ],
                  onSubmitted: (_) => _go(),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: tr('Connect to ID'),
                    hintText: '123 456 789',
                    errorText: _error,
                    errorMaxLines: 3,
                    prefixIcon: const Icon(Icons.connected_tv_rounded),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: FilledButton(
                  onPressed: _busy ? null : _go,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(56, 52),
                  ),
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : Text(tr('Connect')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
