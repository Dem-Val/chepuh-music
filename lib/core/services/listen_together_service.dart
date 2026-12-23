import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'audio_player_service.dart';
import 'mqtt_wss_client.dart';
import 'room_crypto.dart';
import 'settings_service.dart';

enum RoomTransportMode { internet, directLan }

enum RoomPermissionMode { hostOnly, collaborativeQueue, freeForAll }

class RoomMember {
  final String peerId;
  final String nickname;
  final bool isHost;
  final DateTime lastSeen;

  const RoomMember({
    required this.peerId,
    required this.nickname,
    required this.isHost,
    required this.lastSeen,
  });

  RoomMember copyWith({String? nickname, bool? isHost, DateTime? lastSeen}) =>
      RoomMember(
        peerId: peerId,
        nickname: nickname ?? this.nickname,
        isHost: isHost ?? this.isHost,
        lastSeen: lastSeen ?? this.lastSeen,
      );
}

class RoomChatMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final DateTime sentAt;

  const RoomChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.sentAt,
  });
}

class RoomReactionEvent {
  final String id;
  final String emoji;
  final String senderName;
  final DateTime createdAt;

  const RoomReactionEvent({
    required this.id,
    required this.emoji,
    required this.senderName,
    required this.createdAt,
  });
}

/// Serverless Shared Listening ("Совместное прослушивание") service supporting:
/// - **Internet Mode (6-char room code):** MQTT-over-WSS relay with client-side
///   AES-256-GCM E2EE (works cleanly behind SOCKS5/HTTP proxies).
/// - **Direct Mode:** Host `HttpServer` WebSocket for LAN / Radmin VPN /
///   ZeroTier / Tailscale (automatically bypassing external proxy).
class ListenTogetherService extends ChangeNotifier {
  static const List<String> availableReactions = [
    '🔥',
    '💜',
    '🥶',
    '😭',
    '⚡',
    '💀',
  ];

  final String peerId =
      'p_${Random.secure().nextInt(0xFFFFFFF).toRadixString(16)}';

  SettingsService? _settings;
  AudioPlayerService? _player;

  bool _inRoom = false;
  bool _disposed = false;
  bool _connecting = false;
  bool _isHost = false;
  RoomTransportMode _transport = RoomTransportMode.internet;
  RoomPermissionMode _permissionMode = RoomPermissionMode.hostOnly;
  String _roomCode = '';
  String _topic = '';
  SecretKey? _key;
  String? _statusError;
  int _revision = 0;

  // Transports
  MqttWssClient? _mqtt;
  HttpServer? _directServer;
  int _directPort = 24895;
  final Set<WebSocket> _directClients = {};
  WebSocket? _guestWs;
  List<String> _localLanIps = const [];

  // Timers & loop-prevention
  Timer? _heartbeatTimer;
  Timer? _pruneTimer;
  bool _applyingRemote = false;
  String _lastBroadcastSig = '';
  String _lastSyncedTrackId = '';

  // Social state
  final Map<String, RoomMember> _members = {};
  final List<RoomChatMessage> _messages = [];
  final StreamController<RoomReactionEvent> _reactionCtrl =
      StreamController<RoomReactionEvent>.broadcast();
  int _unreadChat = 0;

  bool get inRoom => _inRoom;
  bool get connecting => _connecting;
  bool get isHost => _isHost;
  RoomTransportMode get transport => _transport;
  RoomPermissionMode get permissionMode => _permissionMode;
  String get roomCode => _roomCode;
  String? get statusError => _statusError;
  int get directPort => _directPort;
  List<String> get localLanIps => List.unmodifiable(_localLanIps);
  List<RoomMember> get members => _members.values.toList()
    ..sort((a, b) => a.isHost == b.isHost
        ? a.nickname.compareTo(b.nickname)
        : (a.isHost ? -1 : 1));
  List<RoomChatMessage> get messages => List.unmodifiable(_messages);
  Stream<RoomReactionEvent> get reactions => _reactionCtrl.stream;
  int get unreadChat => _unreadChat;
  String get nickname => _settings?.profileNickname ?? 'ChePuh';

  bool get canControlPlayback =>
      !_inRoom || _isHost || _permissionMode == RoomPermissionMode.freeForAll;
  bool get canAddToQueue =>
      !_inRoom ||
      _isHost ||
      _permissionMode == RoomPermissionMode.collaborativeQueue ||
      _permissionMode == RoomPermissionMode.freeForAll;

  void attach({
    required SettingsService settings,
    required AudioPlayerService player,
  }) {
    _settings = settings;
    _player = player;
    player.addListener(_onLocalPlayerChanged);
  }

  void clearUnreadChat() {
    if (_unreadChat != 0) {
      _unreadChat = 0;
      notifyListeners();
    }
  }

  /// Rewrites Host `local_file` tracks to `addonId: 'imported'` (stripping the
  /// local file path) so Guests automatically resolve and stream them online.
  @visibleForTesting
  static Map<String, dynamic> sanitizeTrackForBroadcast(Track track) {
    final json = track.toJson();
    if (track.addonId == 'local_file') {
      json['addonId'] = 'imported';
      json.remove('streamURL');
      json.remove('addonTrackId');
    }
    return json;
  }

  /// Pure permission check helper (unit tested).
  @visibleForTesting
  static bool canPeerControl({
    required bool isHost,
    required RoomPermissionMode mode,
  }) =>
      isHost || mode == RoomPermissionMode.freeForAll;

  @visibleForTesting
  static bool canPeerQueue({
    required bool isHost,
    required RoomPermissionMode mode,
  }) =>
      isHost ||
      mode == RoomPermissionMode.collaborativeQueue ||
      mode == RoomPermissionMode.freeForAll;

  Future<void> _detectLanIps() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final ips = <String>[];
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && addr.address.isNotEmpty) {
            ips.add(addr.address);
          }
        }
      }
      _localLanIps = ips;
    } catch (_) {
      _localLanIps = const [];
    }
  }

  Future<bool> createRoom({
    required RoomTransportMode mode,
    RoomPermissionMode permissions = RoomPermissionMode.hostOnly,
    int directPort = 24895,
  }) async {
    await leaveRoom();
    _connecting = true;
    _statusError = null;
    notifyListeners();

    final code = RoomCrypto.generateRoomCode();
    final key = RoomCrypto.deriveKey(code);
    final topic = RoomCrypto.topicForCode(code);

    _transport = mode;
    _permissionMode = permissions;
    _roomCode = code;
    _key = key;
    _topic = topic;
    _isHost = true;
    _directPort = directPort;
    _revision = 0;

    try {
      if (mode == RoomTransportMode.internet) {
        final ok = await _connectMqtt(topic);
        if (!ok) {
          _statusError =
              'Не удалось подключиться к релею (проверьте сеть или прокси)';
          _connecting = false;
          notifyListeners();
          return false;
        }
      } else {
        await _detectLanIps();
        final srv =
            await HttpServer.bind(InternetAddress.anyIPv4, directPort);
        _directServer = srv;
        _directPort = srv.port;
        srv.listen(_handleDirectClientUpgrade, onError: (_) {});
      }

      _inRoom = true;
      _connecting = false;
      _upsertMember(peerId, nickname, isHost: true);
      _startTimers();
      await _broadcastState();
      notifyListeners();
      return true;
    } catch (e) {
      _statusError = 'Ошибка создания комнаты: $e';
      _connecting = false;
      await leaveRoom();
      return false;
    }
  }

  Future<bool> joinRoom({
    required RoomTransportMode mode,
    required String roomCode,
    String? directHost,
    int directPort = 24895,
  }) async {
    await leaveRoom();
    final normCode = RoomCrypto.normalizeCode(roomCode);
    if (normCode.length < 4) {
      _statusError = 'Введите корректный код комнаты';
      notifyListeners();
      return false;
    }

    _connecting = true;
    _statusError = null;
    notifyListeners();

    _transport = mode;
    _roomCode = normCode;
    _key = RoomCrypto.deriveKey(normCode);
    _topic = RoomCrypto.topicForCode(normCode);
    _isHost = false;
    _directPort = directPort;

    try {
      if (mode == RoomTransportMode.internet) {
        final ok = await _connectMqtt(_topic);
        if (!ok) {
          _statusError =
              'Не удалось подключиться к релею (проверьте сеть или прокси)';
          _connecting = false;
          notifyListeners();
          return false;
        }
      } else {
        final host = (directHost ?? '').trim();
        if (host.isEmpty) {
          _statusError = 'Введите IP адрес хоста (LAN / Radmin VPN)';
          _connecting = false;
          notifyListeners();
          return false;
        }
        final client = HttpClient();
        // Direct LAN/VPN bypasses external proxies unconditionally.
        client.findProxy = (_) => 'DIRECT';
        final uri = Uri.parse('ws://$host:$directPort/room');
        final ws = await WebSocket.connect(
          uri.toString(),
          customClient: client,
        ).timeout(const Duration(seconds: 7));
        _guestWs = ws;
        ws.listen(
          (event) {
            if (event is String) unawaited(_handleIncomingEncrypted(event));
          },
          onDone: () {
            if (_inRoom) {
              _statusError = 'Хост закрыл комнату';
              unawaited(leaveRoom(keepError: true));
            }
          },
          onError: (_) {},
        );
      }

      _inRoom = true;
      _connecting = false;
      _upsertMember(peerId, nickname, isHost: false);
      _startTimers();
      await _sendFrame({'type': 'hello', 'nick': nickname});
      notifyListeners();
      return true;
    } catch (e) {
      _statusError = 'Ошибка подключения: $e';
      _connecting = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> _connectMqtt(String topic) async {
    final custom = _settings?.roomRelayUrl ?? '';
    final brokers = <String>[
      if (custom.isNotEmpty) custom,
      ...MqttWssClient.defaultBrokers.where((b) => b != custom),
    ];
    final mqtt = MqttWssClient();
    mqtt.onMessage = (_, payload) {
      unawaited(_handleIncomingEncrypted(payload));
    };
    mqtt.onDisconnected = () {
      if (_inRoom && _transport == RoomTransportMode.internet) {
        _statusError = 'Соединение с релеем прервано';
        notifyListeners();
      }
    };
    final ok = await mqtt.connect(brokerUrls: brokers, subscribeTopic: topic);
    if (ok) {
      _mqtt = mqtt;
    } else {
      await mqtt.disconnect();
    }
    return ok;
  }

  Future<void> _handleDirectClientUpgrade(HttpRequest req) async {
    try {
      final ws = await WebSocketTransformer.upgrade(req);
      _directClients.add(ws);
      ws.listen(
        (event) {
          if (event is String) {
            // Relay frame to all other connected direct peers too.
            for (final other in List<WebSocket>.from(_directClients)) {
              if (!identical(other, ws)) {
                try {
                  other.add(event);
                } catch (_) {}
              }
            }
            unawaited(_handleIncomingEncrypted(event));
          }
        },
        onDone: () => _directClients.remove(ws),
        onError: (_) => _directClients.remove(ws),
      );
    } catch (_) {
      req.response.statusCode = HttpStatus.badRequest;
      await req.response.close();
    }
  }

  Future<void> setPermissionMode(RoomPermissionMode mode) async {
    if (!_isHost || !_inRoom) return;
    _permissionMode = mode;
    notifyListeners();
    await _broadcastState();
  }

  Future<void> sendChat(String text) async {
    final clean = text.trim();
    if (!_inRoom || clean.isEmpty) return;
    final msg = RoomChatMessage(
      id: '${DateTime.now().microsecondsSinceEpoch}_$peerId',
      senderId: peerId,
      senderName: nickname,
      text: clean,
      sentAt: DateTime.now(),
    );
    _messages.add(msg);
    if (_messages.length > 100) _messages.removeAt(0);
    notifyListeners();
    await _sendFrame({
      'type': 'chat',
      'id': msg.id,
      'nick': msg.senderName,
      'text': clean,
      'ts': msg.sentAt.millisecondsSinceEpoch,
    });
  }

  Future<void> sendReaction(String emoji) async {
    if (!_inRoom) return;
    final ev = RoomReactionEvent(
      id: '${DateTime.now().microsecondsSinceEpoch}_$peerId',
      emoji: emoji,
      senderName: nickname,
      createdAt: DateTime.now(),
    );
    _reactionCtrl.add(ev);
    await _sendFrame({
      'type': 'reaction',
      'id': ev.id,
      'nick': ev.senderName,
      'emoji': emoji,
    });
  }

  Future<void> requestAddTrack(Track track) async {
    if (!_inRoom || !canAddToQueue) return;
    final player = _player;
    if (player != null) {
      await player.addToQueue(track);
    }
    await _sendFrame({
      'type': 'queue_add',
      'track': sanitizeTrackForBroadcast(track),
    });
  }

  Future<void> _sendFrame(Map<String, dynamic> payload) async {
    final key = _key;
    if (key == null || !_inRoom) return;
    final envelope = <String, dynamic>{
      ...payload,
      'from': peerId,
      'ts': payload['ts'] ?? DateTime.now().millisecondsSinceEpoch,
    };
    final encrypted = await RoomCrypto.encryptJson(envelope, key);
    if (_transport == RoomTransportMode.internet) {
      _mqtt?.publish(_topic, encrypted);
    } else if (_isHost) {
      for (final ws in List<WebSocket>.from(_directClients)) {
        try {
          ws.add(encrypted);
        } catch (_) {
          _directClients.remove(ws);
        }
      }
    } else {
      try {
        _guestWs?.add(encrypted);
      } catch (_) {}
    }
  }

  Future<void> _broadcastState() async {
    final p = _player;
    if (!_inRoom || p == null) return;
    final cur = p.currentTrack;
    final queueSlice = p.queue.take(25).map(sanitizeTrackForBroadcast).toList();
    final rev = ++_revision;
    final payload = <String, dynamic>{
      'type': 'state',
      'rev': rev,
      'perm': _permissionMode.name,
      'isPlaying': p.isPlaying,
      'positionMs': p.position.inMilliseconds,
      'queueIndex': p.currentIndex.clamp(0, queueSlice.isEmpty ? 0 : queueSlice.length - 1),
      'track': cur != null ? sanitizeTrackForBroadcast(cur) : null,
      'queue': queueSlice,
      'hostId': _isHost ? peerId : null,
      'nick': nickname,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await _sendFrame(payload);
  }

  void _onLocalPlayerChanged() {
    if (!_inRoom || _applyingRemote) return;
    if (!canControlPlayback) return;
    final p = _player;
    if (p == null) return;
    final sig =
        '${p.currentTrack?.id}|${p.isPlaying}|${p.currentIndex}|${p.queue.length}';
    if (sig != _lastBroadcastSig) {
      _lastBroadcastSig = sig;
      unawaited(_broadcastState());
    }
  }

  Future<void> _handleIncomingEncrypted(String raw) async {
    final key = _key;
    if (key == null) return;
    final data = await RoomCrypto.decryptJson(raw, key);
    if (data == null) return;
    final sender = data['from']?.toString() ?? '';
    if (sender.isEmpty || sender == peerId) return;
    final type = data['type']?.toString() ?? '';
    final nick = data['nick']?.toString() ?? 'Guest';

    switch (type) {
      case 'hello':
        _upsertMember(sender, nick, isHost: false);
        notifyListeners();
        if (_isHost) {
          await _broadcastState();
        }
        break;
      case 'presence':
        _upsertMember(
          sender,
          nick,
          isHost: data['isHost'] == true,
        );
        notifyListeners();
        break;
      case 'chat':
        final text = data['text']?.toString() ?? '';
        if (text.isEmpty) return;
        _messages.add(RoomChatMessage(
          id: data['id']?.toString() ?? '${DateTime.now().microsecondsSinceEpoch}',
          senderId: sender,
          senderName: nick,
          text: text,
          sentAt: DateTime.fromMillisecondsSinceEpoch(
            (data['ts'] as num?)?.toInt() ??
                DateTime.now().millisecondsSinceEpoch,
          ),
        ));
        if (_messages.length > 100) _messages.removeAt(0);
        _unreadChat++;
        notifyListeners();
        break;
      case 'reaction':
        final emoji = data['emoji']?.toString() ?? '';
        if (emoji.isNotEmpty) {
          _reactionCtrl.add(RoomReactionEvent(
            id: data['id']?.toString() ?? '${DateTime.now().microsecondsSinceEpoch}',
            emoji: emoji,
            senderName: nick,
            createdAt: DateTime.now(),
          ));
        }
        break;
      case 'queue_add':
        final rawTrack = data['track'];
        if (rawTrack is Map) {
          final track = Track.fromJson(Map<String, dynamic>.from(rawTrack));
          _applyingRemote = true;
          try {
            await _player?.addToQueue(track);
          } finally {
            _applyingRemote = false;
          }
        }
        break;
      case 'state':
        await _applyRemoteState(data, sender);
        break;
      case 'leave':
        _members.remove(sender);
        notifyListeners();
        break;
    }
  }

  Future<void> _applyRemoteState(
    Map<String, dynamic> data,
    String sender,
  ) async {
    final isFromHost = data['hostId'] != null;
    _upsertMember(
      sender,
      data['nick']?.toString() ?? 'Host',
      isHost: isFromHost,
    );

    if (data['perm'] is String && isFromHost && !_isHost) {
      _permissionMode = RoomPermissionMode.values.firstWhere(
        (m) => m.name == data['perm'],
        orElse: () => RoomPermissionMode.hostOnly,
      );
    }

    final rev = (data['rev'] as num?)?.toInt() ?? 0;
    if (rev > _revision) _revision = rev;

    final p = _player;
    if (p == null) return;

    final isPlaying = data['isPlaying'] == true;
    final hostPosMs = (data['positionMs'] as num?)?.toInt() ?? 0;
    final tsMs = (data['ts'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    final networkDelayMs =
        (DateTime.now().millisecondsSinceEpoch - tsMs).clamp(0, 5000);
    final predictedPos = Duration(
      milliseconds: hostPosMs + (isPlaying ? networkDelayMs : 0),
    );

    final rawTrack = data['track'];
    if (rawTrack is! Map) return;
    final remoteTrack = Track.fromJson(Map<String, dynamic>.from(rawTrack));
    final rawQueue = data['queue'];
    final queue = rawQueue is List
        ? rawQueue
            .whereType<Map>()
            .map((m) => Track.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : <Track>[remoteTrack];
    final qIdx = ((data['queueIndex'] as num?)?.toInt() ?? 0)
        .clamp(0, queue.isEmpty ? 0 : queue.length - 1);

    _applyingRemote = true;
    try {
      if (remoteTrack.id != _lastSyncedTrackId &&
          p.currentTrack?.id != remoteTrack.id) {
        _lastSyncedTrackId = remoteTrack.id;
        await p.handler.setRequestQueue(
          queue.isNotEmpty ? queue : [remoteTrack],
          pendingIndex: qIdx,
          initialPosition: predictedPos,
          startPaused: !isPlaying,
        );
      } else {
        if (isPlaying && !p.isPlaying) {
          await p.resume();
        } else if (!isPlaying && p.isPlaying) {
          await p.pause();
        }
        final driftMs =
            (p.position.inMilliseconds - predictedPos.inMilliseconds).abs();
        if (driftMs > 1200) {
          await p.seekTo(predictedPos);
        }
      }
    } finally {
      _applyingRemote = false;
    }
    notifyListeners();
  }

  void _upsertMember(String id, String nick, {required bool isHost}) {
    _members[id] = RoomMember(
      peerId: id,
      nickname: nick.isEmpty ? 'ChePuh' : nick,
      isHost: isHost,
      lastSeen: DateTime.now(),
    );
  }

  void _startTimers() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_inRoom) return;
      _upsertMember(peerId, nickname, isHost: _isHost);
      unawaited(_sendFrame({
        'type': 'presence',
        'nick': nickname,
        'isHost': _isHost,
      }));
      if (_isHost && (_player?.isPlaying ?? false)) {
        unawaited(_broadcastState());
      }
    });

    _pruneTimer?.cancel();
    _pruneTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      final cutoff = DateTime.now().subtract(const Duration(seconds: 22));
      final before = _members.length;
      _members.removeWhere((id, m) => id != peerId && m.lastSeen.isBefore(cutoff));
      if (_members.length != before) notifyListeners();
    });
  }

  Future<void> leaveRoom({bool keepError = false}) async {
    if (_inRoom) {
      try {
        await _sendFrame({'type': 'leave'});
      } catch (_) {}
    }
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    await _mqtt?.disconnect();
    _mqtt = null;
    for (final ws in List<WebSocket>.from(_directClients)) {
      try {
        await ws.close();
      } catch (_) {}
    }
    _directClients.clear();
    await _guestWs?.close();
    _guestWs = null;
    final srv = _directServer;
    _directServer = null;
    if (srv != null) {
      try {
        await srv.close(force: true);
      } catch (_) {}
    }
    _inRoom = false;
    _connecting = false;
    _isHost = false;
    _roomCode = '';
    _topic = '';
    _key = null;
    _lastBroadcastSig = '';
    _lastSyncedTrackId = '';
    _members.clear();
    _messages.clear();
    _unreadChat = 0;
    if (!keepError) _statusError = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _player?.removeListener(_onLocalPlayerChanged);
    unawaited(leaveRoom());
    unawaited(_reactionCtrl.close());
    super.dispose();
  }
}
