import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Minimal pure-Dart MQTT 3.1.1 packet codec used by [MqttWssClient] and unit tests.
class MqttWssCodec {
  static List<int> encodeRemainingLength(int length) {
    final out = <int>[];
    var x = length;
    do {
      var digit = x % 128;
      x ~/= 128;
      if (x > 0) digit |= 0x80;
      out.add(digit);
    } while (x > 0);
    return out;
  }

  static ({int length, int headerBytes})? decodeRemainingLength(
    List<int> buf,
    int offset,
  ) {
    var multiplier = 1;
    var value = 0;
    var idx = offset;
    while (true) {
      if (idx >= buf.length) return null;
      final byte = buf[idx++];
      value += (byte & 127) * multiplier;
      if ((byte & 128) == 0) break;
      multiplier *= 128;
      if (multiplier > 128 * 128 * 128) return null;
    }
    return (length: value, headerBytes: idx - offset);
  }

  static List<int> _encodeString(String s) {
    final bytes = utf8.encode(s);
    return [(bytes.length >> 8) & 0xFF, bytes.length & 0xFF, ...bytes];
  }

  static Uint8List encodeConnect(String clientId, {int keepAliveSec = 45}) {
    final variable = <int>[
      ..._encodeString('MQTT'),
      4, // Protocol level 3.1.1
      0x02, // Clean Session
      (keepAliveSec >> 8) & 0xFF,
      keepAliveSec & 0xFF,
    ];
    final payload = _encodeString(clientId);
    final body = [...variable, ...payload];
    return Uint8List.fromList([0x10, ...encodeRemainingLength(body.length), ...body]);
  }

  static Uint8List encodeSubscribe(String topic, {int packetId = 1}) {
    final body = <int>[
      (packetId >> 8) & 0xFF,
      packetId & 0xFF,
      ..._encodeString(topic),
      0x00, // QoS 0
    ];
    return Uint8List.fromList([0x82, ...encodeRemainingLength(body.length), ...body]);
  }

  static Uint8List encodePublish(String topic, String payloadText) {
    final topicBytes = _encodeString(topic);
    final msgBytes = utf8.encode(payloadText);
    final body = [...topicBytes, ...msgBytes];
    return Uint8List.fromList([0x30, ...encodeRemainingLength(body.length), ...body]);
  }

  static Uint8List encodePingReq() => Uint8List.fromList(const [0xC0, 0x00]);
  static Uint8List encodeDisconnect() => Uint8List.fromList(const [0xE0, 0x00]);

  /// Decodes a `PUBLISH` frame body into `(topic, payload)` or `null`.
  static ({String topic, String payload})? decodePublish(
    int headerByte,
    List<int> body,
  ) {
    if ((headerByte & 0xF0) != 0x30 || body.length < 2) return null;
    final topicLen = (body[0] << 8) | body[1];
    if (2 + topicLen > body.length) return null;
    final topic = utf8.decode(body.sublist(2, 2 + topicLen), allowMalformed: true);
    final qos = (headerByte >> 1) & 0x03;
    final payloadStart = 2 + topicLen + (qos > 0 ? 2 : 0);
    if (payloadStart > body.length) return null;
    final payload = utf8.decode(body.sublist(payloadStart), allowMalformed: true);
    return (topic: topic, payload: payload);
  }
}

/// Lean MQTT 3.1.1 client over `WebSocket.connect` (`wss://`), which
/// automatically inherits `HttpOverrides.global` SOCKS5/HTTP proxy rules!
class MqttWssClient {
  static const List<String> defaultBrokers = [
    'wss://broker.emqx.io:8084/mqtt',
    'wss://test.mosquitto.org:8081/mqtt',
  ];

  WebSocket? _ws;
  Timer? _pingTimer;
  final List<int> _rxBuf = [];
  bool _closed = false;

  void Function(String topic, String payload)? onMessage;
  void Function()? onDisconnected;

  bool get isConnected => _ws != null && !_closed;

  Future<bool> connect({
    required List<String> brokerUrls,
    required String subscribeTopic,
    Duration timeout = const Duration(seconds: 7),
  }) async {
    _closed = false;
    final clientId =
        'chepuh_${Random.secure().nextInt(0xFFFFFF).toRadixString(16)}';

    for (final rawUrl in brokerUrls) {
      final url = rawUrl.trim();
      if (url.isEmpty) continue;
      try {
        final ws = await WebSocket.connect(
          url,
          protocols: const ['mqtt'],
        ).timeout(timeout);
        if (_closed) {
          await ws.close();
          return false;
        }
        _ws = ws;
        _rxBuf.clear();
        final connAck = Completer<bool>();
        ws.listen(
          (event) {
            if (event is List<int>) {
              _onBytes(event, connAck);
            }
          },
          onDone: () {
            if (!connAck.isCompleted) connAck.complete(false);
            _handleDrop();
          },
          onError: (_) {
            if (!connAck.isCompleted) connAck.complete(false);
            _handleDrop();
          },
          cancelOnError: true,
        );

        ws.add(MqttWssCodec.encodeConnect(clientId));
        final ok = await connAck.future.timeout(timeout, onTimeout: () => false);
        if (!ok) {
          await _closeSocketOnly();
          continue;
        }

        ws.add(MqttWssCodec.encodeSubscribe(subscribeTopic));
        _pingTimer?.cancel();
        _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
          try {
            _ws?.add(MqttWssCodec.encodePingReq());
          } catch (_) {}
        });
        return true;
      } catch (_) {
        await _closeSocketOnly();
      }
    }
    return false;
  }

  void _onBytes(List<int> chunk, Completer<bool> connAck) {
    _rxBuf.addAll(chunk);
    while (_rxBuf.length >= 2) {
      final header = _rxBuf[0];
      final decoded = MqttWssCodec.decodeRemainingLength(_rxBuf, 1);
      if (decoded == null) return;
      final packetTotal = 1 + decoded.headerBytes + decoded.length;
      if (_rxBuf.length < packetTotal) return;
      final body = _rxBuf.sublist(1 + decoded.headerBytes, packetTotal);
      _rxBuf.removeRange(0, packetTotal);

      final type = (header & 0xF0) >> 4;
      if (type == 2) {
        // CONNACK
        final ok = body.length >= 2 && body[1] == 0;
        if (!connAck.isCompleted) connAck.complete(ok);
      } else if (type == 3) {
        // PUBLISH
        final pub = MqttWssCodec.decodePublish(header, body);
        if (pub != null) onMessage?.call(pub.topic, pub.payload);
      }
    }
  }

  void publish(String topic, String payload) {
    final ws = _ws;
    if (ws == null || _closed) return;
    try {
      ws.add(MqttWssCodec.encodePublish(topic, payload));
    } catch (_) {}
  }

  Future<void> _closeSocketOnly() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    final ws = _ws;
    _ws = null;
    if (ws != null) {
      try {
        await ws.close();
      } catch (_) {}
    }
  }

  void _handleDrop() {
    _pingTimer?.cancel();
    _pingTimer = null;
    final wasOpen = _ws != null;
    _ws = null;
    if (wasOpen && !_closed) {
      onDisconnected?.call();
    }
  }

  Future<void> disconnect() async {
    _closed = true;
    final ws = _ws;
    if (ws != null) {
      try {
        ws.add(MqttWssCodec.encodeDisconnect());
      } catch (_) {}
    }
    await _closeSocketOnly();
  }
}
