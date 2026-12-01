import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:beamx/services/platform/prompts.dart';
import 'package:beamx/services/session/file_transfer.dart';
import 'package:beamx/services/session/transfer_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show DesktopCapturerSource;

/// Delivers messages to the other side's [FileTransfer], like the data
/// channel would.
class _Pipe implements FileTransferChannel {
  FileTransfer? other;
  bool open = true;
  final sent = <Map<String, Object?>>[];

  @override
  bool get isOpen => open;

  @override
  Future<int> bufferedAmount() async => 0;

  // Like the real data channel, sending doesn't wait for the other side to
  // handle the message, and messages arrive in order.
  @override
  Future<void> sendJson(Map<String, Object?> m) async {
    sent.add(m);
    // Round-trip through JSON, as on the wire.
    final wire = jsonDecode(jsonEncode(m)) as Map;
    final to = other;
    if (to != null) unawaited(Future(() => to.handleMessage(wire)));
  }

  @override
  Future<void> sendBinary(Uint8List data) async {
    final copy = Uint8List.fromList(data);
    final to = other;
    if (to != null) unawaited(Future(() => to.handleChunk(copy)));
  }
}

/// Answers the "save this file?" question for the user.
class _Answer extends Prompts {
  _Answer(this.answer);
  Future<bool> Function() answer;
  int asked = 0;

  @override
  Future<bool> confirmIncomingFile({
    required String from,
    required String name,
    required int size,
  }) {
    asked++;
    return answer();
  }

  @override
  Future<DesktopCapturerSource?> chooseScreen(
    List<DesktopCapturerSource> sources,
  ) async => null;
}

void main() {
  late Directory tmp;
  late File source;
  late _Pipe toReceiver, toSender;
  late TransferService sent, received;

  FileTransfer sender0() => FileTransfer(
    peerName: 'Receiver',
    channel: toReceiver,
    transfers: sent,
    saveFolder: () => '${tmp.path}/unused',
    prompts: _Answer(() async => false),
    answerTimeout: const Duration(milliseconds: 300),
  );

  FileTransfer receiver0(_Answer prompts) => FileTransfer(
    peerName: 'Sender',
    channel: toSender,
    transfers: received,
    saveFolder: () => '${tmp.path}/in',
    prompts: prompts,
    incomingTimeout: const Duration(milliseconds: 200),
  );

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('beamx-test-');
    source = File('${tmp.path}/photo.jpg');
    // 100 KB, so it goes in several chunks.
    await source.writeAsBytes(List.generate(100 * 1024, (i) => i % 251));
    toReceiver = _Pipe();
    toSender = _Pipe();
    sent = TransferService();
    received = TransferService();
  });

  tearDown(() => tmp.delete(recursive: true));

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  /// Waits up to 5 seconds for [done].
  Future<void> waitUntil(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await settle();
    }
  }

  test('sends a file that the receiver accepts', () async {
    final sender = sender0();
    final receiver = receiver0(_Answer(() async => true));
    toReceiver.other = receiver;
    toSender.other = sender;

    sender.sendPaths([source.path]);
    await waitUntil(
      () => sent.items.firstOrNull?.status == TransferStatus.done,
    );
    expect(sent.items.single.status, TransferStatus.done);
    final item = received.items.single;
    expect(item.status, TransferStatus.done);
    expect(await File(item.path!).readAsBytes(), await source.readAsBytes());
  });

  test('several files in a row are all received', () async {
    final sender = sender0();
    final receiver = receiver0(_Answer(() async => true));
    toReceiver.other = receiver;
    toSender.other = sender;
    final paths = <String>[];
    for (var i = 0; i < 4; i++) {
      final f = File('${tmp.path}/file$i.bin');
      await f.writeAsBytes(List.generate(64 * 1024 + i, (j) => (j + i) % 256));
      paths.add(f.path);
    }

    sender.sendPaths(paths);
    await waitUntil(
      () =>
          sent.items.length == 4 &&
          sent.items.every((t) => t.status != TransferStatus.active) &&
          sent.items.every((t) => t.status != TransferStatus.waiting),
    );
    expect(sent.items.map((t) => t.status), everyElement(TransferStatus.done));
    expect(received.items, hasLength(4));
    for (var i = 0; i < 4; i++) {
      final got = received.items.firstWhere((t) => t.name == 'file$i.bin');
      expect(got.status, TransferStatus.done);
      expect(
        await File(got.path!).readAsBytes(),
        await File(paths[i]).readAsBytes(),
      );
    }
  });

  test('a declined file is not saved', () async {
    final sender = sender0();
    final receiver = receiver0(_Answer(() async => false));
    toReceiver.other = receiver;
    toSender.other = sender;

    sender.sendPaths([source.path]);
    await settle();
    expect(sent.items.single.status, TransferStatus.declined);
    expect(received.items, isEmpty);
    expect(Directory('${tmp.path}/in').existsSync(), isFalse);
  });

  test('a late "Save" after the sender gave up is ignored', () async {
    final answer = Completer<bool>();
    final prompts = _Answer(() => answer.future);
    final sender = sender0();
    final receiver = receiver0(prompts);
    toReceiver.other = receiver;
    toSender.other = sender;

    sender.sendPaths([source.path]);
    // The sender's 300 ms answer timeout passes.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(sent.items.single.status, TransferStatus.failed);
    answer.complete(true);
    await settle();
    // Nothing is waiting for data that will never come.
    expect(received.items, isEmpty);

    // And the next file goes through.
    prompts.answer = () async => true;
    sender.sendPaths([source.path]);
    await waitUntil(
      () => sent.items.firstOrNull?.status == TransferStatus.done,
    );
    expect(sent.items.first.status, TransferStatus.done);
  });

  test(
    'a second offer while the first is being asked about is refused',
    () async {
      final answer = Completer<bool>();
      final prompts = _Answer(() => answer.future);
      final receiver = receiver0(prompts);
      toSender.other = null; // look at the replies only

      unawaited(
        receiver.handleMessage({
          't': 'file-offer',
          'id': 'one',
          'name': 'a.txt',
          'size': 3,
        }),
      );
      await receiver.handleMessage({
        't': 'file-offer',
        'id': 'two',
        'name': 'b.txt',
        'size': 3,
      });
      expect(prompts.asked, 1);
      expect(toSender.sent.last, {
        't': 'file-answer',
        'id': 'two',
        'ok': false,
      });
      answer.complete(false);
    },
  );

  test('an accepted file that stops arriving is given up', () async {
    final receiver = receiver0(_Answer(() async => true));
    await receiver.handleMessage({
      't': 'file-offer',
      'id': 'one',
      'name': 'a.txt',
      'size': 10,
    });
    await receiver.handleChunk(Uint8List.fromList([1, 2, 3]));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await receiver.tick();
    expect(received.items.single.status, TransferStatus.failed);
    expect(toSender.sent.last['t'], 'file-cancel');
    // The partial file is deleted.
    expect(Directory('${tmp.path}/in').listSync(), isEmpty);
  });

  test('more data than announced is refused', () async {
    final receiver = receiver0(_Answer(() async => true));
    await receiver.handleMessage({
      't': 'file-offer',
      'id': 'one',
      'name': 'a.txt',
      'size': 2,
    });
    await receiver.handleChunk(Uint8List.fromList([1, 2, 3]));
    expect(received.items.single.status, TransferStatus.failed);
  });

  test('a cancel for another transfer is ignored', () async {
    final receiver = receiver0(_Answer(() async => true));
    await receiver.handleMessage({
      't': 'file-offer',
      'id': 'one',
      'name': 'a.txt',
      'size': 10,
    });
    await receiver.handleMessage({'t': 'file-cancel', 'id': 'other'});
    expect(received.items.single.status, TransferStatus.active);
    await receiver.close();
  });

  group('safeFileName', () {
    test('keeps only the file name', () {
      expect(FileTransfer.safeFileName('../../etc/passwd'), 'passwd');
      expect(FileTransfer.safeFileName(r'C:\Users\x\evil.exe'), 'evil.exe');
    });
    test('replaces reserved characters', () {
      expect(
        FileTransfer.safeFileName('a<b>c:d"e|f?g*h.txt'),
        'a_b_c_d_e_f_g_h.txt',
      );
    });
    test('drops leading dots and handles empty names', () {
      expect(FileTransfer.safeFileName('.bashrc'), 'bashrc');
      expect(FileTransfer.safeFileName('...'), 'file');
    });
    test('removes invisible direction marks', () {
      // Would display as "invoiceexe.pdf".
      expect(
        FileTransfer.safeFileName('invoice\u202Efdp.exe'),
        'invoicefdp.exe',
      );
    });
    test('avoids names Windows reserves', () {
      expect(FileTransfer.safeFileName('CON'), '_CON');
      expect(FileTransfer.safeFileName('nul.txt'), '_nul.txt');
      expect(FileTransfer.safeFileName('com1.log'), '_com1.log');
      expect(FileTransfer.safeFileName('console.txt'), 'console.txt');
      expect(FileTransfer.safeFileName('report. '), 'report');
    });
    test('never cuts an emoji in half', () {
      final n = FileTransfer.safeFileName('${'😀' * 130}.png');
      expect(n.endsWith('.png'), isTrue);
      expect(
        n.runes.every(
          (r) => r == 0x1F600 || '.png'.contains(String.fromCharCode(r)),
        ),
        isTrue,
      );
    });
    test('shortens long names but keeps the extension', () {
      final n = FileTransfer.safeFileName('${'x' * 200}.pdf');
      expect(n.length, 120);
      expect(n.endsWith('.pdf'), isTrue);
    });
  });
}
