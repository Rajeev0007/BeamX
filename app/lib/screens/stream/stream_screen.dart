import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../core/diag_log.dart';
import '../../core/platform.dart';
import '../../l10n/strings.dart';
import '../../models/swipe_action.dart';
import '../../services/input/gamepad_mapper.dart';
import '../../services/input/input_injector.dart';
import '../../services/input/physical_gamepads.dart';
import '../../services/platform/prompts.dart';
import '../../services/platform/screen_capture.dart';
import '../../services/platform/window_control.dart';
import '../../services/session/beam_session.dart';
import '../../services/session/data_link.dart';
import '../../services/storage/settings_store.dart';
import '../../widgets/liquid.dart';
import 'remote_extras.dart';
import 'remote_surface.dart';
import 'stream_overlays.dart';
import 'stream_toolbar.dart';
import 'whiteboard_layer.dart';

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

  /// Whether dragging draws on the shared screen instead of controlling it.
  bool _drawing = false;

  /// This device's pen colour: red on the viewer, amber on the sharer.
  Color get _penColor => s.isSharer ? Colors.amberAccent : Colors.redAccent;

  void _toggleFullScreen() {
    setState(() => _fullScreen = !_fullScreen);
    WindowControl.setFullScreen(_fullScreen);
  }

  BeamSession get s => widget.session;

  // ---------- Physical game controllers ----------

  final _pads = PhysicalGamepads.instance;
  late final GamepadMapper _padMapper = GamepadMapper(
    layout: gamepadLayouts['arrows']!,
    send: (e) => s.link.sendInput(e),
  );
  List<String> _knownPads = const [];

  /// Controllers drive the other device while this device controls a
  /// computer there.
  bool get _padsControl {
    final remote = s.link.remote.value;
    return !s.isSharer &&
        s.phase == SessionPhase.live &&
        remote.allowed &&
        _controlOn &&
        !_drawing &&
        const {'windows', 'macos', 'linux'}.contains(remote.platform);
  }

  void _syncGamepads() {
    final layout = _settings?.value.gamepadPreset ?? 'arrows';
    _padMapper.layout = gamepadLayouts[layout] ?? gamepadLayouts['arrows']!;
    if (_padsControl && _pads.connected.value.isNotEmpty) {
      _pads.attach(_padMapper);
    } else {
      _pads.detach(_padMapper);
    }
  }

  /// A controller was plugged in or switched off: say what it does.
  void _onPadsChanged() {
    if (!mounted) return;
    final now = _pads.connected.value;
    final added = now.where((n) => !_knownPads.contains(n)).toList();
    _knownPads = now;
    _syncGamepads();
    setState(() {});
    if (added.isEmpty || s.isSharer) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            _padsControl
                ? tr(
                    'Game controller connected: {name}. It now controls {peer}.',
                    {'name': added.first, 'peer': s.peerName},
                  )
                : tr(
                    'Game controller connected: {name}. It works while you '
                    'control a computer.',
                    {'name': added.first},
                  ),
          ),
        ),
      );
  }

  @override
  void initState() {
    super.initState();
    s.addListener(_onSession);
    s.addListener(_syncGamepads);
    // Nothing shows through the stream, so the moving background rests.
    LiquidBackground.coveredBy.value++;
    s.link.remote.addListener(_syncGamepads);
    _knownPads = _pads.connected.value;
    _pads.connected.addListener(_onPadsChanged);
    unawaited(_pads.start());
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
    if (!s.isSharer && _settings!.value.alwaysOnTop) {
      WindowControl.setOnTop(true);
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    s.removeListener(_onSession);
    s.removeListener(_syncGamepads);
    s.link.remote.removeListener(_syncGamepads);
    _pads.connected.removeListener(_onPadsChanged);
    _pads.detach(_padMapper);
    LiquidBackground.coveredBy.value--;
    _settings?.removeListener(_onSettings);
    WindowControl.setOnTop(false);
    WakelockPlus.disable().catchError((Object _) {});
    if (_fullScreen) WindowControl.setFullScreen(false);
    // Leaving the screen ends the session.
    s.close(msg('You ended the session'));
    super.dispose();
  }

  void _onSettings() {
    final store = _settings;
    if (!mounted || s.isSharer || store == null) return;
    s.requestQuality(StreamQuality.fromSettings(store.value));
    WindowControl.setOnTop(store.value.alwaysOnTop);
    _syncGamepads(); // e.g. new gamepad layout
    setState(() {}); // e.g. new scroll speed
  }

  void _onSession() {
    if (!mounted) return;
    if (s.phase == SessionPhase.ended && !_popped) {
      _popped = true;
      final reason = s.endReason;
      final shown = s.endMessage ?? (reason == null ? null : tr(reason));
      final messenger = ScaffoldMessenger.of(context);
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        final nav = Navigator.of(context);
        // Close sheets and dialogs opened from the stream (quality, keyboard,
        // media remote, incoming file) along with it.
        if (!route.isCurrent) nav.popUntil((r) => r == route);
        nav.removeRoute(route);
      }
      if (s.endedWithError && shown != null) {
        // Real failures get an explanation and the log, not a toast.
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _showFailure(
            shown,
            // Over the internet without a relay: the usual cause.
            needsRelay:
                s.iceServers.isNotEmpty &&
                !s.iceServers.any((e) => '${e['urls']}'.contains('turn')),
          ),
        );
      } else if (shown != null && reason != 'You ended the session') {
        messenger.showSnackBar(
          SnackBar(content: Text(shown), behavior: SnackBarBehavior.floating),
        );
      }
      return;
    }
    setState(() {});
  }

  static void _showFailure(String reason, {bool needsRelay = false}) {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    showDialog<void>(
      context: ctx,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.wifi_off_rounded, size: 36),
        title: Text(tr('The connection didn\'t work')),
        content: SingleChildScrollView(
          child: Text(
            '$reason\n\n'
            '${needsRelay ? '${tr('Over the internet, the two devices couldn\'t reach each other directly, which is common on mobile data. Add a relay in Settings → Relay server (TURN), or use your own internet server (it includes a relay).')}\n\n' : ''}'
            '${tr('Things to check:\n'
            '• Both devices run the same BeamX version.\n'
            '• Windows: reinstall with the latest BeamX-windows-setup.exe, or '
            'allow BeamX in Windows Defender Firewall for Private and Public '
            'networks.\n'
            '• Turn off VPN apps on both devices.\n'
            '• Guest or office Wi-Fi often blocks devices from talking to '
            'each other: try a phone hotspot.\n\n'
            'If it still fails, tap Copy log and send it to the developer.')}',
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
                SnackBar(content: Text(tr('Diagnostics log copied'))),
              );
            },
            child: Text(tr('Copy log')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d),
            child: Text(tr('OK')),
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
                    Positioned.fill(
                      child: ConnectingOverlay(text: _connectingText()),
                    ),
                  if (s.reconnecting)
                    Positioned.fill(
                      child: ConnectingOverlay(
                        text: tr('Connection interrupted. Reconnecting…'),
                      ),
                    ),
                  if (s.isSharer)
                    const Positioned(
                      top: 16,
                      left: 0,
                      right: 0,
                      child: SharingPill(),
                    ),
                  // Sharer: under the centred pill, one below the other, so
                  // they can't cover each other on a narrow phone.
                  if (s.isSharer)
                    Positioned(
                      top: 64,
                      left: 16,
                      right: 16,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          ControlProblemBanner(session: s),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.end,
                            children: [
                              BatteryChip(battery: s.link.peerBattery),
                              if (showStats) StatsOverlay(session: s),
                            ],
                          ),
                        ],
                      ),
                    ),
                  if (showStats && !s.isSharer)
                    Positioned(
                      top: 16,
                      right: 16,
                      child: StatsOverlay(session: s),
                    ),
                  if (!s.isSharer)
                    Positioned(
                      top: 16,
                      left: 16,
                      child: BatteryChip(battery: s.link.peerBattery),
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
                              tr('Drop to send to {name}', {
                                'name': s.peerName,
                              }),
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

  /// The video with the drawings on top, so they zoom along with it.
  Widget _videoWithDrawings({bool preview = false}) => Stack(
    fit: StackFit.expand,
    children: [
      RTCVideoView(
        s.renderer,
        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
        filterQuality: preview ? FilterQuality.low : FilterQuality.medium,
      ),
      WhiteboardLayer(
        board: s.link.whiteboard,
        renderer: s.renderer,
        drawing: _drawing,
        color: _penColor,
      ),
    ],
  );

  /// What the session is waiting for, so a slow step is easy to spot.
  String _connectingText() {
    if (s.isSharer) {
      return s.captureStarted
          ? tr('Connecting to {name}…', {'name': s.peerName})
          : tr('Starting screen sharing…');
    }
    return s.offerReceived
        ? tr('Connecting to {name}…', {'name': s.peerName})
        : tr('Waiting for {name} to start sharing…', {'name': s.peerName});
  }

  Widget _viewerView() {
    final video = _videoWithDrawings();
    return ValueListenableBuilder<RemoteControlStatus>(
      valueListenable: s.link.remote,
      // While drawing, input stays on this device.
      builder: (context, remote, _) => remote.allowed && _controlOn && !_drawing
          ? RemoteSurface(
              renderer: s.renderer,
              link: s.link,
              scrollSpeed: _settings?.value.pointerSpeed ?? 1.0,
              platform: remote.platform,
              swipes: _settings?.value.swipes ?? const SwipeShortcuts(),
              child: video,
            )
          : InteractiveViewer(
              maxScale: 5,
              panEnabled: !_drawing,
              scaleEnabled: !_drawing,
              child: video,
            ),
    );
  }

  Widget _sharerView(BuildContext context) {
    final t = Theme.of(context).textTheme;
    // A phone in landscape: less padding, so the text fits.
    final short = MediaQuery.sizeOf(context).height < 520;
    return Center(
      child: Padding(
        padding: short
            ? const EdgeInsets.fromLTRB(24, 56, 24, 88)
            : const EdgeInsets.fromLTRB(32, 80, 32, 120),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Shrinks first when space is short.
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
                      child: _videoWithDrawings(preview: true),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              tr('Sharing your screen with {name}', {'name': s.peerName}),
              textAlign: TextAlign.center,
              style: t.headlineSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr(
                'You can switch to other apps. Come back here or use the '
                'notification to stop.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 8),
            Text(
              s.sendingAudio
                  ? tr('🔊 Your device\'s sound is shared too')
                  : ScreenCapture.audioSupported
                  ? tr(
                      '🔇 Sound is not shared (turned off on the viewing device)',
                    )
                  : tr(
                      '🔇 Sharing sound from this device isn\'t supported yet',
                    ),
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
        s.isSharer ? tr('Stop sharing') : tr('Disconnect'),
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
              ? tr('Remote control on (tap to turn off)')
              : tr('Let {name} control this device', {'name': s.peerName}),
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
              ? tr('Controlling (tap to only watch)')
              : tr('Watching (tap to control)'),
          () {
            setState(() => _controlOn = !_controlOn);
            _syncGamepads();
          },
          active: _controlOn,
          pinned: true,
        ),
      if (controlling)
        StreamAction(
          Icons.keyboard_rounded,
          tr('Keyboard'),
          () => showRemoteKeyboard(context, s.link),
          pinned: true,
        ),
      if (controlling && remote.platform == 'android') ...[
        StreamAction(
          Icons.arrow_back_rounded,
          tr('Back'),
          () => s.link.sendInput({'e': 'nav', 'a': 'back'}),
          pinned: true,
        ),
        StreamAction(
          Icons.circle_outlined,
          tr('Home'),
          () => s.link.sendInput({'e': 'nav', 'a': 'home'}),
        ),
        StreamAction(
          Icons.crop_square_rounded,
          tr('Recent apps'),
          () => s.link.sendInput({'e': 'nav', 'a': 'recents'}),
        ),
      ],
      if (!s.isSharer)
        StreamAction(
          _fullScreen
              ? Icons.fullscreen_exit_rounded
              : Icons.fullscreen_rounded,
          _fullScreen ? tr('Exit full screen') : tr('Full screen'),
          _toggleFullScreen,
          pinned: true,
        ),
      StreamAction(
        Icons.draw_rounded,
        _drawing ? tr('Stop drawing') : tr('Draw on the screen'),
        () {
          setState(() => _drawing = !_drawing);
          _syncGamepads();
        },
        active: _drawing,
        color: _drawing ? _penColor : null,
      ),
      if (!s.link.whiteboard.isEmpty)
        StreamAction(
          Icons.layers_clear_rounded,
          tr('Clear drawings'),
          s.link.whiteboard.clear,
        ),
      if (s.receivingAudio)
        StreamAction(
          s.muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          s.muted ? tr('Unmute sound') : tr('Mute sound'),
          () => s.setMuted(!s.muted),
        ),
      if (s.micAttached)
        StreamAction(
          s.micOn ? Icons.mic_rounded : Icons.mic_off_rounded,
          s.micOn ? tr('Mute my microphone') : tr('Unmute my microphone'),
          () => s.setMicOn(!s.micOn),
          active: s.micOn,
        ),
      if (controlling)
        StreamAction(
          Icons.music_note_rounded,
          tr('Media remote'),
          () => showMediaRemote(context, s.link),
        ),
      if (!s.isSharer && _pads.connected.value.isNotEmpty)
        StreamAction(
          Icons.videogame_asset_rounded,
          _padsControl
              ? tr('Controller: {name}', {'name': _pads.connected.value.first})
              : tr('Controller connected (works while you control a computer)'),
          () => _showPadHelp(context),
          active: _padsControl,
        ),
      if (controlling && remote.platform != 'android')
        StreamAction(
          Icons.sports_esports_rounded,
          tr('Gamepad'),
          () => setState(() => _gamepad = !_gamepad),
          active: _gamepad,
        ),
      StreamAction(
        Icons.attach_file_rounded,
        tr('Send files'),
        ready ? s.link.pickAndSend : null,
      ),
      if (s.canCapture)
        StreamAction(
          Icons.photo_camera_rounded,
          tr('Screenshot'),
          () => _run(
            context,
            () async =>
                tr('Screenshot saved: {path}', {'path': await s.screenshot()}),
          ),
        ),
      if (s.canCapture && BeamSession.recordingSupported)
        StreamAction(
          s.recording
              ? Icons.stop_circle_rounded
              : Icons.fiber_manual_record_rounded,
          s.recording ? tr('Stop recording') : tr('Record'),
          () => _run(context, () async {
            if (!s.recording) {
              await s.startRecording();
              return tr('Recording… tap ⏹ to stop');
            }
            final path = await s.stopRecording();
            return tr('Recording saved: {path}', {'path': path ?? ''});
          }),
          color: s.recording ? Colors.redAccent : null,
        ),
      if (!s.isSharer)
        StreamAction(
          Icons.high_quality_rounded,
          tr('Quality'),
          () => _qualitySheet(context),
        ),
      StreamAction(
        Icons.query_stats_rounded,
        showStats ? tr('Hide stats') : tr('Show stats'),
        () => store.update(
          (x) => x.copyWith(showStatsOverlay: !x.showStatsOverlay),
        ),
        active: showStats,
      ),
    ];
  }

  void _showPadHelp(BuildContext context) {
    final m = _padMapper.layout;
    String k(String c) => m[c] ?? '—';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          content: Text(
            tr(
              'D-pad and left stick: {up}/{left}/{down}/{right}. '
              'A {a} · B {b} · X {x} · Y {y} · LB {lb} · RB {rb}. Right '
              'stick moves the mouse, triggers click. Change the keys in '
              'Settings → Gamepad keys.',
              {
                'up': k('up'),
                'left': k('left'),
                'down': k('down'),
                'right': k('right'),
                'a': k('A'),
                'b': k('B'),
                'x': k('X'),
                'y': k('Y'),
                'lb': k('LB'),
                'rb': k('RB'),
              },
            ),
          ),
        ),
      );
  }

  Widget _toolbar(BuildContext context, bool showStats) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        s.link.ready,
        s.link.remote,
        s.link.controlAllowed,
        s.link.whiteboard,
        _pads.connected,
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
          // Frosted glass over the video.
          return ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Material(
                color: Colors.black.withValues(alpha: 0.45),
                shape: const StadiumBorder(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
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
                          tooltip: tr('More'),
                          onTap: () => _moreSheet(context, more),
                        ),
                    ],
                  ),
                ),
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
    String message;
    try {
      message = await action();
    } catch (e) {
      // StateError's text starts with "Bad state:", which reads badly.
      final why = e is StateError ? e.message : '$e';
      message = tr('Failed: {error}', {'error': tr(why)});
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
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
                Text(tr('Resolution')),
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
                Text(tr('Frame rate')),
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
                  [
                    if (s.link.remote.value.platform == 'android')
                      tr('Android phones share at up to 30 FPS.'),
                    tr(
                      'The other device lowers these automatically if its '
                      'screen or network can\'t keep up.',
                    ),
                  ].join(' '),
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
