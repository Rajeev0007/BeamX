import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';

/// The app's navigator, so dialogs can be shown from outside widgets.
final navigatorKey = GlobalKey<NavigatorState>();

/// Questions services ask the user. Services take one of these instead of
/// showing dialogs themselves, so tests can answer for the user.
abstract class Prompts {
  const Prompts();

  /// The real dialogs, shown on top of the app.
  static const Prompts dialogs = _DialogPrompts();

  /// Asks whether to save an incoming file.
  Future<bool> confirmIncomingFile({
    required String from,
    required String name,
    required int size,
  });

  /// Lets the user pick which monitor to share. Null if cancelled.
  Future<DesktopCapturerSource?> chooseScreen(
    List<DesktopCapturerSource> sources,
  );
}

class _DialogPrompts extends Prompts {
  const _DialogPrompts();

  /// Returns false if there is no UI to ask with.
  @override
  Future<bool> confirmIncomingFile({
    required String from,
    required String name,
    required int size,
  }) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return false;
    final ok = await showDialog<bool>(
      context: ctx,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.file_download_rounded, size: 36),
        title: Text('$from wants to send you a file'),
        content: Text('$name\n${formatBytes(size)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Decline'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  @override
  Future<DesktopCapturerSource?> chooseScreen(
    List<DesktopCapturerSource> sources,
  ) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return sources.first;
    return showDialog<DesktopCapturerSource>(
      context: ctx,
      builder: (d) => SimpleDialog(
        title: const Text('Which screen do you want to share?'),
        children: [
          for (var i = 0; i < sources.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, sources[i]),
              child: ListTile(
                leading: const Icon(Icons.monitor_rounded),
                title: Text(
                  sources[i].name.isEmpty ? 'Screen ${i + 1}' : sources[i].name,
                ),
                subtitle: i == 0 ? const Text('Main screen') : null,
              ),
            ),
        ],
      ),
    );
  }
}
