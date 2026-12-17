import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:nsd/nsd.dart' as nsd;

typedef Msg = Map<String, dynamic>;
typedef Action = void Function();
String token([int n = 24]) {
  final rng = Random.secure();
  return base64Url.encode(List.generate(n, (_) => rng.nextInt(256)));
}

String digest(String value) => sha256.convert(utf8.encode(value)).toString();
String pairingNumber(String host, String client) =>
    (int.parse(digest('$host|$client').substring(0, 12), radix: 16) % 1000000)
        .toString()
        .padLeft(6, '0');
bool privateIp(String address) {
  final ip = InternetAddress.tryParse(address);
  if (ip == null || ip.type != InternetAddressType.IPv4) return false;
  final b = ip.rawAddress;
  return b[0] == 10 ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 169 && b[1] == 254);
}

class Nearby {
  static const type = '_flylink._tcp';
  HttpServer? server;
  nsd.Discovery? discovery;
  nsd.Registration? registration;
  List<String> ips = [];
  int get port => server?.port ?? 0;
  List<nsd.Service> get devices =>
      discovery?.services
          .where((s) => s.addresses?.any((a) => privateIp(a.address)) ?? false)
          .toList() ??
      [];
  Future<void> start(
    String name,
    Action update,
    void Function(WebSocket) accept,
  ) async {
    if (Platform.isWindows) {
      ips = (await NetworkInterface.list(type: InternetAddressType.IPv4))
          .expand((n) => n.addresses)
          .map((a) => a.address)
          .where(privateIp)
          .toList();
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      server!.listen((req) async {
        try {
          if (!privateIp(req.connectionInfo?.remoteAddress.address ?? '') ||
              req.uri.path != '/pair' ||
              req.headers.value('origin') != null ||
              !WebSocketTransformer.isUpgradeRequest(req)) {
            req.response.statusCode = 403;
            await req.response.close();
            return;
          }
          accept(await WebSocketTransformer.upgrade(req));
        } catch (_) {
          req.response.close();
        }
      });
      update();
      registration = await nsd.register(
        nsd.Service(name: name, type: type, port: port),
      );
    } else {
      discovery = await nsd.startDiscovery(
        type,
        ipLookupType: nsd.IpLookupType.v4,
      );
      discovery!.addListener(update);
      update();
    }
  }

  Future<void> close() async {
    final s = server;
    final r = registration;
    final d = discovery;
    server = null;
    registration = null;
    discovery = null;
    await s?.close(force: true);
    if (r != null) await nsd.unregister(r);
    if (d != null) await nsd.stopDiscovery(d);
  }
}

class Link {
  Link(
    this.name,
    this.host,
    this.remote,
    this.update,
    this.onEnd,
    this.receive,
    this.media,
    this.identity,
    this.lookup,
    this.remember,
  );
  final String identity;
  final Future<String?> Function(String) lookup;
  final Future<void> Function(String, String, String) remember;
  String _peerId = '', _transcript = '';
  String? _known;
  bool _saved = false, _checked = false;
  String _proof(bool fromHost) => Hmac(
    sha256,
    utf8.encode(_known!),
  ).convert(utf8.encode('flylink/1|$fromHost|$_transcript')).toString();
  Future<void> _save() async {
    if (!ready || _saved) return;
    _saved = true;
    await remember(_peerId, peer, digest('flylink/remember|$_transcript'));
  }

  final String name;
  final bool host, remote;
  final Action update;
  final void Function(String) onEnd;
  final Future<void> Function(dynamic) receive;
  final void Function(Uint8List) media;
  RTCPeerConnection? _pc;
  WebSocket? _ws;
  RTCDataChannel? _data, _live, _audio;
  final _early = <RTCIceCandidate>[];
  bool _sdp = false,
      closed = false,
      opened = false,
      approved = false,
      _other = false;
  String room = '',
      peer = '',
      sas = '',
      _commit = '',
      _local = '',
      _theirs = '';
  final _nonce = token();
  Timer? _timeout;
  String get status => ready
      ? 'Connected'
      : sas.isNotEmpty
      ? (approved ? 'Waiting for approval' : 'Verify devices')
      : room.isNotEmpty
      ? 'Waiting for device'
      : 'Connecting';
  bool get ready => !closed && approved && _other && sas.isNotEmpty;
  void _signal(Msg m) => _ws?.add(jsonEncode(m));
  Future<void> connect(WebSocket ws, {String? code}) async {
    if (closed) {
      await ws.close();
      return;
    }
    _ws = ws;
    _timeout = Timer(
      Duration(seconds: remote && host ? 300 : 65),
      () => end('Pairing expired. Try again.'),
    );
    if (remote) {
      _signal(host ? {'type': 'create'} : {'type': 'join', 'code': code});
    }
    try {
      if (!remote) await _initialize([]);
      await for (final frame in ws) {
        if (closed || opened) break;
        if (frame is! String || frame.length > 65536) {
          throw const FormatException();
        }
        final m = jsonDecode(frame) as Msg;
        switch (m['type']) {
          case 'room':
            room = m['code'];
            update();
          case 'ready':
            if (remote && _pc == null) await _initialize(m['ice']);
          case 'offer':
          case 'answer':
            if (_sdp || (host != (m['type'] == 'answer'))) {
              throw const FormatException();
            }
            await _pc!.setRemoteDescription(
              RTCSessionDescription(m['sdp'], m['type']),
            );
            _theirs = _fingerprint(m['sdp']);
            _sdp = true;
            if (!host) await _describe(await _pc!.createAnswer(_options));
            for (final ice in _early) {
              await _pc!.addCandidate(ice);
            }
            _early.clear();
          case 'candidate':
            final ice = RTCIceCandidate(
              m['candidate'],
              m['sdpMid'],
              m['sdpMLineIndex'],
            );
            if (_sdp) {
              await _pc!.addCandidate(ice);
            } else if (_early.length < 128) {
              _early.add(ice);
            }
        }
      }
      if (!opened && !closed) end('Pairing ended. Check the code and network.');
    } catch (e) {
      if (!opened) end('Could not pair. Check the connection and try again.');
    }
  }

  String _fingerprint(String sdp) =>
      RegExp(r'a=fingerprint:sha-256 ([a-fA-F0-9:]+)')
          .firstMatch(sdp)!
          .group(1)!
          .toUpperCase();
  static const _options = {
    'offerToReceiveAudio': false,
    'offerToReceiveVideo': false,
  };
  Future<void> _describe(RTCSessionDescription d) async {
    _local = _fingerprint(d.sdp!);
    await _pc!.setLocalDescription(d);
    _signal(d.toMap());
  }

  Future<void> _initialize(List<dynamic> ice) async {
    final pc = await createPeerConnection({
      'iceServers': ice,
      'sdpSemantics': 'unified-plan',
    });
    if (closed) {
      await pc.dispose();
      return;
    }
    _pc = pc;
    pc.onIceCandidate = (c) {
      if (!closed && !opened && c.candidate != null) {
        _signal({'type': 'candidate', ...c.toMap()});
      }
    };
    pc.onConnectionState = (s) {
      if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        end('Connection lost');
      }
    };
    pc.onDataChannel = _bind;
    if (host) {
      _bind(await pc.createDataChannel('flylink/1', RTCDataChannelInit()));
      if (!remote) {
        _bind(await pc.createDataChannel('live', RTCDataChannelInit()));
        _bind(
          await pc.createDataChannel(
            'audio',
            RTCDataChannelInit()
              ..ordered = true
              ..maxRetransmits = 0,
          ),
        );
      }
      await _describe(await pc.createOffer(_options));
    }
  }

  @visibleForTesting
  void attachTestChannel(RTCDataChannel channel, String local, String remote) {
    _local = local;
    _theirs = remote;
    _bind(channel);
  }

  void _bind(RTCDataChannel dc) {
    if (dc.label == 'live' && !remote && _live == null) {
      _live = dc;
      dc.onMessage = (m) {
        if (ready && m.isBinary) media(m.binary);
      };
      return;
    }
    if (dc.label == 'audio' && !remote && _audio == null) {
      _audio = dc;
      dc.onMessage = (m) {
        if (ready && m.isBinary) media(m.binary);
      };
      return;
    }
    if (dc.label != 'flylink/1' || _data != null) {
      end('Unexpected channel');
      return;
    }
    _data = dc;
    Future<void> chain = Future.value();
    dc.onMessage = (m) {
      chain = chain
          .then((_) async {
            if (closed) return;
            if (m.isBinary) {
              if (!ready) throw const FormatException();
              await receive(m.binary);
              return;
            }
            if (m.text.length > 65536) throw const FormatException();
            final body = jsonDecode(m.text) as Msg;
            switch (body['type']) {
              case 'hello':
                if (_commit.isNotEmpty ||
                    body['remote'] != remote ||
                    body['host'] == host) {
                  throw const FormatException();
                }
                _commit = body['commit'];
                _peerId = body['identity'] as String;
                if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(_peerId) ||
                    _peerId == identity) {
                  throw const FormatException();
                }
                if (_commit.length != 64) throw const FormatException();
                peer = (body['name'] as String)
                    .replaceAll(RegExp(r'[\x00-\x1F]'), ' ')
                    .trim();
                if (peer.isEmpty || peer.length > 64) {
                  throw const FormatException();
                }
                await _write({'type': 'reveal', 'nonce': _nonce});
              case 'reveal':
                final nonce = body['nonce'] as String;
                if (sas.isNotEmpty || _commit != digest('$_theirs|$nonce')) {
                  throw const FormatException();
                }
                final own = '$_local|$_nonce|$identity',
                    other = '$_theirs|$nonce|$_peerId';
                _transcript = host ? '$own|$other' : '$other|$own';
                _known = await lookup(_peerId);
                await _write({
                  'type': 'proof',
                  'mac': _known == null ? '' : _proof(host),
                });
                sas = host
                    ? pairingNumber(own, other)
                    : pairingNumber(other, own);
                room = '';
                update();
              case 'proof':
                if (sas.isEmpty || _checked) throw const FormatException();
                _checked = true;
                if (_known != null && body['mac'] == _proof(!host)) {
                  await approve();
                }
              case 'approved':
                if (!_checked || _other) throw const FormatException();
                _other = true;
                if (ready) _timeout?.cancel();
                await _save();
                update();
              default:
                if (!ready) throw const FormatException();
                await receive(body);
            }
          })
          .catchError((Object e) {
            end('Transfer interrupted. Reconnect and retry.');
          });
    };
    void state(RTCDataChannelState s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen && !opened) {
        opened = true;
        _timeout?.cancel();
        _timeout = Timer(
          const Duration(minutes: 2),
          () => end('Approval expired'),
        );
        _write({
          'type': 'hello',
          'commit': digest('$_local|$_nonce'),
          'name': name,
          'identity': identity,
          'host': host,
          'remote': remote,
        });
        // Both devices have their own DTLS session; signaling is no longer needed.
        if (_ws != null) {
          Future.delayed(const Duration(seconds: 4), () => _ws?.close());
        }
      } else if (s == RTCDataChannelState.RTCDataChannelClosed) {
        end('Device disconnected');
      }
    }

    dc.onDataChannelState = state;
    if (dc.state != null) state(dc.state!);
  }

  Future<void> approve() async {
    if (closed || sas.isEmpty || approved) return;
    approved = true;
    await _write({'type': 'approved'});
    if (ready) _timeout?.cancel();
    await _save();
    update();
  }

  Future<void> _write(dynamic msg) async {
    if (closed || _data == null) throw StateError('Disconnected');
    await _data!.send(
      msg is Uint8List
          ? RTCDataChannelMessage.fromBinary(msg)
          : RTCDataChannelMessage(jsonEncode(msg)),
    );
  }

  Future<void> send(dynamic msg) async {
    if (!ready) throw StateError('Pair first');
    await _write(msg);
  }

  Future<void> live(Uint8List bytes, {bool audio = false}) async {
    if (!ready || remote) return;
    final channel =
        audio && _audio?.state == RTCDataChannelState.RTCDataChannelOpen
        ? _audio
        : _live;
    if (channel?.state == RTCDataChannelState.RTCDataChannelOpen) {
      await channel!.send(RTCDataChannelMessage.fromBinary(bytes));
    }
  }

  void end([String reason = '']) {
    if (closed) return;
    closed = true;
    _timeout?.cancel();
    _ws?.close();
    _audio?.close();
    _live?.close();
    _data?.close();
    _pc?.close();
    _pc?.dispose();
    onEnd(reason);
  }
}
