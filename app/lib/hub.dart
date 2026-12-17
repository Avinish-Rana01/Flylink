import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import 'link.dart';
import 'media.dart';
import 'transfer.dart';

final messenger = GlobalKey<ScaffoldMessengerState>();

class Hub extends ChangeNotifier {
  final vault = const FlutterSecureStorage();
  String identity = token();
  Map<String, String> remembered = {};
  Future<String?> lookup(String id) async {
    if (!remembered.containsKey(id)) return null;
    try {
      return await vault.read(key: 'pair_$id');
    } catch (_) {
      return null;
    }
  }

  Future<void> remember(String id, String label, String key) async {
    try {
      await vault.write(key: 'pair_$id', value: key);
      db!.execute('INSERT OR REPLACE INTO devices VALUES (?,?)', [id, label]);
      remembered[id] = label;
    } catch (_) {
      info('Device storage unavailable. Verify again next time.');
    }
  }

  Future<void> forget(String id) async {
    disconnect();
    db?.execute('DELETE FROM devices WHERE id=?', [id]);
    remembered.remove(id);
    changed();
    try {
      await vault.delete(key: 'pair_$id');
    } catch (_) {
      info('Device removed. Secure storage is unavailable.');
    }
  }

  final nearby = Nearby();
  late final Media media = Media(changed, info, () => link);
  late final Directory root, parts;
  SharedPreferences? prefs;
  Database? db;
  ThemeMode theme = ThemeMode.light;
  List<Msg> history = [];
  final editor = TextEditingController();
  List<String> staged = [];
  bool get computer => Platform.isWindows;
  String name = Platform.isWindows ? Platform.localHostname : 'Android phone';
  String service = const String.fromEnvironment('SIGNAL_URL');
  String issue = '';
  int page = 0;
  bool pairing = false, online = false, loading = true;
  Link? link;
  Transfers? queue;
  bool get ready => link?.ready ?? false;
  final jobs = <Job>[];
  String get peer => link?.peer ?? '';
  String get route => link?.remote == true ? 'Internet' : 'Local Wi-Fi';
  void info(String message) {
    final m = messenger.currentState;
    m?.clearSnackBars();
    m?.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> initialize() async {
    try {
      prefs = await SharedPreferences.getInstance();
      identity = prefs!.getString('identity') ?? identity;
      await prefs!.setString('identity', identity);
      theme = ThemeMode.values.byName(prefs!.getString('theme') ?? 'light');
      service = prefs!.getString('server') ?? service;
      final base = await getApplicationSupportDirectory();
      parts = Directory(p.join(base.path, 'pending'));
      final target = computer
          ? await getDownloadsDirectory()
          : await getApplicationDocumentsDirectory();
      root = Directory(p.join((target ?? base).path, 'Flylink'));
      db = sqlite3.open(p.join(base.path, 'flylink.db'));
      db!.execute(
        'CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, name TEXT)',
      );
      for (final row in db!.select('SELECT * FROM devices')) {
        remembered[row['id'] as String] = row['name'] as String;
      }
      db!.execute(
        'CREATE TABLE IF NOT EXISTS activity (stamp INTEGER, peer TEXT, sending INTEGER, title TEXT, bytes INTEGER, path TEXT)',
      );
      refreshHistory();
      name =
          await media.setup((text) {
            editor.text = text;
            go(1);
          }, stage) ??
          name;
      name = name.trim().isEmpty
          ? 'My device'
          : String.fromCharCodes(name.trim().runes.take(30));
      loading = false;
      await discover();
    } catch (e) {
      issue = 'Startup failed. $e';
      loading = false;
      changed();
    }
  }

  void refreshHistory() {
    history =
        db
            ?.select('SELECT * FROM activity ORDER BY rowid DESC LIMIT 100')
            .map((r) => Map<String, dynamic>.from(r))
            .toList() ??
        [];
  }

  void clear() {
    db?.execute('DELETE FROM activity');
    refreshHistory();
    all.removeWhere((j) => j.done);
    changed();
  }

  void _record(Job j) {
    db?.execute('INSERT INTO activity VALUES (?,?,?,?,?,?)', [
      DateTime.now().millisecondsSinceEpoch,
      peer,
      j.out ? 1 : 0,
      j.note ? 'Text snippet' : j.name,
      j.size,
      j.note || j.out ? '' : j.path,
    ]);
    db?.execute(
      'DELETE FROM activity WHERE rowid NOT IN (SELECT rowid FROM activity ORDER BY rowid DESC LIMIT 100)',
    );
    refreshHistory();
    if (!j.out) {
      info(
        j.note
            ? 'Text received. Open Transfer to copy it.'
            : 'Received ${j.name}',
      );
    }
  }

  void changed() {
    if (queue != null) queue!.streaming = media.active;
    if (ready && pairing) {
      pairing = false;
      online = false;
    }
    notifyListeners();
  }

  void go(int to) {
    page = to;
    if (link == null || ready) pairing = false;
    changed();
  }

  void pair() {
    pairing = true;
    online = false;
    changed();
  }

  Future<void> discover() async {
    issue = '';
    changed();
    try {
      await nearby.start(name, changed, (ws) {
        if (link != null || media.active) {
          ws.close();
          return;
        }
        _attach(ws, true, false);
      });
    } catch (_) {
      issue = 'Discovery unavailable. Check local network permissions or scan the PC code.';
    }
    changed();
  }

  Future<void> retryDiscovery() async {
    try {
      await nearby.close();
    } catch (_) {}
    await discover();
  }

  void saveServer(String input) {
    final uri = Uri.tryParse(input.trim());
    if (input.trim().isNotEmpty &&
        (uri == null ||
            uri.scheme != 'wss' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty)) {
      info('Use a secure wss:// address ending in /pair.');
      return;
    }
    service = input.trim();
    prefs?.setString('server', service);
    info('Pairing service saved');
    changed();
  }

  void toggle(bool dark) {
    theme = dark ? ThemeMode.dark : ThemeMode.light;
    prefs?.setString('theme', theme.name);
    changed();
  }

  void _attach(WebSocket ws, bool host, bool remote, {String? code}) {
    if (link != null) {
      ws.close();
      return;
    }
    pairing = true;
    online = remote;
    late final Link session;
    session = Link(
      name,
      host,
      remote,
      changed,
      (why) {
        if (link != session) return;
        if (!media.wired) media.stop(notify: false);
        queue?.disconnect();
        if (queue != null) {
          jobs
            ..clear()
            ..addAll(queue!.jobs);
        }
        queue = null;
        link = null;
        pairing = false;
        online = false;
        if (why.isNotEmpty) info(why);
        changed();
      },
      (value) async {
        if (link != session) return;
        if (value is Msg && ['start', 'stop'].contains(value['type'])) {
          if (value['type'] == 'start' && !remote) page = 2;
          await media.incoming(value);
          return;
        }
        if (value is Msg && value['type'] == 'offerFile') page = 1;
        await queue!.handle(value);
      },
      media.receive,
      identity,
      lookup,
      remember,
    );
    link = session;
    queue = Transfers(root, parts, session.send, changed, _record)
      ..jobs.addAll(jobs);
    session.connect(ws, code: code);
    changed();
  }

  bool connecting = false;
  Future<void> connect({String? address, int? port, String? code}) async {
    if (connecting || link != null || db == null) return;
    final remote = address == null;
    if (remote && service.isEmpty) {
      go(4);
      info('Set the pairing server address first.');
      return;
    }
    if (remote && code != null && !RegExp(r'^\d{6}$').hasMatch(code)) {
      info('Enter the six digits shown on the other device.');
      return;
    }
    if (!remote &&
        (!privateIp(address) || port == null || port < 1024 || port > 65535)) {
      info('Invalid local address');
      return;
    }
    connecting = true;
    changed();
    try {
      final ws = await WebSocket.connect(
        remote ? service : 'ws://$address:$port/pair',
      ).timeout(const Duration(seconds: 10));
      _attach(ws, remote && code == null, remote, code: code);
    } catch (_) {
      info('Connection failed. Check the address and network.');
    } finally {
      connecting = false;
      changed();
    }
  }

  void scan(String text) {
    final uri = Uri.tryParse(text);
    if (uri != null && uri.scheme == 'flylink') {
      if (uri.host == 'join' && uri.queryParameters['code'] != null) {
        connect(code: uri.queryParameters['code']);
        return;
      }
      if (uri.host == 'lan' && uri.queryParameters['ip'] != null) {
        connect(
          address: uri.queryParameters['ip'],
          port: int.tryParse(uri.queryParameters['port'] ?? ''),
        );
        return;
      }
    }
    info('Scan a Flylink pairing code.');
  }

  void disconnect() {
    link?.end();
    pairing = false;
    online = false;
    changed();
  }

  List<Job> get all => queue?.jobs ?? jobs;
  void stage(List<String> paths) {
    staged.addAll(paths);
    go(1);
  }

  Future<void> pick() async {
    try {
      stage((await openFiles()).map((e) => e.path).toList());
    } catch (_) {
      info('Unable to open file picker.');
    }
  }

  void sendFiles() {
    if (!ready) {
      pair();
      return;
    }
    queue!.add(staged);
    staged = [];
    go(1);
  }

  Future<void> sendNote() async {
    if (!ready) {
      pair();
      return;
    }
    if (editor.text.trim().isEmpty) {
      info('Enter a note or link first.');
      return;
    }
    try {
      await queue!.text(editor.text);
      editor.clear();
      info('Sent to $peer');
    } catch (e) {
      info(e.toString());
    }
  }

  @override
  void dispose() {
    link?.end();
    nearby.close();
    editor.dispose();
    media.dispose();
    db?.close();
    super.dispose();
  }
}
