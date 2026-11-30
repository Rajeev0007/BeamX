import 'package:material_ui/material_ui.dart';

/// One toolbar action: shown as a button, or in the More menu when the bar
/// is too narrow.
class StreamAction {
  const StreamAction(
    this.icon,
    this.label,
    this.onTap, {
    this.color,
    this.active = false,
    this.pinned = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final bool active;

  /// Kept on the bar when space is short.
  final bool pinned;
}

/// A round toolbar button on the dark stream background.
class ToolbarButton extends StatelessWidget {
  const ToolbarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color? color;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      isSelected: active,
      style: IconButton.styleFrom(
        foregroundColor: color ?? Colors.white,
        disabledForegroundColor: Colors.white38,
        backgroundColor: active ? Colors.white24 : null,
      ),
      icon: Icon(icon),
    );
  }
}
