import 'package:material_ui/material_ui.dart';

// Reusable rows for the Settings list.

class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.title,
    required this.icon,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String title;
  final IconData icon;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final o in options.entries)
              ChoiceChip(
                label: Text(o.value),
                selected: o.key == value,
                onSelected: (_) => onChanged(o.key),
              ),
          ],
        ),
      ),
    );
  }
}

class DropdownRow<T> extends StatelessWidget {
  const DropdownRow({
    super.key,
    required this.title,
    required this.icon,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String title;
  final IconData icon;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(items[value] ?? ''),
      trailing: PopupMenuButton<T>(
        initialValue: value,
        onSelected: onChanged,
        icon: const Icon(Icons.expand_more_rounded),
        itemBuilder: (_) => [
          for (final i in items.entries)
            PopupMenuItem(value: i.key, child: Text(i.value)),
        ],
      ),
    );
  }
}

class SettingsTextRow extends StatefulWidget {
  const SettingsTextRow({
    super.key,
    required this.title,
    required this.icon,
    required this.initial,
    required this.validate,
    required this.onSaved,
    this.hint,
    this.numeric = false,
    this.obscure = false,
  });

  /// Hide the text, for passwords.
  final bool obscure;

  final String title;
  final IconData icon;
  final String initial;
  final String? hint;
  final bool numeric;
  final String? Function(String) validate;
  final ValueChanged<String> onSaved;

  @override
  State<SettingsTextRow> createState() => _SettingsTextRowState();
}

class _SettingsTextRowState extends State<SettingsTextRow> {
  late final _c = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void didUpdateWidget(SettingsTextRow old) {
    super.didUpdateWidget(old);
    // Reflect outside changes (e.g. reset or profile import).
    if (widget.initial != old.initial && widget.initial != _c.text) {
      _c.text = widget.initial;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final err = widget.validate(_c.text);
    setState(() => _error = err);
    if (err == null && _c.text != widget.initial) widget.onSaved(_c.text);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Focus(
        onFocusChange: (has) {
          if (!has) _submit();
        },
        child: TextField(
          controller: _c,
          keyboardType: widget.numeric ? TextInputType.number : null,
          obscureText: widget.obscure,
          autocorrect: !widget.obscure,
          enableSuggestions: !widget.obscure,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: widget.title,
            hintText: widget.hint,
            errorText: _error,
            prefixIcon: Icon(widget.icon),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
    );
  }
}

class ColorDot extends StatelessWidget {
  const ColorDot({
    super.key,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.onSurface
                : Colors.transparent,
            width: 3,
          ),
        ),
        child: selected
            ? const Icon(Icons.check_rounded, color: Colors.white, size: 18)
            : null,
      ),
    );
  }
}
