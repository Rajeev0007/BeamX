import 'package:material_ui/material_ui.dart';

import 'liquid.dart';

/// Makes a card respond to touch and mouse (see [LiquidPressable]).
class Pressable extends StatelessWidget {
  const Pressable({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      LiquidPressable(onTap: onTap, child: child);
}
