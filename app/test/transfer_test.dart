import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flylink/link.dart';
import 'package:flylink/transfer.dart';
import 'package:path/path.dart' as p;

void main() {
  test('reject external hosts and sanitize filenames', () {
    expect(privateIp('127.0.0.1'), isFalse);
    expect(privateIp('9.9.9.9'), isFalse);
    expect(privateIp('192.168.1.5'), isTrue);
    expect(safeName('../test.txt'), isNot(contains('/')));
    expect(safeName(r'..\..\CON:setup.'), isNot(contains('\\')));
    expect(safeName('NUL.log'), 'file_NUL.log');
    expect(pairingNumber('a', 'b'), matches(RegExp(r'^\d{6}$')));
    expect(pairingNumber('a', 'b'), isNot(pairingNumber('b', 'a')));
  });
  for (final corrupt in [true, false]) {
    test(
      'file approval, pause, resume and integrity, corrupt=$corrupt',
      () async {
        final dir = await Directory.systemTemp.createTemp('flylink-test-');
        addTearDown(() => dir.delete(recursive: true));
        final input = File(p.join(dir.path, 'hello.bin'));
        final content = Uint8List.fromList(
          List.generate(600000, (i) => i % 233),
        );
        await input.writeAsBytes(content);
        final root = Directory(p.join(dir.path, 'out'));
        final hash = await checksum(input.path);
        final partial = File(p.join(dir.path, '$hash.part'));
        await partial.writeAsBytes(content.sublist(0, 550));
        final offered = Completer<void>(), finished = Completer<void>();
        late Transfers a, b;
        bool changed = false;
        a = Transfers(
          root,
          dir,
          (m) async {
            if (m is Uint8List && corrupt && !changed) {
              m[25] ^= 1;
              changed = true;
            }
            await b.handle(m);
          },
          () {
            if (a.jobs.isNotEmpty &&
                a.jobs.first.done &&
                !finished.isCompleted) {
              finished.complete();
            }
          },
          (_) {},
        );
        b = Transfers(root, dir, (m) async => a.handle(m), () {
          if (b.receiving?.state == 'Incoming' && !offered.isCompleted) {
            offered.complete();
          }
        }, (_) {});
        a.add([input.path]);
        await offered.future.timeout(const Duration(seconds: 10));
        expect(await partial.length(), 550);
        await b.accept(b.receiving!);
        final job = a.jobs.single;
        expect(job.initial, 550);
        await a.pause(job);
        expect(b.receiving!.paused, true);
        await a.pause(job);
        await finished.future.timeout(const Duration(seconds: 15));
        expect(await partial.exists(), isFalse);
        if (corrupt) {
          expect(b.jobs.single.state, 'Failed');
          expect(root.existsSync(), isFalse);
        } else {
          expect(job.state, 'Complete');
          expect(await checksum(b.jobs.single.path), hash);
          await a.text('A message ✓');
          expect(b.jobs.last.name, 'A message ✓');
          expect(a.jobs.last.state, 'Complete');
        }
      },
    );
  }

  test('empty (0-byte) file transfer and verification', () async {
    final dir = await Directory.systemTemp.createTemp('flylink-empty-');
    addTearDown(() => dir.delete(recursive: true));
    final emptyFile = File(p.join(dir.path, 'empty.txt'));
    await emptyFile.writeAsBytes(Uint8List(0));
    final root = Directory(p.join(dir.path, 'out'));
    final hash = await checksum(emptyFile.path);
    final offered = Completer<void>(), finished = Completer<void>();
    late Transfers a, b;
    a = Transfers(
      root,
      dir,
      (m) async => b.handle(m),
      () {
        if (a.jobs.isNotEmpty && a.jobs.first.done && !finished.isCompleted) {
          finished.complete();
        }
      },
      (_) {},
    );
    b = Transfers(
      root,
      dir,
      (m) async => a.handle(m),
      () {
        if (b.receiving?.state == 'Incoming' && !offered.isCompleted) {
          offered.complete();
        }
      },
      (_) {},
    );
    a.add([emptyFile.path]);
    await offered.future.timeout(const Duration(seconds: 10));
    await b.accept(b.receiving!);
    await finished.future.timeout(const Duration(seconds: 10));
    expect(a.jobs.single.state, 'Complete');
    expect(b.jobs.single.state, 'Complete');
    expect(await checksum(b.jobs.single.path), hash);
    expect(await File(p.join(dir.path, '$hash.part')).exists(), isFalse);
  });

  test('multi-file queue where first is declined and second succeeds', () async {
    final dir = await Directory.systemTemp.createTemp('flylink-multi-');
    addTearDown(() => dir.delete(recursive: true));
    final f1 = File(p.join(dir.path, 'first.bin'));
    final f2 = File(p.join(dir.path, 'second.bin'));
    await f1.writeAsBytes(Uint8List.fromList([1, 2, 3, 4]));
    await f2.writeAsBytes(Uint8List.fromList([5, 6, 7, 8, 9]));
    final root = Directory(p.join(dir.path, 'out'));
    final firstOffered = Completer<void>();
    final secondOffered = Completer<void>();
    final secondDone = Completer<void>();
    late Transfers a, b;
    a = Transfers(
      root,
      dir,
      (m) async => b.handle(m),
      () {
        if (a.jobs.length == 2 && a.jobs[1].done && !secondDone.isCompleted) {
          secondDone.complete();
        }
      },
      (_) {},
    );
    b = Transfers(
      root,
      dir,
      (m) async => a.handle(m),
      () {
        if (b.receiving?.state == 'Incoming') {
          if (b.receiving!.name == 'first.bin' && !firstOffered.isCompleted) {
            firstOffered.complete();
          } else if (b.receiving!.name == 'second.bin' &&
              !secondOffered.isCompleted) {
            secondOffered.complete();
          }
        }
      },
      (_) {},
    );
    a.add([f1.path, f2.path]);
    await firstOffered.future.timeout(const Duration(seconds: 10));
    await b.cancel(b.receiving!);
    await secondOffered.future.timeout(const Duration(seconds: 10));
    await b.accept(b.receiving!);
    await secondDone.future.timeout(const Duration(seconds: 10));
    expect(a.jobs[0].state, 'Declined');
    expect(b.jobs[0].state, 'Canceled');
    expect(a.jobs[1].state, 'Complete');
    expect(b.jobs[1].state, 'Complete');
    expect(await File(b.jobs[1].path).readAsBytes(), [5, 6, 7, 8, 9]);
  });
}
