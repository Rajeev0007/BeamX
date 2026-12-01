import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// How BeamX draws its surfaces. Glass draws see-through panels over the
/// colour pools; off draws plain solid panels (lighter on older phones).
/// [moving] lets the pools drift.
class LiquidStyle extends InheritedWidget {
  const LiquidStyle({
    super.key,
    required this.glass,
    this.moving = true,
    required super.child,
  });

  final bool glass;
  final bool moving;

  static bool glassOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiquidStyle>()?.glass ?? true;

  static bool movingOf(BuildContext context) {
    final style = context.dependOnInheritedWidgetOfExactType<LiquidStyle>();
    return style == null || (style.glass && style.moving);
  }

  @override
  bool updateShouldNotify(LiquidStyle old) =>
      old.glass != glass || old.moving != moving;
}

/// A soft background of slowly drifting colour pools in the accent colour.
/// Moves only a few pixels a second, redraws ten times a second at most,
/// and stops while hidden, in the background, or with reduced motion.
class LiquidBackground extends StatefulWidget {
  const LiquidBackground({super.key, required this.child});
  final Widget child;

  /// Screens that cover the whole window (the stream) pause it while
  /// shown, so it doesn't redraw underneath them.
  static final ValueNotifier<int> coveredBy = ValueNotifier(0);

  @override
  State<LiquidBackground> createState() => _LiquidBackgroundState();
}

class _LiquidBackgroundState extends State<LiquidBackground>
    with WidgetsBindingObserver {
  final _time = ValueNotifier<double>(0);
  Timer? _timer;
  bool _visible = true;
  final _started = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LiquidBackground.coveredBy.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    _sync();
  }

  bool get _shouldMove =>
      mounted &&
      _visible &&
      LiquidBackground.coveredBy.value == 0 &&
      LiquidStyle.movingOf(context) &&
      !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  void _sync() {
    if (!mounted) return;
    if (_shouldMove) {
      _timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
        _time.value =
            DateTime.now().difference(_started).inMilliseconds / 1000.0;
      });
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LiquidBackground.coveredBy.removeListener(_sync);
    _timer?.cancel();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = LiquidStyle.glassOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: theme.scaffoldBackgroundColor),
        if (glass)
          RepaintBoundary(
            child: CustomPaint(
              painter: _PoolsPainter(
                _time,
                theme.colorScheme.primary,
                theme.brightness == Brightness.dark,
              ),
            ),
          ),
        widget.child,
      ],
    );
  }
}

class _PoolsPainter extends CustomPainter {
  _PoolsPainter(this.time, this.accent, this.dark) : super(repaint: time);

  final ValueListenable<double> time;
  final Color accent;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final hsl = HSLColor.fromColor(accent);
    // The accent, a quieter neighbour and a near-neutral, so the screen
    // reads as one colour, not a rainbow.
    final pools = <(Color, double, double, double, double)>[
      (accent, 0.18, 0.12, 0.62, 47),
      (
        hsl
            .withHue((hsl.hue + 28) % 360)
            .withSaturation(hsl.saturation * 0.7)
            .toColor(),
        0.82,
        0.30,
        0.55,
        61,
      ),
      (
        hsl
            .withHue((hsl.hue + 320) % 360)
            .withSaturation(hsl.saturation * 0.45)
            .toColor(),
        0.45,
        0.92,
        0.70,
        73,
      ),
    ];
    final r = size.shortestSide;
    for (final (color, x, y, radius, period) in pools) {
      final a = 2 * math.pi * t / period;
      final c = Offset(
        size.width * (x + 0.06 * math.sin(a)),
        size.height * (y + 0.05 * math.cos(a * 1.3)),
      );
      final rad = r * radius * (1 + 0.06 * math.sin(a * 0.7));
      canvas.drawCircle(
        c,
        rad,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: dark ? 0.30 : 0.26),
              color.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: rad)),
      );
    }
  }

  @override
  bool shouldRepaint(_PoolsPainter old) =>
      old.accent != accent || old.dark != dark || old.time != time;
}

/// A glass panel with a light edge on top. Solid when glass is off.
///
/// Only panels that float over changing content (the nav bar) set [blur]:
/// a real backdrop blur costs a full extra pass per panel every frame,
/// and a screen full of blurred cards made scrolling and switching
/// options stutter. Cards sit over the soft colour pools, which already
/// look blurred, so a translucent gradient reads the same.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding,
    this.tint,
    this.strong = false,
    this.blur = false,
  });

  /// Blur what's behind the panel. Expensive; see the class comment.
  final bool blur;

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  /// A colour washed into the glass, e.g. the accent for a selected item.
  final Color? tint;

  /// More opaque, for panels that hold a lot of text over a busy picture.
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shape = BorderRadius.circular(radius);
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    if (!LiquidStyle.glassOf(context)) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            (tint ?? Colors.transparent).withValues(alpha: 0.14),
            scheme.surfaceContainerLow,
          ),
          borderRadius: shape,
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: ClipRRect(borderRadius: shape, child: content),
      );
    }

    final top = dark ? 0.10 : 0.78;
    final bottom = dark ? 0.04 : 0.52;
    final boost = strong ? (dark ? 0.12 : 0.15) : 0.0;
    Color layer(double a) => Color.alphaBlend(
      (tint ?? Colors.transparent).withValues(alpha: 0.16),
      (dark ? Colors.white : Colors.white).withValues(alpha: a + boost),
    );
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [layer(top), layer(bottom)],
        ),
        // The light catching the top edge.
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? 0.12 : 0.85),
          width: 1,
        ),
      ),
      child: content,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.35 : 0.08),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: blur
            ? BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: panel,
              )
            : panel,
      ),
    );
  }
}

/// A drop-in for Card: the same child, on glass.
class GlassCard extends StatelessWidget {
  const GlassCard({super.key, this.child, this.clipBehavior, this.tint});
  final Widget? child;

  /// Accepted for compatibility with Card; glass always clips.
  final Clip? clipBehavior;
  final Color? tint;

  @override
  Widget build(BuildContext context) => Glass(
    tint: tint,
    child: Material(
      type: MaterialType.transparency,
      child: child ?? const SizedBox(),
    ),
  );
}

/// Makes [child] respond to touch and mouse: it lifts slightly on hover,
/// presses in when touched, and a soft light follows the pointer.
class LiquidPressable extends StatefulWidget {
  const LiquidPressable({
    super.key,
    required this.child,
    this.onTap,
    this.radius = 22,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;

  @override
  State<LiquidPressable> createState() => _LiquidPressableState();
}

class _LiquidPressableState extends State<LiquidPressable> {
  bool _hover = false, _down = false;
  Offset? _light;

  void _at(Offset p) => setState(() => _light = p);

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final scale = !enabled || reduce
        ? 1.0
        : _down
        ? 0.975
        : (_hover ? 1.01 : 1.0);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      button: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (e) => setState(() {
          _hover = true;
          _light = e.localPosition;
        }),
        onHover: (e) => _at(e.localPosition),
        onExit: (_) => setState(() {
          _hover = false;
          _light = null;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled
              ? (d) => setState(() {
                  _down = true;
                  _light = d.localPosition;
                })
              : null,
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onPanUpdate: enabled ? (d) => _at(d.localPosition) : null,
          onTap: enabled
              ? () {
                  HapticFeedback.selectionClick();
                  widget.onTap!();
                }
              : null,
          child: AnimatedScale(
            scale: scale,
            duration: Duration(milliseconds: _down ? 90 : 220),
            curve: _down ? Curves.easeOut : Curves.easeOutBack,
            child: Stack(
              children: [
                widget.child,
                // The light under the pointer.
                if (enabled && _light != null && (_hover || _down))
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(widget.radius),
                        child: CustomPaint(
                          painter: _LightPainter(
                            _light!,
                            dark,
                            _down ? 1.0 : 0.6,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LightPainter extends CustomPainter {
  _LightPainter(this.at, this.dark, this.strength);
  final Offset at;
  final bool dark;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.max(size.width, size.height) * 0.6;
    canvas.drawCircle(
      at,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: (dark ? 0.10 : 0.35) * strength),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: at, radius: r)),
    );
  }

  @override
  bool shouldRepaint(_LightPainter old) =>
      old.at != at || old.strength != strength || old.dark != dark;
}
