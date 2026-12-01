import 'package:material_ui/material_ui.dart';

import '../../app/app_theme.dart';
import '../../models/settings.dart';
import '../../widgets/liquid.dart';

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

/// A small live preview of one app style: its background with a panel on
/// it, in the current accent colour. Tapping picks it.
class StyleTile extends StatelessWidget {
  const StyleTile({
    super.key,
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final ThemeStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final midnight = style == ThemeStyle.midnight;
    final dark = midnight || theme.brightness == Brightness.dark;
    final accent = scheme.primary;
    final base = AppTheme.base(
      dark ? Brightness.dark : Brightness.light,
      midnight: midnight,
    );
    final panel = style.glass
        ? Colors.white.withValues(alpha: dark ? 0.12 : 0.70)
        : midnight
        ? const Color(0xFF14161A)
        : (dark ? const Color(0xFF1D2026) : Colors.white);

    return Semantics(
      selected: selected,
      label: style.label,
      child: LiquidPressable(
        onTap: onTap,
        radius: 18,
        child: SizedBox(
          width: 96,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                height: 68,
                decoration: BoxDecoration(
                  color: base,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: selected ? accent : scheme.outlineVariant,
                    width: selected ? 2.5 : 1,
                  ),
                  // Liquid and Frost show their colour pools.
                  gradient: style.glass
                      ? RadialGradient(
                          center: const Alignment(-0.7, -0.8),
                          radius: 1.3,
                          colors: [
                            accent.withValues(alpha: dark ? 0.55 : 0.40),
                            base,
                          ],
                        )
                      : null,
                ),
                padding: const EdgeInsets.all(12),
                child: Stack(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: panel,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: style.glass
                              ? Colors.white.withValues(
                                  alpha: dark ? 0.18 : 0.9,
                                )
                              : scheme.outlineVariant.withValues(alpha: 0.6),
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Container(
                        width: 22,
                        height: 6,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    if (style.moving)
                      Positioned(
                        right: 6,
                        bottom: 4,
                        child: Icon(
                          Icons.waves_rounded,
                          size: 14,
                          color: accent.withValues(alpha: 0.8),
                        ),
                      ),
                    if (selected)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: Icon(
                          Icons.check_circle_rounded,
                          size: 16,
                          color: accent,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                style.label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
