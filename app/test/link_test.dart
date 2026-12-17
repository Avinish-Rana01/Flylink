import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flylink/link.dart';

class Pipe extends Fake implements RTCDataChannel {
  Pipe([this.channelLabel = 'flylink/1']);
  final String channelLabel;
  late Pipe other;
  @override
  String get label => channelLabel;
  @override
  RTCDataChannelState get state => RTCDataChannelState.RTCDataChannelOpen;
  @override
  Function(RTCDataChannelMessage)? onMessage;
  @override
  Function(RTCDataChannelState)? onDataChannelState;
  @override
  Future<void> send(RTCDataChannelMessage m) async {
    scheduleMicrotask(() => other.onMessage!(m));
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('Nearby.close is idempotent before start', () async {
    final nearby = Nearby();
    await nearby.close();
    await nearby.close();
  });

  test(
    'pairing requires two approvals and a fresh proof on reconnect',
    () async {
      final ids = [token(), token()];
      final secrets = <String, String>{};
      final received = <dynamic>[];
      final mediaPackets = <Uint8List>[];
      Link session(int i) => Link(
        'Peer $i',
        i == 0,
        false,
        () {},
        (_) {},
        (v) async {
          received.add(v);
        },
        mediaPackets.add,
        ids[i],
        (id) async => secrets[id],
        (id, name, key) async {
          secrets[id] = key;
        },
      );
      Future<(Link, Link)> pair() async {
        final a = session(0), b = session(1);
        addTearDown(a.end);
        addTearDown(b.end);
        final x = Pipe(), y = Pipe();
        x.other = y;
        y.other = x;
        a.attachTestChannel(x, 'AB', 'CD');
        b.attachTestChannel(y, 'CD', 'AB');
        final ax = Pipe('audio'), ay = Pipe('audio');
        ax.other = ay;
        ay.other = ax;
        a.attachTestChannel(ax, 'AB', 'CD');
        b.attachTestChannel(ay, 'CD', 'AB');
        await Future<void>.delayed(Duration.zero);
        expect(a.sas, isNotEmpty);
        expect(a.sas, b.sas);
        return (a, b);
      }

      final (a, b) = await pair();
      expect(a.ready, isFalse);
      await b.live(Uint8List.fromList([1, 0, 2]), audio: true);
      await Future<void>.delayed(Duration.zero);
      expect(mediaPackets, isEmpty);
      await a.approve();
      await expectLater(a.send({'type': 'note'}), throwsStateError);
      await b.approve();
      await Future<void>.delayed(Duration.zero);
      expect(a.ready && b.ready, isTrue);
      await b.live(Uint8List.fromList([1, 9, 8, 7]), audio: true);
      await Future<void>.delayed(Duration.zero);
      expect(mediaPackets.single, Uint8List.fromList([1, 9, 8, 7]));
      await a.send({'type': 'note'});
      await Future<void>.delayed(Duration.zero);
      expect(received.single['type'], 'note');
      expect(secrets.length, 2);
      final (c, d) = await pair();
      expect(c.ready && d.ready, isTrue);
      secrets.remove(ids.first);
      final (e, f) = await pair();
      expect(e.ready || f.ready, isFalse);
    },
  );
}
