import '../l10n/strings.dart';

/// What a three-finger swipe does when controlling a computer from a
/// phone or tablet (Settings → Control & display).
enum SwipeAction {
  nextApp,
  previousApp,
  allWindows,
  desktop,
  closeWindow,
  none,
}

extension SwipeActionInfo on SwipeAction {
  String get label => switch (this) {
    SwipeAction.nextApp => tr('Next app'),
    SwipeAction.previousApp => tr('Previous app'),
    SwipeAction.allWindows => tr('Show all windows'),
    SwipeAction.desktop => tr('Show the desktop'),
    SwipeAction.closeWindow => tr('Close the window'),
    SwipeAction.none => tr('Nothing'),
  };

  /// The keys to press on a computer running [platform] (windows, macos or
  /// linux), in order; they're released in reverse.
  List<String> keysFor(String platform) {
    final mac = platform == 'macos';
    return switch (this) {
      SwipeAction.nextApp => [mac ? 'meta' : 'alt', 'tab'],
      SwipeAction.previousApp => [mac ? 'meta' : 'alt', 'shift', 'tab'],
      // Mission Control / Activities / Task View.
      SwipeAction.allWindows =>
        mac
            ? ['ctrl', 'up']
            : platform == 'linux'
            ? ['meta']
            : ['meta', 'tab'],
      SwipeAction.desktop => mac ? ['ctrl', 'down'] : ['meta', 'd'],
      SwipeAction.closeWindow => mac ? ['meta', 'w'] : ['alt', 'f4'],
      SwipeAction.none => const [],
    };
  }
}

/// The four three-finger swipes.
class SwipeShortcuts {
  const SwipeShortcuts({
    this.left = SwipeAction.previousApp,
    this.right = SwipeAction.nextApp,
    this.up = SwipeAction.allWindows,
    this.down = SwipeAction.desktop,
  });

  final SwipeAction left;
  final SwipeAction right;
  final SwipeAction up;
  final SwipeAction down;
}
