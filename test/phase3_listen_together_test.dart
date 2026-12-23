import 'dart:convert';
import 'dart:io';

import 'package:beatboss/core/models/models.dart';
import 'package:beatboss/core/services/listen_together_service.dart';
import 'package:beatboss/core/services/mqtt_wss_client.dart';
import 'package:beatboss/core/services/proxy_config.dart';
import 'package:beatboss/core/services/room_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RoomCrypto AES-256-GCM E2EE', () {
    test('generates 6-char unambiguous room codes and opaque topic hashes', () {
      final code = RoomCrypto.generateRoomCode();
      expect(code.length, 6);
      expect(RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$').hasMatch(code), isTrue);

      final topic = RoomCrypto.topicForCode(code);
      expect(topic, startsWith('chepuh/r/'));
      expect(topic.contains(code), isFalse);
      expect(topic, RoomCrypto.topicForCode(code.toLowerCase()));
    });

    test('round-trips JSON and rejects wrong room code', () async {
      final keyA = RoomCrypto.deriveKey('K7M9XP');
      final keyB = RoomCrypto.deriveKey('WRONG1');
      final payload = {'type': 'chat', 'nick': 'Vovan', 'text': 'Привет!'};

      final cipher = await RoomCrypto.encryptJson(payload, keyA);
      expect(cipher.contains('Привет'), isFalse);

      final ok = await RoomCrypto.decryptJson(cipher, keyA);
      expect(ok?['text'], 'Привет!');
      expect(ok?['nick'], 'Vovan');

      final bad = await RoomCrypto.decryptJson(cipher, keyB);
      expect(bad, isNull);
    });
  });

  group('ProxyConfig.isPrivateOrVpnHost', () {
    test('bypasses loopback, RFC1918, Radmin VPN, and Tailscale hosts', () {
      expect(ProxyConfig.isPrivateOrVpnHost('127.0.0.1'), isTrue);
      expect(ProxyConfig.isPrivateOrVpnHost('localhost'), isTrue);
      expect(ProxyConfig.isPrivateOrVpnHost('192.168.1.42'), isTrue);
      expect(ProxyConfig.isPrivateOrVpnHost('10.0.0.5'), isTrue);
      expect(ProxyConfig.isPrivateOrVpnHost('172.16.8.1'), isTrue);
      expect(ProxyConfig.isPrivateOrVpnHost('26.123.45.67'), isTrue); // Radmin VPN
      expect(ProxyConfig.isPrivateOrVpnHost('100.64.10.2'), isTrue); // Tailscale

      expect(ProxyConfig.isPrivateOrVpnHost('broker.emqx.io'), isFalse);
      expect(ProxyConfig.isPrivateOrVpnHost('8.8.8.8'), isFalse);
      expect(ProxyConfig.isPrivateOrVpnHost('172.32.0.1'), isFalse);
    });
  });

  group('MqttWssCodec', () {
    test('encodes CONNECT, SUBSCRIBE, PUBLISH, PINGREQ and decodes PUBLISH', () {
      final conn = MqttWssCodec.encodeConnect('chepuh_test');
      expect(conn[0], 0x10);
      expect(utf8.decode(conn.sublist(4, 8)), 'MQTT');

      final sub = MqttWssCodec.encodeSubscribe('chepuh/r/abc');
      expect(sub[0], 0x82);

      final ping = MqttWssCodec.encodePingReq();
      expect(ping, [0xC0, 0x00]);

      final pub = MqttWssCodec.encodePublish('chepuh/r/abc', '{"ok":true}');
      expect(pub[0], 0x30);
      final len = MqttWssCodec.decodeRemainingLength(pub, 1)!;
      final body = pub.sublist(1 + len.headerBytes);
      final decoded = MqttWssCodec.decodePublish(pub[0], body);
      expect(decoded?.topic, 'chepuh/r/abc');
      expect(decoded?.payload, '{"ok":true}');
    });
  });

  group('ListenTogetherService', () {
    test('rewrites local_file tracks to imported and strips local streamURL', () {
      final local = Track(
        id: 'local_1',
        artist: 'Кино',
        title: 'Группа крови',
        addonId: 'local_file',
        addonTrackId: 'C:/Music/kino.mp3',
        streamURL: 'C:/Music/kino.mp3',
      );
      final sanitized = ListenTogetherService.sanitizeTrackForBroadcast(local);
      expect(sanitized['addonId'], 'imported');
      expect(sanitized.containsKey('streamURL'), isFalse);
      expect(sanitized.containsKey('addonTrackId'), isFalse);
    });

    test('enforces hostOnly / collaborativeQueue / freeForAll permissions', () {
      expect(
        ListenTogetherService.canPeerControl(
          isHost: true,
          mode: RoomPermissionMode.hostOnly,
        ),
        isTrue,
      );
      expect(
        ListenTogetherService.canPeerControl(
          isHost: false,
          mode: RoomPermissionMode.collaborativeQueue,
        ),
        isFalse,
      );
      expect(
        ListenTogetherService.canPeerQueue(
          isHost: false,
          mode: RoomPermissionMode.collaborativeQueue,
        ),
        isTrue,
      );
      expect(
        ListenTogetherService.canPeerControl(
          isHost: false,
          mode: RoomPermissionMode.freeForAll,
        ),
        isTrue,
      );
    });

    test('Direct LAN WebSocket Host <-> Guest syncs chat and reactions E2EE', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = probe.port;
      await probe.close();

      final host = ListenTogetherService();
      final guest = ListenTogetherService();
      try {
        final created = await host.createRoom(
          mode: RoomTransportMode.directLan,
          directPort: freePort,
        );
        expect(created, isTrue);

        final joined = await guest.joinRoom(
          mode: RoomTransportMode.directLan,
          roomCode: host.roomCode,
          directHost: '127.0.0.1',
          directPort: freePort,
        );
        expect(joined, isTrue);

        String? receivedEmoji;
        final sub = host.reactions.listen((ev) => receivedEmoji = ev.emoji);

        await guest.sendChat('Йоу, включай волну!');
        await guest.sendReaction('🔥');
        await Future<void>.delayed(const Duration(milliseconds: 250));

        expect(host.messages.any((m) => m.text == 'Йоу, включай волну!'), isTrue);
        expect(receivedEmoji, '🔥');
        await sub.cancel();
      } finally {
        await guest.leaveRoom();
        await host.leaveRoom();
        guest.dispose();
        host.dispose();
      }
    });
  });
}
