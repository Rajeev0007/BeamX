import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../../core/format.dart';
import '../../l10n/strings.dart';
import '../platform/prompts.dart';
import '../platform/save_location.dart';
import '../security/trust_store.dart';
import 'transfer_service.dart';

/// What [FileTransfer] needs from the data channel.
abstract class FileTransferChannel {
  /// True while messages can be sent.
  bool get isOpen;

  /// Bytes queued for sending but not sent yet.
  Future<int> bufferedAmount();

  Future<void> sendJson(Map<String, Object?> message);
  Future<void> sendBinary(Uint8List data);
}

/// Sends and receives files over the data channel, one at a time in each
/// direction. The receiver is asked before anything is saved.
///
/// Messages: `file-offer` → `file-answer` → binary chunks → `file-done`,
/// or `file-cancel` from either side at any point.
class FileTransfer {
  FileTransfer({
    required this.peerName,
    required this._channel,
    required this._transfers,
    required this._saveFolder,
    this._prompts = Prompts.dialogs,
    // Shorter in tests.
    this._answerTimeout = const Duration(seconds: 120),
    this._incomingTimeout = const Duration(seconds: 90),
  });

  static const _chunk = 16 * 1024;
  static const _maxBuffered = 1024 * 1024;
  static const maxFileSize = 4 * 1024 * 1024 * 1024; // 4 GB

  final String peerName;
  final FileTransferChannel _channel;
  final TransferService _transfers;
  final String Function() _saveFolder;
  final Prompts _prompts;

  /// How long the receiver has to accept or decline an offer.
  final Duration _answerTimeout;

  /// An accepted file that stops arriving for this long is given up, so it
  /// can't block later transfers.
  final Duration _incomingTimeout;

  bool _closed = false;

  // Outgoing files, one at a time.
  final List<_OutFile> _queue = [];
  bool _sending = false;
  final Map<String, Completer<bool>> _answers = {};
  TransferItem? _outgoing;

  /// Set when the receiver cancels the file being sent.
  String? _outgoingCancelled;

  // Incoming file.
  TransferItem? _incoming;
  IOSink? _sink;
  File? _file;

  /// The offer the user is being asked about, if any. Only one at a time.
  String? _offerId;

  /// When the incoming file last made progress.
  DateTime _incomingActivity = DateTime.now();
  DateTime _lastRecvUi = DateTime.now();

  // ---------- Sending ----------

  /// Opens the system file picker and sends the chosen files.
  Future<void> pickAndSend() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty || _closed) return;
    _queue.addAll(files.map(_OutFile.picked));
    unawaited(pump());
  }

  /// Sends files from disk, e.g. dragged onto the window.
  void sendPaths(List<String> paths) {
    if (_closed) return;
    _queue.addAll(paths.map(_OutFile.path));
    unawaited(pump());
  }

  /// Sends queued files. Call again when the channel opens.
  Future<void> pump() async {
    if (_sending || !_channel.isOpen) return;
    _sending = true;
    try {
      while (_queue.isNotEmpty && _channel.isOpen && !_closed) {
        await _sendOne(_queue.removeAt(0));
      }
    } finally {
      _sending = false;
    }
  }

  Future<void> _sendOne(_OutFile f) async {
    final size = await f.length() ?? 0;
    final id = TrustStore.randomHex(8);
    final item = TransferItem(
      id: id,
      name: f.name,
      size: size,
      direction: TransferDirection.outgoing,
      peer: peerName,
    );
    _transfers.add(item);
    if (size > maxFileSize) {
      _finish(
        item,
        TransferStatus.failed,
        msg('Files over 4 GB are not supported'),
      );
      return;
    }

    final answer = Completer<bool>();
    _answers[id] = answer;
    await _channel.sendJson({
      't': 'file-offer',
      'id': id,
      'name': f.name,
      'size': size,
    });
    var timedOut = false;
    final ok = await answer.future.timeout(
      _answerTimeout,
      onTimeout: () {
        timedOut = true;
        return false;
      },
    );
    _answers.remove(id);
    if (_closed) {
      _finish(item, TransferStatus.failed, msg('Disconnected'));
      return;
    }
    if (timedOut) {
      // Tell the other device to stop waiting for this file.
      await _channel.sendJson({
        't': 'file-cancel',
        'id': id,
        'reason': msg('No answer'),
      });
      _finish(
        item,
        TransferStatus.failed,
        tr('No answer from {name}', {'name': peerName}),
      );
      return;
    }
    if (!ok) {
      _finish(item, TransferStatus.declined, null);
      return;
    }

    item.status = TransferStatus.active;
    _outgoing = item;
    _outgoingCancelled = null;
    _transfers.changed();
    try {
      var lastUi = DateTime.now();
      var chunks = 0;
      await for (final chunk in f.read()) {
        final data = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
        for (var o = 0; o < data.length; o += _chunk) {
          if (_closed || !_channel.isOpen) {
            throw StateError(msg('Connection closed'));
          }
          if (_outgoingCancelled == id) {
            throw StateError(tr('Cancelled by {name}', {'name': peerName}));
          }
          final end = o + _chunk > data.length ? data.length : o + _chunk;
          // Asking for the queue size is a call into the native side, so
          // only every 128 KB (well under the 1 MB limit).
          if (++chunks % 8 == 0) await _waitForBuffer();
          await _channel.sendBinary(Uint8List.sublistView(data, o, end));
          item.transferred += end - o;
          if (DateTime.now().difference(lastUi).inMilliseconds > 200) {
            lastUi = DateTime.now();
            _transfers.changed();
          }
        }
      }
      await _channel.sendJson({'t': 'file-done', 'id': id});
      _finish(item, TransferStatus.done, null);
    } catch (e) {
      await _channel.sendJson({
        't': 'file-cancel',
        'id': id,
        'reason': msg('Sending failed'),
      });
      // StateError's text starts with "Bad state:", which reads badly.
      _finish(item, TransferStatus.failed, e is StateError ? e.message : '$e');
    } finally {
      _outgoing = null;
    }
  }

  /// Keeps the send buffer small so memory use stays low and the video
  /// isn't starved.
  /// Sending on regardless would let the queue grow until WebRTC closes
  /// the data channel (about 16 MB), which ends files, clipboard and
  /// control for the whole session; so a link that stays stuck fails the
  /// file instead.
  Future<void> _waitForBuffer() async {
    var waited = 0;
    while (await _channel.bufferedAmount() > _maxBuffered) {
      if (waited >= 30000) throw StateError(msg('The connection is too slow'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      waited += 20;
    }
  }

  /// Receiving steps run one after another: writing a chunk, finishing a
  /// file and starting the next one. Data channel messages are handled
  /// without waiting for the previous one, so without this the next file's
  /// offer could arrive while the last file was still being written, and
  /// was declined.
  Future<void> _rx = Future.value();

  Future<T> _serial<T>(Future<T> Function() step) {
    final r = _rx.then((_) => step());
    _rx = r.then((_) {}, onError: (Object _) {});
    return r;
  }

  /// Bytes written since the last flush. The file is flushed every few MB,
  /// so a fast network and a slow disk can't fill the memory.
  int _unflushed = 0;
  static const _flushEvery = 4 * 1024 * 1024;

  // ---------- Receiving ----------

  /// Handles a `file-*` message. Returns false for other messages.
  Future<bool> handleMessage(Map<dynamic, dynamic> m) async {
    switch (m['t']) {
      case 'file-offer':
        await _onFileOffer(m);
      case 'file-answer':
        final id = m['id'];
        if (id is String) _answers.remove(id)?.complete(m['ok'] == true);
      case 'file-done':
        await _serial(() => _onFileDone(m['id']));
      case 'file-cancel':
        final id = m['id'], reason = m['reason'];
        final text = reason is String
            ? cleanText(reason, 200, fallback: msg('Cancelled by sender'))
            : msg('Cancelled by sender');
        // The sender gave up on an offer we're still asking about: its
        // answer will be ignored.
        if (id is String && id == _offerId) _offerId = null;
        // The receiver gave up on the file we're sending: stop sending.
        if (id is String && id == _outgoing?.id) _outgoingCancelled = id;
        // Only cancel the transfer the message is about.
        await _serial(() async {
          if (id == null || id == _incoming?.id) await _failIncoming(text);
        });
      default:
        return false;
    }
    return true;
  }

  Future<void> _onFileOffer(Map<dynamic, dynamic> m) async {
    final id = m['id'], name = m['name'], size = m['size'];
    if (id is! String || id.length > 32 || name is! String || size is! int) {
      return;
    }
    // Checked after the previous file has been completely written. One
    // file at a time: a second offer while one is being asked about or
    // received would mix up the two files.
    final busy = await _serial(() async {
      if (size < 0 ||
          size > maxFileSize ||
          _incoming != null ||
          _offerId != null) {
        return true;
      }
      _offerId = id; // claimed here, before the next offer is checked
      return false;
    });
    if (busy) {
      await _channel.sendJson({'t': 'file-answer', 'id': id, 'ok': false});
      return;
    }
    final safe = safeFileName(name);
    final ok = await _prompts.confirmIncomingFile(
      from: peerName,
      name: safe,
      size: size,
    );
    // Cleared if the sender cancelled the offer while we were asking.
    final stillOffered = _offerId == id;
    _offerId = null;
    if (!ok || _closed || !stillOffered) {
      await _channel.sendJson({'t': 'file-answer', 'id': id, 'ok': false});
      return;
    }
    try {
      final dir = await SaveLocation.dir(custom: _saveFolder());
      final file = await SaveLocation.uniqueFile(dir, safe);
      final sink = file.openWrite();
      _sink = sink;
      _file = file;
      _unflushed = 0;
      // A write that fails (disk full, folder removed) shows up here.
      unawaited(
        sink.done.then<void>(
          (_) {},
          onError: (Object e) => _serial(() async {
            if (_incoming?.id != id) return;
            await _channel.sendJson({
              't': 'file-cancel',
              'id': id,
              'reason': msg('Could not save the file'),
            });
            await _failIncoming(msg('Could not save the file'));
          }),
        ),
      );
      final item =
          TransferItem(
              id: id,
              name: safe,
              size: size,
              direction: TransferDirection.incoming,
              peer: peerName,
            )
            ..status = TransferStatus.active
            ..path = file.path;
      _incoming = item;
      _incomingActivity = DateTime.now();
      _transfers.add(item);
      await _channel.sendJson({'t': 'file-answer', 'id': id, 'ok': true});
    } catch (e) {
      await _channel.sendJson({'t': 'file-answer', 'id': id, 'ok': false});
    }
  }

  /// Handles a binary message: the next part of the incoming file.
  Future<void> handleChunk(Uint8List data) => _serial(() => _onChunk(data));

  Future<void> _onChunk(Uint8List data) async {
    final item = _incoming;
    final sink = _sink;
    if (item == null || sink == null) return;
    if (item.transferred + data.length > item.size) {
      await _channel.sendJson({
        't': 'file-cancel',
        'id': item.id,
        'reason': msg('Too much data'),
      });
      await _failIncoming(msg('Received more data than announced'));
      return;
    }
    sink.add(data);
    item.transferred += data.length;
    _unflushed += data.length;
    if (_unflushed >= _flushEvery) {
      _unflushed = 0;
      try {
        await sink.flush();
      } catch (_) {
        await _failIncoming(msg('Could not save the file'));
        return;
      }
    }
    _incomingActivity = DateTime.now();
    if (DateTime.now().difference(_lastRecvUi).inMilliseconds > 200) {
      _lastRecvUi = DateTime.now();
      _transfers.changed();
    }
  }

  /// Call about once a second: gives up an incoming file that stopped.
  Future<void> tick() => _serial(() async {
    final item = _incoming;
    if (item != null &&
        DateTime.now().difference(_incomingActivity) > _incomingTimeout) {
      await _channel.sendJson({
        't': 'file-cancel',
        'id': item.id,
        'reason': msg('Timed out'),
      });
      await _failIncoming(msg('The sender stopped sending'));
    }
  });

  Future<void> _onFileDone(Object? id) async {
    final item = _incoming;
    if (item == null || id != item.id) return;
    if (item.transferred != item.size) {
      await _failIncoming(msg('File is incomplete'));
      return;
    }
    final sink = _sink, file = _file;
    _sink = null;
    _file = null;
    _incoming = null;
    try {
      await sink?.flush();
      await sink?.close();
    } catch (_) {
      // Disk full or the folder went away: don't leave half a file.
      try {
        await file?.delete();
      } catch (_) {}
      item.path = null;
      _finish(item, TransferStatus.failed, msg('Could not save the file'));
      return;
    }
    _finish(item, TransferStatus.done, null);
  }

  Future<void> _failIncoming(String reason) async {
    final item = _incoming;
    if (item == null) return;
    _incoming = null;
    final sink = _sink, file = _file;
    _sink = null;
    _file = null;
    // Separately: a sink that failed to close must not keep the partial
    // file.
    try {
      await sink?.close();
    } catch (_) {}
    try {
      await file?.delete();
    } catch (_) {}
    item.path = null;
    _finish(item, TransferStatus.failed, reason);
  }

  void _finish(TransferItem item, TransferStatus status, String? error) {
    item.status = status;
    item.error = error;
    _transfers.changed();
  }

  /// Keeps only a plain file name: no folders, control or reserved
  /// characters.
  static String safeFileName(String name) {
    var n = name.split(RegExp(r'[\\/]')).last;
    // Invisible direction marks could make "photo\u202Egpj.exe" look like
    // "photoexe.jpg".
    n = n.replaceAll(
      RegExp(r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]'),
      '',
    );
    n = n.replaceAll(RegExp(r'[\u0000-\u001F\u007F<>:"|?*]'), '_').trim();
    n = n.replaceAll(RegExp(r'^[.\s]+'), '');
    // Windows refuses names ending in a dot or space.
    n = n.replaceAll(RegExp(r'[.\s]+$'), '');
    if (n.runes.length > 120) {
      final dot = n.lastIndexOf('.');
      final ext = dot > 0 && n.length - dot <= 10 ? n.substring(dot) : '';
      // By characters, so an emoji is never cut in half.
      final stem = String.fromCharCodes(
        n.substring(0, n.length - ext.length).runes.take(120 - ext.length),
      );
      n = stem + ext;
    }
    // Names Windows reserves for devices, with or without an extension.
    if (RegExp(
      r'^(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|$)',
      caseSensitive: false,
    ).hasMatch(n)) {
      n = '_$n';
    }
    return n.isEmpty ? 'file' : n;
  }

  /// Fails everything still queued, sending or arriving.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final c in _answers.values) {
      if (!c.isCompleted) c.complete(false);
    }
    _answers.clear();
    for (final f in _queue) {
      final item = TransferItem(
        id: TrustStore.randomHex(8),
        name: f.name,
        size: 0,
        direction: TransferDirection.outgoing,
        peer: peerName,
      );
      _transfers.add(item);
      _finish(item, TransferStatus.failed, msg('Disconnected before sending'));
    }
    _queue.clear();
    final out = _outgoing;
    if (out != null) _finish(out, TransferStatus.failed, msg('Disconnected'));
    await _serial(() => _failIncoming(msg('Disconnected')));
  }
}

/// A file to send: picked with the file picker, or a path on disk.
class _OutFile {
  _OutFile(this.name, this.length, this.read);

  factory _OutFile.picked(PlatformFile f) =>
      _OutFile(f.name, f.length, f.readAsByteStream);

  factory _OutFile.path(String p) {
    final f = File(p);
    return _OutFile(p.split(RegExp(r'[\\/]')).last, () async {
      try {
        return await f.length();
      } catch (_) {
        return null;
      }
    }, f.openRead);
  }

  final String name;
  final Future<int?> Function() length;
  final Stream<List<int>> Function() read;
}
