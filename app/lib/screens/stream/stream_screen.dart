import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/diag_log.dart';
import '../../core/platform.dart';
import '../../services/input/input_injector.dart';
import '../../services/platform/prompts.dart';
import '../../services/platform/screen_capture.dart';
import '../../services/platform/window_control.dart';
import '../../services/session/beam_session.dart';
import '../../services/session/data_link.dart';
import '../../services/storage/settings_store.dart';
import 'remote_extras.dart';
import 'remote_surface.dart';
import 'stream_overlays.dart';
import 'stream_toolbar.dart';

/// Full-screen view of a live session with an auto-hiding toolbar.
///
/// Viewer: shows the other device's screen.
/// Sharer: shows that sharing is active, with a small local preview.
class StreamScreen extends StatefulWidget {
  const StreamScreen({super.key, required this.session});

  final BeamSession session;

  @override
  State<StreamScreen> createState() => _StreamScreenState();
}

class _StreamScreenState extends State<StreamScreen> {
  bool _toolbarVisible = true;
  Timer? _hideTimer;
  bool _popped = false;
  SettingsStore? _settings;

  /// Viewer: whether our input goes to the other device (when it allows).
  bool _controlOn = true;
  bool _fullScreen = false;
  bool _gamepad = false;
  bool _dropHover = false;

  void _toggleFullScreen() {
    setState(() => _fullScreen = !_fullScreen);
    WindowControl.setFullScreen(_fullScreen);
  }

  BeamSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    s.addListener(_onSession);
    _scheduleHide();
    // A sleeping screen pauses the app, and phones then cut its network,
    // which ended sessions with "connection lost". Stay awake meanwhile.
    WakelockPlus.enable().catchError((Object _) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The viewer's quality settings drive the stream.
    if (_settings != null) return;
    _settings = AppScope.of(context).settings..addListener(_onSettings);
    _controlOn = !_settings!.value.viewOnly;
    if (!s.isSharer && _settings!.value.alwaysOnTop)
      WindowControl.setOnTop(true);
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    s.removeListener(_onSession);
    _settings?.removeListener(_onSettings);
    WindowControl.setOnTop(false);
    WakelockPlus.disable().catchError((Object _) {});
    if (_fullScreen) WindowControl.setFullScreen(false);
    // Leaving the screen ends the session.
    s.close('You ended the session');
    super.dispose();
  }

  void _onSettings() {
    final store = _settings;
    if (!mounted || s.isSharer || store == null) return;
    s.requestQuality(StreamQuality.fromSettings(store.value));
    WindowControl.setOnTop(store.value.alwaysOnTop);
    setState(() {}); // e.g. new scroll speed
  }

  void _onSession() {
    if (!mounted) return;
    if (s.phase == SessionPhase.ended && !_popped) {
      _popped = true;
      final reason = s.endReason;
      final messenger = ScaffoldMessenger.of(context);
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        final nav = Navigator.of(context);
        // Close sheets and dialogs opened from the stream (quality, keyboard,
        // media remote, incoming file) along with it.
        if (!route.isCurrent) nav.popUntil((r) => r == route);
        nav.removeRoute(route);
      }
      final failed =
          reason != null &&
          (reason == BeamSession.couldNotConnect ||
              reason.startsWith('Connection lost') ||
              reason.startsWith('Could not'));
      if (failed) {
        // Real failures get an explanation and the log, not a toast.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _showFailure(reason),
        );
      } else if (reason != null && reason != 'You ended the session') {
        messenger.showSnackBar(
          SnackBar(content: Text(reason), behavior: SnackBarBehavior.floating),
        );
      }
      return;
    }
    setState(() {});
  }

  static void _showFailure(String reason) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    showDialog<void>(
      context: ctx,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.wifi_off_rounded, size: 36),
        title: const Text('The connection didn\'t work'),
        content: SingleChildScrollView(
          child: Text(
            '$reason\n\n'
            'Things to check:\n'
            '• Both devices run the same BeamX version.\n'
            '• Windows: reinstall with the latest BeamX-windows-setup.exe, or '
            'allow BeamX in Windows Defender Firewall for Private and Public '
            'networks.\n'
            '• Turn off VPN apps on both devices.\n'
            '• Guest or office Wi-Fi often blocks devices from talking to '
            'each other: try a phone hotspot.\n\n'
            'If it still fails, tap Copy log and send it to the developer.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(
                ClipboardData(
                  text: 'BeamX ${AppPlatform.name}\n${DiagLog.text}',
                ),
              );
              ScaffoldMessenger.of(d).showSnackBar(
                const SnackBar(content: Text('Diagnostics log copied')),
              );
            },
            child: const Text('Copy log'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _toolbarVisible = false);
    });
  }

  void _wake() {
    if (!_toolbarVisible) setState(() => _toolbarVisible = true);
    _scheduleHide();
  }

  @override
  Widget build(BuildContext context) {
    final page = _page(context);
    if (!AppPlatform.isDesktop) return page;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dropHover = true),
      onDragExited: (_) => setState(() => _dropHover = false),
      onDragDone: (d) {
        setState(() => _dropHover = false);
        final paths = [
          for (final f in d.files)
            if (f is DropItemFile && f.path.isNotEmpty) f.path,
        ];
        if (paths.isNotEmpty && s.link.ready.value) s.link.sendPaths(paths);
      },
      child: page,
    );
  }

  Widget _page(BuildContext context) {
    final store = AppScope.of(context).settings;
    return Scaffold(
      backgroundColor: Colors.black,
      body: MouseRegion(
        onHover: (_) => _wake(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _wake,
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) {
              final showStats = store.value.showStatsOverlay;
              return Stack(
                children: [
                  Positioned.fill(
                    child: s.isSharer ? _sharerView(context) : _viewerView(),
                  ),
                  if (s.phase == SessionPhase.connecting)
                    const Positioned.fill(child: ConnectingOverlay()),
                  if (s.reconnecting)
                    const Positioned.fill(
                      child: ConnectingOverlay(
                        text: 'Connection interrupted. Reconnecting…',
                      ),
                    ),
                  if (s.isSharer)
                    const Positioned(
                      top: 16,
                      left: 0,
                      right: 0,
                      child: SharingPill(),
                    ),
                  if (s.isSharer)
                    Positioned(
                      top: 64,
                      left: 16,
                      right: 16,
                      child: ControlProblemBanner(session: s),
                    ),
                  if (showStats)
                    Positioned(
                      top: s.isSharer ? 64 : 16,
                      right: 16,
                      child: StatsOverlay(session: s),
                    ),
                  if (_gamepad && !s.isSharer)
                    Positioned.fill(
                      child: GamepadOverlay(
                        link: s.link,
                        layout: store.value.gamepadPreset,
                        onClose: () => setState(() => _gamepad = false),
                      ),
                    ),
                  if (_dropHover)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black54,
                          child: Center(
                            child: Text(
                              'Drop to send to ${s.peerName}',
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOutCubic,
                    left: 0,
                    right: 0,
                    bottom: _toolbarVisible || s.isSharer ? 24 : -100,
                    child: Center(child: _toolbar(context, showStats)),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _viewerView() {
    final video = RTCVideoView(
      s.renderer,
      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
      filterQuality: FilterQuality.medium,
    );
    return ValueListenableBuilder<RemoteControlStatus>(
      valueListenable: s.link.remote,
      builder: (context, remote, _) => remote.allowed && _controlOn
          ? RemoteSurface(
              renderer: s.renderer,
              link: s.link,
              scrollSpeed: _settings?.value.pointerSpeed ?? 1.0,
              platform: remote.platform,
              child: video,
            )
          : InteractiveViewer(maxScale: 5, child: video),
    );
  }

  Widget _sharerView(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 80, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 480,
                  maxHeight: 300,
                ),
                child: AspectRatio(
                  aspectRatio: 16 / 10,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: Colors.white10,
                      child: RTCVideoView(s.renderer),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Sharing your screen with ${s.peerName}',
              textAlign: TextAlign.center,
              style: t.headlineSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'You can switch to other apps. Come back here or use the '
              'notification to stop.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 8),
            Text(
              s.sendingAudio
                  ? '🔊 Your device\'s sound is shared too'
                  : ScreenCapture.audioSupported
                  ? '🔇 Sound is not shared (turned off on the viewing device)'
                  : '🔇 Sharing sound from this device isn\'t supported yet',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }

  /// Every toolbar action for the current state, most important first.
  List<StreamAction> _actions(BuildContext context, bool showStats) {
    final store = AppScope.of(context).settings;
    final ready = s.link.ready.value;
    final remote = s.link.remote.value;
    final controlling = !s.isSharer && remote.allowed && _controlOn;
    return [
      StreamAction(
        s.isSharer ? Icons.stop_screen_share_rounded : Icons.call_end_rounded,
        s.isSharer ? 'Stop sharing' : 'Disconnect',
        () => Navigator.of(context).maybePop(),
        color: Colors.redAccent,
        pinned: true,
      ),
      if (s.isSharer)
        StreamAction(
          s.link.controlAllowed.value
              ? Icons.mouse_rounded
              : Icons.mouse_outlined,
          s.link.controlAllowed.value
              ? 'Remote control on (tap to turn off)'
              : 'Let ${s.peerName} control this device',
          !InputInjector.supported
              ? null
              : () => s.link.setControlAllowed(!s.link.controlAllowed.value),
          active: s.link.controlAllowed.value,
          pinned: true,
        ),
      if (!s.isSharer && remote.allowed)
        StreamAction(
          _controlOn ? Icons.mouse_rounded : Icons.mouse_outlined,
          _controlOn
              ? 'Controlling (tap to only watch)'
              : 'Watching (tap to control)',
          () => setState(() => _controlOn = !_controlOn),
          active: _controlOn,
          pinned: true,
        ),
      if (controlling)
        StreamAction(
          Icons.keyboard_rounded,
          'Keyboard',
          () => showRemoteKeyboard(context, s.link),
          pinned: true,
        ),
      if (controlling && remote.platform == 'android') ...[
        StreamAction(
          Icons.arrow_back_rounded,
          'Back',
          () => s.link.sendInput({'e': 'nav', 'a': 'back'}),
          pinned: true,
        ),
        StreamAction(
          Icons.circle_outlined,
          'Home',
          () => s.link.sendInput({'e': 'nav', 'a': 'home'}),
        ),
        StreamAction(
          Icons.crop_square_rounded,
          'Recent apps',
          () => s.link.sendInput({'e': 'nav', 'a': 'recents'}),
        ),
      ],
      if (!s.isSharer)
        StreamAction(
          _fullScreen
              ? Icons.fullscreen_exit_rounded
              : Icons.fullscreen_rounded,
          _fullScreen ? 'Exit full screen' : 'Full screen',
          _toggleFullScreen,
          pinned: true,
        ),
      if (s.receivingAudio)
        StreamAction(
          s.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          s.muted ? 'Unmute sound' : 'Mute sound',
          () => s.setMuted(!s.muted),
        ),
      if (s.micAttached)
        StreamAction(
          s.micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
          s.micOn ? 'Mute my microphone' : 'Unmute my microphone',
          () => s.setMicOn(!s.micOn),
          active: s.micOn,
        ),
      if (controlling)
        StreamAction(
          Icons.music_note_rounded,
          'Media remote',
          () => showMediaRemote(context, s.link),
        ),
      if (controlling && remote.platform != 'android')
        StreamAction(
          Icons.sports_esports_rounded,
          'Gamepad',
          () => setState(() => _gamepad = !_gamepad),
          active: _gamepad,
        ),
      StreamAction(
        Icons.attach_file_rounded,
        'Send files',
        ready ? s.link.pickAndSend : null,
      ),
      if (s.canCapture)
        StreamAction(
          Icons.photo_camera_rounded,
          'Screenshot',
          () => _run(
            context,
            () async => 'Screenshot saved: ${await s.screenshot()}',
          ),
        ),
      if (s.canCapture && BeamSession.recordingSupported)
        StreamAction(
          s.recording
              ? Icons.stop_circle_rounded
              : Icons.fiber_manual_record_rounded,
          s.recording ? 'Stop recording' : 'Record',
          () => _run(context, () async {
            if (!s.recording) {
              await s.startRecording();
              return 'Recording… tap ⏹ to stop';
            }
            final path = await s.stopRecording();
            return 'Recording saved: ${path ?? ''}';
          }),
          color: s.recording ? Colors.redAccent : null,
        ),
      if (!s.isSharer)
        StreamAction(
          Icons.high_quality_rounded,
          'Quality',
          () => _qualitySheet(context),
        ),
      StreamAction(
        Icons.query_stats_rounded,
        showStats ? 'Hide stats' : 'Show stats',
        () => store.update(
          (x) => x.copyWith(showStatsOverlay: !x.showStatsOverlay),
        ),
        active: showStats,
      ),
    ];
  }

  Widget _toolbar(BuildContext context, bool showStats) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        s.link.ready,
        s.link.remote,
        s.link.controlAllowed,
      ]),
      builder: (context, _) => LayoutBuilder(
        builder: (context, c) {
          final all = _actions(context, showStats);
          // Each button is 48 px; keep them full size and put the rest in
          // a labelled "More" menu instead of shrinking everything.
          final fit = ((c.maxWidth - 32) / 48).floor();
          List<StreamAction> shown;
          List<StreamAction> more;
          if (all.length <= fit) {
            shown = all;
            more = const [];
          } else {
            final room = (fit - 1).clamp(1, all.length);
            final pinned = all.where((a) => a.pinned).take(room).toList();
            final extra = all
                .where((a) => !a.pinned)
                .take(room - pinned.length);
            shown = [...pinned, ...extra];
            more = all.where((a) => !shown.contains(a)).toList();
          }
          return Material(
            color: Colors.black.withValues(alpha: 0.7),
            shape: const StadiumBorder(),
            elevation: 8,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final a in shown)
                    ToolbarButton(
                      icon: a.icon,
                      tooltip: a.label,
                      onTap: a.onTap,
                      color: a.color,
                      active: a.active,
                    ),
                  if (more.isNotEmpty)
                    ToolbarButton(
                      icon: Icons.more_horiz_rounded,
                      tooltip: 'More',
                      onTap: () => _moreSheet(context, more),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _moreSheet(BuildContext context, List<StreamAction> actions) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in actions)
                ListTile(
                  enabled: a.onTap != null,
                  leading: Icon(a.icon, color: a.color),
                  title: Text(a.label),
                  trailing: a.active ? const Icon(Icons.check_rounded) : null,
                  onTap: a.onTap == null
                      ? null
                      : () {
                          Navigator.pop(sheet);
                          a.onTap!();
                        },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Runs [action] and shows its message, or the error, as a snackbar.
  Future<void> _run(
    BuildContext context,
    Future<String> Function() action,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    String msg;
    try {
      msg = await action();
    } catch (e) {
      msg = 'Failed: $e';
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
      );
  }

  void _qualitySheet(BuildContext context) {
    final store = AppScope.of(context).settings;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (_) => ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final v = store.value;
          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Resolution'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final r in const [720, 1080, 1440, 2160])
                      ChoiceChip(
                        label: Text(r == 2160 ? '4K' : '${r}p'),
                        selected: v.resolution == r,
                        onSelected: (_) => store.update(
                          (x) => x.copyWith(
                            resolution: r,
                            activeProfile: 'Custom',
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('Frame rate'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final f in const [30, 60, 90, 120])
                      ChoiceChip(
                        label: Text('$f FPS'),
                        selected: v.fps == f,
                        onSelected: (_) => store.update(
                          (x) => x.copyWith(fps: f, activeProfile: 'Custom'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '${s.link.remote.value.platform == 'android' ? 'Android phones share at up to 30 FPS. ' : ''}'
                  'The other device lowers these automatically if its screen '
                  'or network can\'t keep up.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
