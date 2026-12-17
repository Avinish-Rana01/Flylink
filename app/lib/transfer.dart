import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'link.dart';

String safeName(String raw) {
  var name = raw
      .replaceAll(
        RegExp(r'[<>:"/\\|?*\x00-\x1F\u202A-\u202E\u2066-\u2069]'),
        '_',
      )
      .trim();
  name = String.fromCharCodes(name.runes.take(60))
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (name.isEmpty ||
      RegExp(
        r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)',
        caseSensitive: false,
      ).hasMatch(name)) {
    name = 'file_$name';
  }
  return name;
}

Future<String> checksum(String path) => Isolate.run(
  () async => (await sha256.bind(File(path).openRead()).first).toString(),
);

class Job {
  Job(
    this.name,
    this.path,
    this.size,
    this.out, {
    String? key,
    this.hash = '',
    this.note = false,
  }) : id = key ?? token(12);
  final String name, id;
  String path, hash, state = 'Queued';
  final bool out, note;
  final int size;
  int position = 0, ack = 0;
  bool paused = false;
  final timer = Stopwatch();
  int initial = 0;
  double get speed => timer.elapsedMilliseconds == 0
      ? 0
      : (position - initial) * 1000 / timer.elapsedMilliseconds;
  bool get done => [
    'Complete',
    'Canceled',
    'Failed',
    'Interrupted',
    'Declined',
  ].contains(state);
  RandomAccessFile? sink;
}

typedef Dispatch = Future<void> Function(dynamic);

class Transfers {
  Transfers(this.root, this.parts, this.send, this.change, this.record);
  final Directory root, parts;
  final Dispatch send;
  final Action change;
  final void Function(Job) record;
  final List<Job> jobs = [];
  Job? sending, receiving;
  bool busy = false, closed = false, streaming = false;
  final refresh = Stopwatch()..start();
  void notify() {
    if (refresh.elapsedMilliseconds > 120) {
      refresh.reset();
      change();
    }
  }

  void add(List<String> paths) {
    for (final path in paths) {
      final file = File(path);
      if (!file.existsSync()) continue;
      jobs.add(Job(safeName(p.basename(path)), path, file.lengthSync(), true));
    }
    change();
    _next();
  }

  Future<void> text(String value) async {
    if (value.trim().isEmpty || utf8.encode(jsonEncode(value)).length > 48000) {
      throw ArgumentError('Use 48 KB or less per note');
    }
    final j = Job(value, '', utf8.encode(value).length, true, note: true)
      ..state = 'Sending';
    jobs.add(j);
    await send({'type': 'note', 'value': value, 'id': j.id});
    change();
  }

  Future<void> _next() async {
    if (closed || sending != null || busy) return;
    final j = jobs.where((j) => j.out && j.state == 'Queued').firstOrNull;
    if (j == null) return;
    sending = j;
    j.state = 'Checking';
    change();
    try {
      j.hash = await checksum(j.path);
      if (sending != j || closed) return;
      j.state = 'Awaiting approval';
      change();
      await send({
        'type': 'offerFile',
        'id': j.id,
        'name': j.name,
        'size': j.size,
        'hash': j.hash,
      });
    } catch (_) {
      if (sending == j) _finish(j, 'Failed');
    }
  }

  void _finish(Job j, String state) {
    if (j.done) return;
    j.timer.stop();
    j.state = state;
    if (j == sending) sending = null;
    if (j == receiving) receiving = null;
    j.sink?.close();
    j.sink = null;
    if (state == 'Complete') record(j);
    change();
    _next();
  }

  Future<void> accept(Job j) async {
    if (j != receiving || j.state != 'Incoming') return;
    j.state = 'Preparing';
    change();
    try {
      await parts.create(recursive: true);
      final f = File(j.path);
      final sink = await f.open(mode: FileMode.append);
      if (receiving != j) {
        await sink.close();
        return;
      }
      j.sink = sink;
      if (sink.lengthSync() > j.size) sink.truncateSync(0);
      j.position = j.initial = sink.lengthSync();
      j.state = 'Receiving';
      j.timer.start();
      change();
      await send({'type': 'accept', 'id': j.id, 'offset': j.position});
    } catch (_) {
      await cancel(j, failed: true);
    }
  }

  Future<void> pause(Job j) async {
    if (j.done) return;
    j.paused = !j.paused;
    if (j.paused) {
      j.timer.stop();
    } else {
      j.timer.start();
    }
    change();
    await send({'type': 'pause', 'id': j.id, 'value': j.paused});
  }

  Future<void> cancel(Job j, {bool failed = false}) async {
    if (j.done) return;
    final active = j == sending || j == receiving;
    _finish(j, failed ? 'Failed' : 'Canceled');
    if (active) await send({'type': 'cancel', 'id': j.id});
  }

  Future<void> _pump(Job j) async {
    busy = true;
    try {
      final input = await File(j.path).open();
      try {
        await input.setPosition(j.position);
        while (sending == j && !closed && j.position < j.size) {
          if (j.paused || j.position - j.ack >= (streaming ? 32768 : 524288)) {
            await Future<void>.delayed(const Duration(milliseconds: 8));
            continue;
          }
          final buffer = Uint8List(16384);
          buffer.setAll(0, ascii.encode(j.id));
          ByteData.sublistView(buffer).setUint64(16, j.position);
          final n = await input.readInto(
            buffer,
            24,
            24 + (j.size - j.position).clamp(0, 16360),
          );
          if (n <= 0) throw const FileSystemException('File changed');
          if (sending != j || closed) return;
          j.position += n;
          await send(Uint8List.sublistView(buffer, 0, n + 24));
          notify();
        }
        if (j == sending && !closed) {
          j.state = 'Verifying';
          change();
          await send({'type': 'end', 'id': j.id});
        }
      } finally {
        await input.close();
      }
    } catch (_) {
      if (j == sending) await cancel(j, failed: true);
    } finally {
      busy = false;
      _next();
    }
  }

  Future<void> handle(dynamic data) async {
    if (closed) return;
    final r = receiving;
    if (data is Uint8List) {
      if (data.length < 25 || data.length > 16384) {
        throw const FormatException();
      }
      if (r == null || r.id != ascii.decode(data.sublist(0, 16))) return;
      if (r.state != 'Receiving' ||
          r.position != ByteData.sublistView(data).getUint64(16) ||
          r.position + data.length - 24 > r.size) {
        throw const FormatException();
      }
      try {
        await r.sink!.writeFrom(data, 24);
        r.position += data.length - 24;
        if (r.position - r.ack >= 32720 || r.position == r.size) {
          r.ack = r.position;
          await send({'type': 'ack', 'id': r.id, 'offset': r.position});
        }
        notify();
      } catch (_) {
        await cancel(r, failed: true);
      }
      return;
    }
    final m = data as Msg;
    final id = m['id'] as String;
    if (!RegExp(r'^[\w-]{16}$').hasMatch(id)) throw const FormatException();
    final s = sending;
    final j = s?.id == id
        ? s
        : r?.id == id
        ? r
        : null;
    switch (m['type']) {
      case 'note':
        final value = m['value'] as String;
        final note = Job(
          value,
          '',
          utf8.encode(value).length,
          false,
          note: true,
          key: id,
        );
        jobs.add(note);
        _finish(note, 'Complete');
        await send({'type': 'delivered', 'id': id});
      case 'delivered':
        final n = jobs.where((n) => n.id == id && n.note && n.out).firstOrNull;
        if (n != null) _finish(n, 'Complete');
      case 'offerFile':
        final hash = m['hash'] as String, size = m['size'] as int;
        if (!RegExp('^[0-9a-f]{64}\$').hasMatch(hash) ||
            size < 0 ||
            size > 1099511627776) {
          throw const FormatException();
        }
        if (r != null || s?.id == id) {
          await send({'type': 'cancel', 'id': id});
          return;
        }
        final incoming = Job(
          safeName(m['name']),
          p.join(parts.path, '$hash.part'),
          size,
          false,
          key: id,
          hash: hash,
        )..state = 'Incoming';
        jobs.add(incoming);
        receiving = incoming;
        change();
      case 'accept':
        if (s == null || j != s || s.state != 'Awaiting approval') return;
        final start = m['offset'] as int;
        if (start < 0 || start > s.size) throw const FormatException();
        s.position = s.ack = s.initial = start;
        s.state = 'Sending';
        s.timer.start();
        change();
        unawaited(_pump(s));
      case 'ack':
        if (s == null || s != j) return;
        final offset = m['offset'] as int;
        if (offset >= s.ack && offset <= s.position) s.ack = offset;
      case 'pause':
        if (j == null) return;
        j.paused = m['value'] as bool;
        if (j.paused) {
          j.timer.stop();
        } else {
          j.timer.start();
        }
        change();
      case 'cancel':
        if (j != null) {
          _finish(j, j.state == 'Awaiting approval' ? 'Declined' : 'Canceled');
        }
      case 'end':
        if (r == null ||
            r != j ||
            r.state != 'Receiving' ||
            r.position != r.size) {
          return;
        }
        r.state = 'Verifying';
        change();
        try {
          await r.sink!.close();
          r.sink = null;
          final partial = File(r.path);
          if (await checksum(r.path) != r.hash) {
            await partial.delete();
            await cancel(r, failed: true);
            return;
          }
          if (closed || r != receiving) return;
          await root.create(recursive: true);
          final file = File(p.join(root.path, '${token(6)}-${r.name}'));
          await file.create(exclusive: true);
          try {
            await partial.rename(file.path);
          } on FileSystemException {
            await partial.openRead().pipe(file.openWrite());
            await partial.delete();
          }
          r.path = file.path;
          _finish(r, 'Complete');
          await send({'type': 'done', 'id': id});
        } catch (_) {
          await cancel(r, failed: true);
        }
      case 'done':
        if (s != null && j == s && s.state == 'Verifying') {
          _finish(s, 'Complete');
        }
    }
  }

  void disconnect() {
    closed = true;
    for (final j in jobs.where((j) => !j.done)) {
      _finish(j, 'Interrupted');
    }
  }
}
