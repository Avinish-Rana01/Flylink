import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'link.dart';

typedef _NativeAudio = Int32 Function(Pointer<Uint8>, Int32, Int32);
typedef _Audio = int Function(Pointer<Uint8>, int, int);

class Media {
  Media(this.update, this.message, this.link);
  final Action update;
  final void Function(String) message;
  final Link? Function() link;
  static const bridge = MethodChannel('flylink/media');
  String mode = 'audio';
  bool active = false, starting = false, wired = false;
  int resolution = 720, fps = 30, buffer = 20;
  double peak = 0;
  int frames = 0, rate = 0, packets = 0;
  final watch = Stopwatch();
  Process? _usb, _video;
  Timer? _tick;
  _Audio? _play;
  final _memory = calloc<Uint8>(16384);
  int _queued = 0;
  Future<void> _videoTail = Future.value();
  int _epoch = 0;

  String get elapsed =>
      '${(watch.elapsed.inSeconds ~/ 60).toString().padLeft(2, '0')}:${(watch.elapsed.inSeconds % 60).toString().padLeft(2, '0')}';
  void _begin() {
    active = true;
    starting = false;
    peak = 0;
    frames = 0;
    packets = 0;
    rate = 0;
    watch
      ..reset()
      ..start();
    _tick = Timer.periodic(const Duration(milliseconds: 200), (t) {
      if (t.tick % 5 == 0) {
        rate = frames;
        frames = 0;
      }
      peak *= .72;
      update();
    });
    update();
  }

  Future<String?> setup(
    void Function(String) text,
    void Function(List<String>) files,
  ) async {
    if (!Platform.isAndroid) return null;
    bridge.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'started':
          if (link()?.ready != true || !starting) {
            await bridge.invokeMethod('stop');
            return;
          }
          await link()!.send({'type': 'start', 'mode': mode, 'buffer': buffer});
          _begin();
        case 'ended':
          if (active || starting) stop(native: false);
          if (call.arguments != '') message(call.arguments);
        case 'pcm':
        case 'avc':
          if (active) await _packet(call.arguments, call.method == 'pcm');
        case 'text':
          text(call.arguments);
        case 'files':
          files(List<String>.from(call.arguments));
        case 'error':
          message(call.arguments);
      }
    });
    return bridge.invokeMethod<String>('shared');
  }

  String tool(String name) {
    final paths = [
      p.join(p.dirname(Platform.resolvedExecutable), 'tools'),
      ...(Platform.environment['PATH'] ?? '').split(';'),
    ];
    for (final folder in paths) {
      if (!p.isAbsolute(folder)) continue;
      final f = File(p.join(folder, '$name.exe'));
      if (f.existsSync()) return f.path;
    }
    throw StateError('Install $name on PATH or in the Flylink tools folder.');
  }

  Future<void> start({bool usb = false}) async {
    if (active || starting) return;
    starting = true;
    wired = usb;
    update();
    try {
      if (usb) {
        final process = await Process.start(tool('scrcpy'), [
          '--select-usb',
          '--no-control',
          '--window-title=Flylink • USB',
          if (mode == 'audio') '--no-video',
          if (mode == 'video') '--no-audio',
          if (mode != 'video') ...[
            '--require-audio',
            '--audio-buffer=$buffer',
            '--audio-codec=opus',
          ],
          if (mode != 'audio') ...[
            '--max-fps=$fps',
            '--max-size=${resolution == 1080 ? 1920 : 1280}',
          ],
        ]);
        process.stdout.drain<void>();
        process.stderr.drain<void>();
        if (!starting) {
          process.kill();
          return;
        }
        _usb = process;
        _begin();
        process.exitCode.then((code) {
          if (_usb == process) {
            stop();
            if (code != 0) {
              message(
                'USB unavailable. Check scrcpy, USB debugging and computer authorization.',
              );
            }
          }
        });
      } else {
        if (!Platform.isAndroid || link()?.ready != true || link()!.remote) {
          throw StateError('Pair over Wi-Fi first.');
        }
        await bridge.invokeMethod('start', {
          'mode': mode,
          'resolution': resolution,
          'fps': fps,
        });
      }
    } catch (e) {
      starting = false;
      wired = false;
      message(e.toString());
      update();
    }
  }

  Future<void> incoming(Msg m) async {
    if (wired || link()?.remote != false) return;
    if (m['type'] == 'stop') {
      stop(notify: false);
      return;
    }
    if (!Platform.isWindows ||
        active ||
        !['audio', 'video', 'both'].contains(m['mode'])) {
      return;
    }
    mode = m['mode'];
    buffer = (m['buffer'] as int).clamp(10, 100);
    _begin();
    if (mode != 'audio') {
      try {
        final player = await Process.start(tool('ffplay'), [
          '-loglevel',
          'error',
          '-flags',
          'low_delay',
          '-framedrop',
          '-analyzeduration',
          '0',
          '-probesize',
          '32',
          '-window_title',
          'Flylink • Screen',
          '-f',
          'h264',
          '-i',
          'pipe:0',
        ]);
        if (!active) {
          player.kill();
          return;
        }
        _video = player;
        player.stdout.drain<void>();
        player.stderr.drain<void>();
        player.stdin.done.catchError((Object _) {});
        player.exitCode.then((_) {
          if (_video == player) stop();
        });
      } catch (e) {
        stop();
        message(e.toString());
      }
    }
  }

  void _meter(Uint8List bytes) {
    final samples = ByteData.sublistView(bytes);
    for (int i = 0; i + 1 < bytes.length; i += 16) {
      peak = max(peak, samples.getInt16(i, Endian.little).abs() / 32768);
    }
    packets++;
  }

  Future<void> _packet(Uint8List data, bool audio) async {
    if (audio) {
      _meter(data);
    } else {
      frames++;
    }
    if (_queued > 8 || link() == null) return;
    final session = _epoch;
    _queued++;
    try {
      Future<void> transmit() async {
        for (
          int i = 0;
          i < data.length && active && session == _epoch;
          i += 16000
        ) {
          final n = min(16000, data.length - i);
          final b = Uint8List(n + 1)..[0] = audio ? 1 : 2;
          b.setRange(1, n + 1, data, i);
          await link()?.live(b, audio: audio);
        }
      }

      if (audio) {
        await transmit();
      } else {
        // Keep fragments of successive H.264 access units contiguous.
        _videoTail = _videoTail.then((_) => transmit());
        await _videoTail;
      }
    } catch (_) {
      stop();
    } finally {
      _queued--;
    }
  }

  void receive(Uint8List data) {
    if (!active ||
        wired ||
        !Platform.isWindows ||
        data.length < 2 ||
        data.length > 16001) {
      return;
    }
    final bytes = Uint8List.sublistView(data, 1);
    if (data.first == 1 && mode != 'video') {
      _meter(bytes);
      _play ??= DynamicLibrary.executable()
          .lookupFunction<_NativeAudio, _Audio>('FlylinkAudio');
      _memory.asTypedList(bytes.length).setAll(0, bytes);
      if (_play!(_memory, bytes.length, buffer) < 0) {
        stop();
        message('Check the Windows playback device.');
      }
    } else if (data.first == 2 && mode != 'audio' && _video != null) {
      if (bytes.length >= 4 &&
          bytes[0] == 0 &&
          bytes[1] == 0 &&
          (bytes[2] == 1 || bytes[3] == 1)) {
        frames++;
      }
      try {
        _video!.stdin.add(bytes);
      } catch (_) {
        stop();
      }
    }
  }

  void stop({bool native = true, bool notify = true}) {
    if (!active && !starting) return;
    if (!wired && notify && link()?.ready == true) {
      link()?.send({'type': 'stop'});
    }
    _epoch++;
    _videoTail = Future.value();
    active = false;
    starting = false;
    wired = false;
    if (native && Platform.isAndroid) bridge.invokeMethod('stop');
    _tick?.cancel();
    watch.stop();
    _usb?.kill();
    _usb = null;
    _video?.kill();
    _video = null;
    _play?.call(nullptr, 0, 0);
    peak = 0;
    update();
  }

  void dispose() {
    stop();
    calloc.free(_memory);
  }
}
