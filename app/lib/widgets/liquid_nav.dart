import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'liquid.dart';

/// One place in the app's navigation.
class LiquidDestination {
  const LiquidDestination(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Glass navigation: a floating bar on phones ([Axis.horizontal]) or a
/// side rail on wider screens ([Axis.vertical]).
///
/// The highlight behind the selected item moves like a drop of liquid: its
/// leading edge sets off first and the trailing edge catches up, so it
/// stretches on the way and settles with a small bounce.
class LiquidNav extends StatefulWidget {
  const LiquidNav({
    super.key,
    required this.destinations,
    required this.index,
    required this.onSelect,
    this.axis = Axis.horizontal,
    this.showLabels = true,
    this.extended = false,
    this.leading,
  });

  final List<LiquidDestination> destinations;
  final int index;
  final ValueChanged<int> onSelect;
  final Axis axis;

  /// Labels under the icons (bar, narrow rail).
  final bool showLabels;

  /// Labels beside the icons (wide rail).
  final bool extended;

  /// Shown above the items in the rail, e.g. the logo.
  final Widget? leading;

  /// Height of the bar, or width of the narrow rail.
  static const thickness = 68.0;

  @override
  State<LiquidNav> createState() => _LiquidNavState();
}

class _LiquidNavState extends State<LiquidNav>
    with SingleTickerProviderStateMixin {
  late final AnimationController _move = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    value: 1,
  );
  late int _from = widget.index;

  @override
  void didUpdateWidget(LiquidNav old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index) {
      // Start from wherever the highlight is now, even mid-move.
      _from = old.index;
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      reduce ? _move.value = 1 : _move.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _move.dispose();
    super.dispose();
  }

  /// Edges of the highlight in item units, at animation time [t].
  (double, double) _edges(double t) {
    final from = _from.toDouble(), to = widget.index.toDouble();
    final forward = to >= from;
    // The edge in the direction of travel leads; the other trails.
    final lead = Curves.easeOutCubic.transform(t);
    final trail = Curves.easeOutBack.transform(
      ((t - 0.12) / 0.88).clamp(0.0, 1.0),
    );
    double at(double p) => from + (to - from) * p;
    return forward ? (at(trail), at(lead) + 1) : (at(lead), at(trail) + 1);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final horizontal = widget.axis == Axis.horizontal;
    final n = widget.destinations.length;
    final itemExtent = horizontal ? null : (widget.extended ? 52.0 : 64.0);

    Widget items(BoxConstraints c) {
      final unit = horizontal ? c.maxWidth / n : itemExtent!;
      return Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            animation: _move,
            builder: (context, _) {
              final (a, b) = _edges(_move.value);
              const inset = 5.0;
              final rect = horizontal
                  ? Rect.fromLTRB(
                      a * unit + inset,
                      inset,
                      b * unit - inset,
                      c.maxHeight - inset,
                    )
                  : Rect.fromLTRB(
                      inset,
                      a * unit + inset,
                      c.maxWidth - inset,
                      b * unit - inset,
                    );
              return Positioned.fromRect(
                rect: rect,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? 0.30
                          : 0.16,
                    ),
                    borderRadius: BorderRadius.circular(
                      horizontal ? (c.maxHeight - 2 * inset) / 2 : 16,
                    ),
                  ),
                ),
              );
            },
          ),
          Flex(
            direction: widget.axis,
            children: [
              for (var i = 0; i < n; i++)
                SizedBox(
                  width: horizontal ? unit : null,
                  height: horizontal ? null : unit,
                  child: _Item(
                    d: widget.destinations[i],
                    selected: i == widget.index,
                    showLabel: widget.showLabels,
                    beside: widget.extended,
                    onTap: () {
                      if (i != widget.index) HapticFeedback.selectionClick();
                      widget.onSelect(i);
                    },
                  ),
                ),
            ],
          ),
        ],
      );
    }

    if (horizontal) {
      // The bottom bar floats over scrolling pages, so it really blurs.
      return Glass(
        radius: LiquidNav.thickness / 2,
        strong: true,
        blur: true,
        child: SizedBox(
          height: LiquidNav.thickness,
          child: LayoutBuilder(builder: (context, c) => items(c)),
        ),
      );
    }
    return Glass(
      radius: 26,
      strong: true,
      child: SizedBox(
        width: widget.extended ? 232 : LiquidNav.thickness + 12,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.leading != null) ...[
                widget.leading!,
                const SizedBox(height: 18),
              ],
              // Scrolls if a short window can't fit every item.
              Flexible(
                child: SingleChildScrollView(
                  child: SizedBox(
                    height: itemExtent! * n,
                    child: LayoutBuilder(builder: (context, c) => items(c)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item({
    required this.d,
    required this.selected,
    required this.showLabel,
    required this.beside,
    required this.onTap,
  });

  final LiquidDestination d;
  final bool selected, showLabel, beside;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    final icon = AnimatedScale(
      scale: selected ? 1.08 : 1,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutBack,
      child: Icon(selected ? d.selectedIcon : d.icon, color: color, size: 24),
    );
    final label = Text(
      d.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (beside ? t.labelLarge : t.labelSmall)?.copyWith(
        color: color,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
    );
    return Semantics(
      selected: selected,
      button: true,
      label: d.label,
      excludeSemantics: true,
      child: _MaybeTooltip(
        message: showLabel || beside ? null : d.label,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          splashColor: Colors.transparent,
          child: beside
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      icon,
                      const SizedBox(width: 14),
                      Expanded(child: label),
                    ],
                  ),
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    icon,
                    if (showLabel) ...[
                      const SizedBox(height: 3),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: label,
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}

class _MaybeTooltip extends StatelessWidget {
  const _MaybeTooltip({required this.message, required this.child});
  final String? message;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      message == null ? child : Tooltip(message: message, child: child);
}

/// The BeamX mark: a plain rounded square, no gradient.
class BeamMark extends StatelessWidget {
  const BeamMark({super.key, this.size = 38, this.withName = false});
  final double size;
  final bool withName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mark = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.onSurface,
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(Icons.cast_rounded, color: scheme.surface, size: size * 0.55),
    );
    if (!withName) return Center(child: mark);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          mark,
          const SizedBox(width: 12),
          Text('BeamX', style: Theme.of(context).textTheme.titleLarge),
        ],
      ),
    );
  }
}

/// Whether the screen should use the phone layout (bottom bar).
bool useBottomBar(Size size) =>
    size.width < 640 && !(size.width > size.height && size.height < 430);
