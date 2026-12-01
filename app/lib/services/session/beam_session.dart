import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../../core/diag_log.dart';
import '../../core/format.dart';
import '../../l10n/strings.dart';
import '../../models/settings.dart';
import '../../models/stream_quality.dart';
import '../connection/signaling.dart';
import '../platform/save_location.dart';
import '../platform/screen_capture.dart';
import '../security/pairing_service.dart';
import 'data_link.dart';
import 'encoding.dart';
import 'frame_recorder.dart';
import 'stats_reader.dart';

export '../../models/stream_quality.dart';

enum SessionRole { sharer, viewer }

enum SessionPhase { connecting, live, ended }

/// One live screen-sharing connection with another device.
///
/// The sharing device captures its screen and sends the WebRTC offer; the
/// viewing device answers and shows the video. Media is end-to-end
/// encrypted by WebRTC (DTLS-SRTP). Offers and answers are authenticated
/// with the pairing code so they can't be swapped by another device.
class BeamSession extends ChangeNotifier {
  BeamSession({
    required this.role,
    required this.peerName,
    required this._channel,
    required this._code,
    required this._quality,
    required this.link,
    this.iceServers = const [],
    this.overInternet = false,
    this.wantMic = false,
  });

  /// Connected through the internet server rather than on the local
  /// network.
  final bool overInternet;

  /// Viewer: send this device's microphone to the sharing device.
  final bool wantMic;

  /// STUN/TURN servers. On the local network only a fallback (see
  /// ConnectionService._localIceServers); direct paths are tried first.
  final List<Map<String, dynamic>> iceServers;

  /// Files, clipboard and trust keys for this session.
  final DataLink link;

  final SessionRole role;
  final String peerName;
  final SignalingChannel _channel;
  final String _code;
  StreamQuality _quality;

  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  RTCRtpSender? _sender;
  final RTCVideoRenderer renderer = RTCVideoRenderer();
  final List<RTCIceCandidate> _pendingIce = [];
  bool _remoteSet = false;

  /// While a local description is being made, its candidates wait here
  /// and are sent right after it.
  bool _holdCandidates = false;
  final List<Map<String, Object?>> _heldCandidates = [];

  /// Sets [desc] as the local description and sends it, then the
  /// candidates that were found meanwhile, in that order.
  Future<void> _sendDescription(RTCSessionDescription desc) async {
    _holdCandidates = true;
    try {
      await _pc!.setLocalDescription(desc);
      DiagLog.add('${desc.type} is ${desc.sdp?.length ?? 0} chars');
      _channel.send({
        't': desc.type,
        'sdp': desc.sdp,
        'mac': PairingService.mac(_code, desc.sdp ?? ''),
      });
    } finally {
      _holdCandidates = false;
      for (final c in _heldCandidates) {
        _channel.send(c);
      }
      _heldCandidates.clear();
    }
  }

  Timer? _statsTimer;
  StreamSubscription<Map<String, dynamic>>? _messages;

  /// The captured screen's short side in pixels (e.g. 1080 for a
  /// 2400×1080 phone or a 1920×1080 PC), learned from the local preview.
  int? _sourceWidth, _sourceHeight;
  double _scale = 1;
  late final _statsReader = StatsReader(outbound: isSharer);

  SessionPhase phase = SessionPhase.connecting;

  /// True while the connection is interrupted and BeamX is trying to
  /// restore it.
  bool reconnecting = false;
  final Map<String, int> _localCandidates = {};
  final Map<String, int> _remoteCandidates = {};

  /// The addresses each side offered (e.g. "host udp 192.168.1.5"), for
  /// the log when the video can't connect.
  final Set<String> _localAddresses = {}, _remoteAddresses = {};

  static void _noteAddress(Set<String> into, String candidate) {
    if (into.length >= 12) return;
    // candidate:<foundation> <component> <protocol> <priority> <ip> <port> typ <type>
    final f = candidate.split(' ');
    final type = RegExp(r' typ (\w+)').firstMatch(candidate)?.group(1);
    if (f.length > 5 && type != null) {
      into.add('$type ${f[2].toLowerCase()} ${f[4]}');
    }
  }

  /// Logs which network path WebRTC chose (direct, relay, …).
  Future<void> _logRoute() async {
    try {
      final reports = await _pc!.getStats();
      final byId = {for (final r in reports) r.id: r};
      for (final r in reports) {
        final v = r.values;
        if (r.type == 'candidate-pair' &&
            v['state'] == 'succeeded' &&
            (v['nominated'] == true || v['nominated'] == 'true')) {
          final l = byId[v['localCandidateId']]?.values;
          final rm = byId[v['remoteCandidateId']]?.values;
          DiagLog.add(
            'route: local ${l?['candidateType']}/${l?['protocol']} '
            '${l?['networkType'] ?? ''} → remote ${rm?['candidateType']}/${rm?['protocol']}',
          );
          return;
        }
      }
    } catch (_) {}
  }

  Timer? _graceTimer;
  Timer? _connectTimer;
  Timer? _restartTimer;
  bool _everConnected = false;

  /// The native WebRTC library initialises itself on the first connection;
  /// two at the same moment can crash it, so they're created one by one.
  static Future<void> _pcLock = Future.value();

  static Future<RTCPeerConnection> _createPeerConnectionSerialized(
    Map<String, dynamic> config,
  ) {
    final c = Completer<RTCPeerConnection>();
    _pcLock = _pcLock.then((_) async {
      final creating = createPeerConnection(config);
      try {
        // A creation that never returns must not block every later session.
        c.complete(await creating.timeout(const Duration(seconds: 15)));
      } catch (e, st) {
        // If it does arrive late, nobody uses it: close it.
        if (e is TimeoutException) {
          unawaited(
            creating.then((pc) => pc.close()).catchError((Object _) {}),
          );
        }
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  /// Signaling messages are handled one at a time, in order.
  Future<void> _messageChain = Future.value();

  static const couldNotConnect =
      'Could not connect the video. A firewall, VPN or guest Wi-Fi may be '
      'blocking the devices from reaching each other.';

  /// How long to keep trying after the connection drops.
  static const _grace = Duration(seconds: 30);

  // Sound
  final List<MediaStreamTrack> _remoteAudio = [];
  bool _muted = false;

  // Microphone (viewer → sharer)
  MediaStream? _mic;
  bool _micOn = true;

  /// Viewer: whether the microphone is being sent.
  bool get micAttached => _mic != null;
  bool get micOn => _micOn;

  void setMicOn(bool on) {
    _micOn = on;
    for (final t in _mic?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = on;
    }
    notifyListeners();
  }

  /// Puts the microphone on the offer's receive-only audio slot.
  Future<void> _attachMic(RTCPeerConnection pc, String offerSdp) async {
    try {
      // Find the mid of the audio section the sharer offered as recvonly.
      String? mid;
      for (final section in offerSdp.split(RegExp(r'\r?\nm=')).skip(1)) {
        if (!section.startsWith('audio') || !section.contains('a=recvonly')) {
          continue;
        }
        mid = RegExp(r'a=mid:(\S+)').firstMatch(section)?.group(1);
      }
      if (mid == null) return; // older BeamX on the other side
      // A permission prompt nobody answers must not hold up the answer.
      final mic = await navigator.mediaDevices
          .getUserMedia(<String, dynamic>{
            'audio': {'echoCancellation': true, 'noiseSuppression': true},
            'video': false,
          })
          .timeout(const Duration(seconds: 15));
      for (final t in await pc.getTransceivers()) {
        if (t.mid == mid) {
          await t.sender.replaceTrack(mic.getAudioTracks().first);
          await t.setDirection(TransceiverDirection.SendOnly);
          _mic = mic;
          DiagLog.add('microphone shared');
          notifyListeners();
          return;
        }
      }
      await mic.dispose();
    } catch (e) {
      DiagLog.add('microphone not shared: $e');
    }
  }

  // Screenshots and recording (viewer)
  MediaStreamTrack? _remoteVideo;
  MediaRecorder? _recorder;
  FrameRecorder? _frameRecorder;
  String? _recordingPath;

  /// Every platform can record: Android, iPhone/iPad and Mac with the
  /// WebRTC recorder, Windows and Linux through FFmpeg (if installed).
  static bool get recordingSupported => true;

  static bool get _recordsWithFfmpeg => Platform.isWindows || Platform.isLinux;

  bool get canCapture => !isSharer && _remoteVideo != null;
  bool get recording =>
      _recorder != null || _frameRecorder != null || _recordingStarting;

  /// Set while a recording is starting, so a second tap can't start
  /// another one.
  bool _recordingStarting = false;

  /// Viewer: saves the current picture as a PNG. Returns the file path.
  Future<String> screenshot() async {
    final track = _remoteVideo;
    if (track == null) throw StateError(tr('No video yet'));
    final bytes = (await track.captureFrame()).asUint8List();
    // Some platforms give a JPEG: name the file after what it really is.
    final jpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
    final file = await SaveLocation.uniqueFile(
      await SaveLocation.dir(custom: link.saveFolder),
      SaveLocation.timestamped(peerName, jpeg ? 'jpg' : 'png'),
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// Viewer: starts recording the stream to MP4 (with sound on Android).
  Future<void> startRecording() async {
    final track = _remoteVideo;
    if (track == null || recording || phase == SessionPhase.ended) return;
    _recordingStarting = true;
    notifyListeners();
    try {
      final file = await SaveLocation.uniqueFile(
        await SaveLocation.dir(custom: link.saveFolder),
        SaveLocation.timestamped(peerName, 'mp4'),
      );
      _recordingPath = file.path;
      if (_recordsWithFfmpeg) {
        _frameRecorder = await FrameRecorder.start(track, file.path);
      } else {
        final r = MediaRecorder();
        await r.start(
          file.path,
          videoTrack: track,
          audioChannel: Platform.isAndroid && receivingAudio
              ? RecorderAudioChannel.OUTPUT
              : null,
        );
        _recorder = r;
      }
    } finally {
      _recordingStarting = false;
      notifyListeners();
    }
    // The session ended while the recorder was starting: save and stop.
    if (phase == SessionPhase.ended) await stopRecording();
  }

  /// Viewer: stops recording. Returns the saved file path.
  Future<String?> stopRecording() async {
    final r = _recorder, f = _frameRecorder;
    if (r == null && f == null) return null;
    _recorder = null;
    _frameRecorder = null;
    notifyListeners();
    if (f != null) {
      await f.stop(); // reports a failed save
    } else {
      try {
        await r!.stop();
      } catch (_) {}
    }
    return _recordingPath;
  }

  /// Sharer: whether this device's sound is being sent.
  bool sendingAudio = false;

  /// Viewer: whether sound is arriving from the other device.
  bool get receivingAudio => _remoteAudio.isNotEmpty;
  bool get muted => _muted;

  /// Viewer: mutes or unmutes the other device's sound on this device.
  void setMuted(bool muted) {
    _muted = muted;
    for (final t in _remoteAudio) {
      t.enabled = !muted;
    }
    notifyListeners();
  }

  /// Why the session ended, in English (logged and sent to the other
  /// device).
  String? endReason;

  /// [endReason] in the app's language, for showing to the user.
  String? endMessage;

  /// True if the session ended because of a problem, not a choice.
  bool endedWithError = false;

  /// Send the end reason to the other device even though it's not an
  /// error (e.g. screen sharing was refused here).
  bool _tellPeer = false;
  final ValueNotifier<StreamStats> stats = ValueNotifier(const StreamStats());
  final _ended = Completer<String>();

  /// Completes with a reason when the session ends.
  Future<String> get ended => _ended.future;
  bool get isSharer => role == SessionRole.sharer;
  StreamQuality get quality => _quality;

  /// How long the viewer waits for the sharing device to start (it may be
  /// asking someone to allow screen capture or pick a monitor).
  static const _startBudget = Duration(seconds: 90);

  /// How long the video may take to connect once both sides are ready.
  static const _connectBudget = Duration(seconds: 40);

  /// Viewer: true once the sharing device has sent its offer.
  bool get offerReceived => _offerReceived;
  bool _offerReceived = false;

  /// Sharer: true once screen capture is running.
  bool get captureStarted => _captureStarted;
  bool _captureStarted = false;

  /// (Re)starts the watchdog that ends a session stuck before connecting.
  void _watch(Duration budget, String reason) {
    _connectTimer?.cancel();
    _connectTimer = Timer(budget, () {
      if (!_everConnected) fail(reason);
    });
  }

  static const _sharerNotStarted =
      'The other device didn\'t start sharing. Someone may need to allow '
      'screen sharing on it, or BeamX is in the background there.';

  Future<void> start() async {
    // Armed before anything that can hang, so a session can never stay on
    // "Connecting…" for ever.
    _watch(
      // A little longer than the capture time limit, so a slow permission
      // is reported as that, not as a network problem.
      _startBudget + (isSharer ? const Duration(seconds: 10) : _connectBudget),
      isSharer ? couldNotConnect : _sharerNotStarted,
    );
    try {
      DiagLog.add('step: ${isSharer ? 'sharer' : 'viewer'} session starting');
      await renderer.initialize().timeout(const Duration(seconds: 10));
      if (_over) return;
      DiagLog.add('step: renderer ready');
      final pc = await _createPeerConnectionSerialized(<String, dynamic>{
        // Internet: the relay's STUN and TURN servers. Local network: the
        // same as a fallback if "Connect from anywhere" is on, else none,
        // so no outside server is contacted.
        'iceServers': iceServers,
        'sdpSemantics': 'unified-plan',
        // Video, sound and data share one network path, so only one has to
        // be found and checked: connects sooner, fewer ports.
        'bundlePolicy': 'max-bundle',
        'rtcpMuxPolicy': 'require',
      });
      // Ended while it was being created (e.g. the other side gave up).
      if (_over) {
        await _quietly(pc.close);
        return;
      }
      _pc = pc;
      DiagLog.add('step: peer connection created');

      pc.onIceCandidate = (c) {
        if (c.candidate == null) return;
        final type =
            RegExp(r' typ (\w+)').firstMatch(c.candidate!)?.group(1) ?? '?';
        final proto = c.candidate!.toLowerCase().contains(' tcp ')
            ? 'tcp'
            : 'udp';
        _localCandidates['$type/$proto'] =
            (_localCandidates['$type/$proto'] ?? 0) + 1;
        _noteAddress(_localAddresses, c.candidate!);
        final ice = <String, Object?>{
          't': 'ice',
          'candidate': c.candidate,
          'sdpMid': c.sdpMid,
          'sdpMLineIndex': c.sdpMLineIndex,
        };
        // Candidates for a description that hasn't been sent yet would
        // reach the other device first and be refused (after an ICE
        // restart their new credentials don't match the old description).
        if (_holdCandidates) {
          _heldCandidates.add(ice);
        } else {
          _channel.send(ice);
        }
      };
      pc.onConnectionState = (s) {
        DiagLog.add('webrtc state: ${s.name}');
        switch (s) {
          case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
            _recovered();
          case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
            _interrupted(restart: false);
          case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
            _interrupted(restart: true);
          case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
            if (_everConnected) close(msg('Connection closed'));
          default:
            break;
        }
      };
      pc.onIceConnectionState = (s) {
        DiagLog.add(
          'ice state: ${s.name} (local candidates: $_localCandidates, '
          'remote: $_remoteCandidates)',
        );
        switch (s) {
          // Some platforms report the ICE state but not the overall
          // connection state, which left sessions on "Connecting…".
          case RTCIceConnectionState.RTCIceConnectionStateConnected ||
              RTCIceConnectionState.RTCIceConnectionStateCompleted:
            unawaited(_logRoute());
            _recovered();
          case RTCIceConnectionState.RTCIceConnectionStateFailed:
            _interrupted(restart: true);
          case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
            _interrupted(restart: false);
          default:
            break;
        }
      };
      pc.onIceGatheringState = (s) => DiagLog.add('ice gathering: ${s.name}');
      pc.onDataChannel = (dc) {
        if (dc.label == 'beamx') link.attach(dc);
        if (dc.label == 'beamx-input') link.attachInput(dc);
      };
      pc.onTrack = (e) {
        if (e.track.kind == 'audio') {
          _remoteAudio.add(e.track);
          e.track.enabled = !_muted;
          notifyListeners();
        }
        if (e.track.kind == 'video') _remoteVideo = e.track;
        if (e.track.kind == 'video' && e.streams.isNotEmpty) {
          renderer.srcObject = e.streams.first;
          notifyListeners();
        }
      };

      // Messages from the other device can also arrive over the data
      // channel, which keeps working if the setup connection drops.
      DiagLog.add('step: handlers set');
      link.onSessionMessage = _enqueueMessage;
      _messages = _channel.rest().listen(
        _enqueueMessage,
        onDone: _signalingLost,
      );
      unawaited(_channel.closed.then((_) => _signalingLost()));

      if (isSharer) {
        await _startSharing(pc);
        if (_over) return;
        // If the video never connects (blocked network, crashed peer),
        // don't leave both devices waiting for ever.
        _watch(_connectBudget, couldNotConnect);
      }
      if (_over) return;
      _statsTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _pollStats(),
      );
    } catch (e) {
      if (e is CaptureDenied) {
        _tellPeer = true;
        close(msg('Screen sharing permission was not given'));
      } else if (e is TimeoutException) {
        fail(
          isSharer && !_captureStarted
              ? msg('Screen sharing wasn\'t allowed in time.')
              : msg('Could not start: {error}'),
          {'error': msg('a setup step did not finish')},
        );
      } else {
        fail(msg('Could not start: {error}'), {'error': e});
      }
    }
  }

  Future<void> _startSharing(RTCPeerConnection pc) async {
    DiagLog.add('step: starting screen capture');
    // Waits for the user to allow capture or pick a monitor, but not for
    // ever.
    final capture = await ScreenCapture.start(
      fps: _quality.fps,
      audio: _quality.audio,
    ).timeout(_startBudget);
    // Ended while someone was still answering the capture prompt: stop the
    // capture that has just started, or the screen keeps being recorded.
    if (_over) {
      for (final t in capture.stream.getTracks()) {
        await _quietly(t.stop);
      }
      await _quietly(capture.stream.dispose);
      await _quietly(ScreenCapture.stopService);
      return;
    }
    _captureStarted = true;
    notifyListeners();
    // Phones capture their whole display: use its size for the very first
    // frames, before the preview reports it.
    if (Platform.isAndroid) {
      final d = ui.PlatformDispatcher.instance.displays.firstOrNull;
      if (d != null && d.size.width > 0) {
        _sourceWidth = d.size.width.round();
        _sourceHeight = d.size.height.round();
      }
    }
    final stream = capture.stream;
    // Remote control aims at the monitor being shown.
    link.controlledScreen = capture.screenId;
    DiagLog.add(
      'step: capture started (${stream.getVideoTracks().length} video, '
      '${stream.getAudioTracks().length} audio)',
    );
    _localStream = stream;
    renderer.srcObject = stream; // local preview
    final track = stream.getVideoTracks().first;
    track.onEnded = () => close(msg('Screen sharing was stopped'));
    _sender = await pc.addTrack(track, stream);
    DiagLog.add('step: video track added');
    for (final a in stream.getAudioTracks()) {
      await pc.addTrack(a, stream);
    }
    sendingAudio = stream.getAudioTracks().isNotEmpty;
    await _preferCodec(pc, _quality.codec);
    DiagLog.add('step: codec set');
    link.attach(
      await pc.createDataChannel('beamx', RTCDataChannelInit()..ordered = true),
    );
    link.attachInput(
      await pc.createDataChannel(
        'beamx-input',
        RTCDataChannelInit()..ordered = true,
      ),
    );
    DiagLog.add('step: data channels created');
    // A receive-only audio slot, so the viewer can send its microphone.
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    DiagLog.add('step: mic slot added');

    await _sendDescription(await pc.createOffer());
    DiagLog.add('step: offer sent');
    await _applyEncoding();
  }

  /// The setup connection closed. Before the video connects that ends the
  /// session; afterwards it's not needed, so streaming carries on.
  void _signalingLost() {
    // Handle messages that arrived just before the close first: a "bye"
    // with the real reason should win over "disconnected".
    _messageChain = _messageChain.then((_) => _onSignalingLost());
  }

  Future<void> _onSignalingLost() async {
    if (phase == SessionPhase.ended) return;
    final why = _channel.isClosed ? await _channel.closed : 'stream ended';
    DiagLog.add(
      'setup connection closed: $why '
      '(${_everConnected ? 'stream continues' : 'before connecting'})',
    );
    if (!_everConnected) close(msg('The other device disconnected'));
  }

  Future<void> _enqueueMessage(Map<String, dynamic> m) {
    _messageChain = _messageChain
        .then((_) => _onMessage(m))
        .catchError((Object _) {});
    return _messageChain;
  }

  void _recovered() {
    _everConnected = true;
    _connectTimer?.cancel();
    _graceTimer?.cancel();
    _graceTimer = null;
    _restartTimer?.cancel();
    _restartTimer = null;
    if (reconnecting) DiagLog.add('reconnected');
    reconnecting = false;
    if (phase == SessionPhase.live) {
      notifyListeners();
    } else {
      _setPhase(SessionPhase.live);
    }
  }

  /// The network dropped. Keep the session for [_grace] while WebRTC
  /// reconnects; on failure the sharing side also restarts ICE so a new
  /// network path can be found. That needs the setup connection, so it
  /// helps with short drops and changed routes, not with a device moving
  /// to a different network (its setup connection drops too).
  void _interrupted({required bool restart}) {
    if (phase == SessionPhase.ended) return;
    if (!_everConnected) {
      if (restart) fail(couldNotConnect);
      return;
    }
    if (!reconnecting) {
      reconnecting = true;
      notifyListeners();
    }
    _graceTimer ??= Timer(_grace, () => fail(msg('Connection lost')));
    // Don't leave a finger or button pressed for the whole reconnect time.
    if (isSharer) unawaited(link.releaseInput());
    if (restart && isSharer && _restartTimer == null) {
      _queueRestart();
      // The first restart can be lost with the network; keep trying.
      _restartTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _queueRestart(),
      );
    }
  }

  /// Queued with the incoming messages, so a restart offer never overlaps
  /// another offer or the handling of an answer.
  void _queueRestart() {
    _messageChain = _messageChain
        .then((_) => _restartIce())
        .catchError((Object _) {});
  }

  Future<void> _restartIce() async {
    final pc = _pc;
    if (_over) return;
    if (pc == null || _channel.isClosed) {
      DiagLog.add('ice restart skipped: setup connection closed');
      return;
    }
    try {
      DiagLog.add('ice restart');
      await _sendDescription(await pc.createOffer({'iceRestart': true}));
    } catch (e) {
      DiagLog.add('ice restart failed: $e');
    }
  }

  Future<void> _onMessage(Map<String, dynamic> m) async {
    final pc = _pc;
    if (pc == null || phase == SessionPhase.ended) return;
    try {
      switch (m['t']) {
        case 'offer' when !isSharer:
          final sdp = _verifiedSdp(m);
          DiagLog.add('step: offer received');
          if (!_offerReceived) {
            _offerReceived = true;
            // The sharer is ready: now only the network can hold things up.
            _watch(_connectBudget, couldNotConnect);
            notifyListeners();
          }
          await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
          DiagLog.add('step: offer applied');
          await _flushIce(pc);
          if (wantMic && _mic == null) await _attachMic(pc, sdp);
          await _sendDescription(await pc.createAnswer());
        case 'answer' when isSharer:
          final original = _verifiedSdp(m);
          try {
            await pc.setRemoteDescription(
              RTCSessionDescription(_boostStartBitrate(original), 'answer'),
            );
          } catch (e) {
            DiagLog.add('start-bitrate hint rejected, using plain answer ($e)');
            await pc.setRemoteDescription(
              RTCSessionDescription(original, 'answer'),
            );
          }
          await _flushIce(pc);
        case 'ice':
          final c = m['candidate'];
          final mid = m['sdpMid'];
          final idx = m['sdpMLineIndex'];
          if (c is! String || c.length > 1024) return;
          final type = RegExp(r' typ (\w+)').firstMatch(c)?.group(1) ?? '?';
          _remoteCandidates[type] = (_remoteCandidates[type] ?? 0) + 1;
          _noteAddress(_remoteAddresses, c);
          final cand = RTCIceCandidate(
            c,
            mid is String ? mid : null,
            idx is int ? idx : null,
          );
          if (_remoteSet) {
            try {
              await pc.addCandidate(cand);
            } catch (e) {
              DiagLog.add('candidate not used: $e');
            }
          } else if (_pendingIce.length < 100) {
            _pendingIce.add(cand);
          }
        case 'quality' when isSharer && m['quality'] is Map:
          _quality = StreamQuality.fromJson(m['quality'], _quality);
          await _applyEncoding();
          notifyListeners();
        case 'bye':
          final why = m['reason'];
          if (why is String && why.trim().isNotEmpty) {
            // The real cause over there, e.g. screen capture was refused.
            final text = cleanText(why, 300, fallback: msg('Connection lost'));
            m['error'] == true ? fail(text) : close(text);
          } else {
            close(msg('The other device ended the session'));
          }
      }
    } on SignalingException catch (e) {
      close(e.message);
    } catch (e) {
      DiagLog.add('session message error (${m['t']}): $e');
      // Without a working offer/answer the stream can never start.
      if (!_everConnected && (m['t'] == 'offer' || m['t'] == 'answer')) {
        fail(msg('Could not set up the stream: {error}'), {'error': e});
      }
    }
  }

  String _verifiedSdp(Map<String, dynamic> m) {
    final sdp = m['sdp'];
    final mac = m['mac'];
    if (sdp is! String ||
        mac is! String ||
        !PairingService.constantTimeEquals(
          PairingService.mac(_code, sdp),
          mac,
        )) {
      throw SignalingException(
        msg('Security check failed: connection rejected'),
      );
    }
    return sdp;
  }

  Future<void> _flushIce(RTCPeerConnection pc) async {
    _remoteSet = true;
    for (final c in _pendingIce) {
      try {
        await pc.addCandidate(c);
      } catch (e) {
        DiagLog.add('candidate not used: $e');
      }
    }
    _pendingIce.clear();
  }

  /// Puts the chosen codec first; the others stay as fallbacks in case the
  /// viewing device can't decode it.
  Future<void> _preferCodec(RTCPeerConnection pc, VideoCodec codec) async {
    final mime = codecMimeType(codec);
    try {
      final caps = await getRtpSenderCapabilities('video');
      final all = caps.codecs ?? [];
      final preferred = all
          .where((c) => c.mimeType.toLowerCase() == mime)
          .toList();
      if (preferred.isEmpty) return;
      final others = all
          .where((c) => c.mimeType.toLowerCase() != mime)
          .toList();
      for (final t in await pc.getTransceivers()) {
        if (t.sender.senderId == _sender?.senderId) {
          await t.setCodecPreferences([...preferred, ...others]);
        }
      }
    } catch (e) {
      debugPrint('BeamX: codec preference not supported here ($e)');
    }
  }

  /// Applies frame rate, bitrate and resolution limits to the outgoing video.
  Future<void> _applyEncoding() async {
    final sender = _sender;
    if (sender == null) return;
    final q = _quality;
    // "1080p" means the short side, so a portrait phone stays sharp, and
    // the long side is capped so every encoder accepts the frames.
    final w = _sourceWidth, h = _sourceHeight;
    if (w != null && h != null) _scale = encodeScale(w, h, q.resolution);
    final short = w == null || h == null ? null : (w < h ? w : h);
    try {
      final params = sender.parameters;
      final cached = (params.encodings?.isNotEmpty ?? false)
          ? params.encodings!.first
          : null;
      final maxBitrate = q.maxBitrate.round();
      // A clean encoding with only the limits we want. Copying the cached
      // one sent fields (ssrc, rid, temporal layers) that WebRTC refuses to
      // change, so every update was rejected and the default ~2.5 Mbps,
      // full-size stream was used instead.
      RTCRtpEncoding clean() => RTCRtpEncoding(
        active: true,
        numTemporalLayers: null,
        maxFramerate: q.fps,
        // Without a limit, WebRTC caps screen sharing at ~2.5 Mbps.
        maxBitrate: maxBitrate,
        scaleResolutionDownBy: _scale,
        priority: RTCPriorityType.high,
      );
      final e = clean();
      params.encodings = [e];
      // Screens default to "keep resolution, drop frames", which felt laggy.
      params.degradationPreference = q.fps >= 60
          ? RTCDegradationPreference.MAINTAIN_FRAMERATE
          : RTCDegradationPreference.BALANCED;
      var ok = await sender.setParameters(params);
      if (!ok) {
        DiagLog.add('encoding attempt 1 rejected (cached: ${cached?.toMap()})');
        params.degradationPreference = null;
        params.encodings = [clean()];
        ok = await sender.setParameters(params);
      }
      if (!ok) {
        DiagLog.add('encoding attempt 2 rejected');
        params.encodings = [
          RTCRtpEncoding(numTemporalLayers: null, maxBitrate: maxBitrate)
            ..scaleResolutionDownBy = _scale,
        ];
        ok = await sender.setParameters(params);
      }
      DiagLog.add(
        'encoding ${ok ? 'applied' : 'REJECTED'}: short side ${short ?? '?'} → ${q.resolution}p '
        '(scale ${_scale.toStringAsFixed(2)}), ${q.fps} FPS, '
        'max ${(e.maxBitrate! / 1e6).toStringAsFixed(1)} Mbps',
      );
    } catch (err) {
      DiagLog.add('could not apply encoding ($err)');
    }
  }

  /// Starts the encoder near its target instead of WebRTC's slow ~300 kbps
  /// ramp-up, which made the first seconds blurry. Applied to the remote
  /// answer locally, after its authenticity check.
  String _boostStartBitrate(String sdp) {
    final maxKbps = (_quality.maxBitrate / 1000).round();
    // Internet paths are less predictable, so start lower there.
    final target = overInternet ? 2500 : (maxKbps * 0.6).round();
    return withStartBitrate(
      sdp,
      startKbps: target < maxKbps ? target : maxKbps,
    );
  }

  /// Viewer side: ask the sharing device for a new quality.
  void requestQuality(StreamQuality q) {
    if (isSharer || q == _quality) return;
    _quality = q;
    _sendSession({'t': 'quality', 'quality': q.toJson()});
  }

  /// Sends a session message over the data channel when it's open (it
  /// survives a dropped setup connection), otherwise over the setup channel.
  void _sendSession(Map<String, Object?> m) {
    if (link.ready.value) {
      link.sendSessionMessage(m);
    } else {
      _channel.send(m);
    }
  }

  Future<void> _pollStats() async {
    final pc = _pc;
    if (pc == null || phase == SessionPhase.ended) return;
    try {
      final reports = await pc.getStats();
      final next = _statsReader.read([
        for (final r in reports) StatsEntry(r.id, r.type, r.values),
      ]);

      // Learn the real screen size once from the local preview (the
      // captured frames), then scale to the target.
      // The captured size, from the local preview. Learned on the first
      // frames and again when it changes (a phone rotating, a monitor
      // changing resolution), then the encoder is scaled to the target.
      if (isSharer) {
        final vw = renderer.videoWidth, vh = renderer.videoHeight;
        if (vw > 0 && vh > 0 && (vw != _sourceWidth || vh != _sourceHeight)) {
          _sourceWidth = vw;
          _sourceHeight = vh;
          DiagLog.add('capturing ${vw}x$vh');
          await _applyEncoding();
        }
      }
      stats.value = next;
    } catch (_) {
      // Stats are best-effort.
    }
  }

  bool get _over => phase == SessionPhase.ended;

  void _setPhase(SessionPhase p) {
    if (phase == p || phase == SessionPhase.ended) return;
    phase = p;
    notifyListeners();
  }

  /// Ends the session and releases the camera/screen, renderer and network.
  Future<void> close([String reason = 'Session ended']) =>
      _end(reason, const {}, failed: false);

  /// Ends the session because something went wrong. [reason] may contain
  /// `{placeholders}` filled from [args].
  Future<void> fail(String reason, [Map<String, Object?> args = const {}]) =>
      _end(reason, args, failed: true);

  Future<void> _end(
    String template,
    Map<String, Object?> args, {
    required bool failed,
  }) async {
    if (phase == SessionPhase.ended) return;
    phase = SessionPhase.ended;
    var reason = template;
    for (final e in args.entries) {
      reason = reason.replaceAll('{${e.key}}', '${e.value}');
    }
    endReason = reason;
    endMessage = tr(template, args);
    endedWithError = failed;
    // What each side offered: shows whether the devices could ever have
    // reached each other (e.g. different networks, or no relay).
    if (!_everConnected && _pc != null) {
      DiagLog.add(
        'addresses: this device $_localAddresses, other device '
        '$_remoteAddresses',
      );
    }
    DiagLog.add('session ended: $reason');
    try {
      await _closeResources(reason);
    } finally {
      if (!_ended.isCompleted) _ended.complete(reason);
      notifyListeners();
    }
  }

  Future<void> _closeResources(String reason) async {
    _statsTimer?.cancel();
    _graceTimer?.cancel();
    _connectTimer?.cancel();
    _restartTimer?.cancel();
    // A failure's reason goes along, so the other device can show the real
    // cause instead of "ended the session".
    final bye = <String, Object?>{
      't': 'bye',
      if (endedWithError || _tellPeer) 'reason': reason,
      if (endedWithError) 'error': true,
    };
    if (link.ready.value) link.sendSessionMessage(bye);
    _channel.send(bye);
    _channel.close(reason);
    // Each step runs even if an earlier one fails, so a single error can't
    // leave the screen capture, peer connection or renderer running.
    await _quietly(() async => _messages?.cancel());
    await _quietly(stopRecording);
    await _quietly(link.close);
    for (final t in [...?_localStream?.getTracks(), ...?_mic?.getTracks()]) {
      await _quietly(t.stop);
    }
    await _quietly(() async => _mic?.dispose());
    await _quietly(() async => _localStream?.dispose());
    await _quietly(() async => renderer.srcObject = null);
    await _quietly(() async => _pc?.close());
    await _quietly(() async => _pc?.dispose());
    await _quietly(renderer.dispose);
    if (isSharer) await _quietly(ScreenCapture.stopService);
  }

  static Future<void> _quietly(Future<Object?> Function() step) async {
    try {
      await step();
    } catch (e) {
      DiagLog.add('cleanup step failed: $e');
    }
  }
}
