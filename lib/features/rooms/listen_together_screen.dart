import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/services/audio_player_service.dart';
import '../../core/services/listen_together_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/dotify_theme.dart';
import '../../core/utils/app_toast.dart';
import '../shared/profile_dialog.dart';
import '../shared/universal_image.dart';

/// Full Shared Listening ("Совместное прослушивание") screen supporting
/// Internet 6-char E2EE rooms (MQTT-over-WSS) and Direct LAN/Radmin VPN rooms.
class ListenTogetherScreen extends StatefulWidget {
  const ListenTogetherScreen({super.key});

  @override
  State<ListenTogetherScreen> createState() => _ListenTogetherScreenState();
}

class _ListenTogetherScreenState extends State<ListenTogetherScreen> {
  final _joinCodeCtrl = TextEditingController();
  final _directIpCtrl = TextEditingController();
  final _directPortCtrl = TextEditingController(text: '24895');
  final _chatCtrl = TextEditingController();
  final _chatScroll = ScrollController();

  RoomTransportMode _createMode = RoomTransportMode.internet;
  RoomTransportMode _joinMode = RoomTransportMode.internet;
  RoomPermissionMode _createPerm = RoomPermissionMode.hostOnly;

  @override
  void dispose() {
    _joinCodeCtrl.dispose();
    _directIpCtrl.dispose();
    _directPortCtrl.dispose();
    _chatCtrl.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  String _permLabel(RoomPermissionMode m) => switch (m) {
        RoomPermissionMode.hostOnly => 'Только хост (DJ)',
        RoomPermissionMode.collaborativeQueue => 'Общая очередь',
        RoomPermissionMode.freeForAll => 'Полный доступ',
      };

  @override
  Widget build(BuildContext context) {
    final rooms = context.watch<ListenTogetherService>();
    final nick = context.select<SettingsService, String>((s) => s.profileNickname);
    return Scaffold(
      backgroundColor: DotifyTheme.bgOled,
      body: rooms.inRoom
          ? _buildActiveRoom(context, rooms)
          : _buildLobby(context, rooms, nick),
    );
  }

  Widget _buildLobby(
    BuildContext context,
    ListenTogetherService rooms,
    String nick,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 22, 28, 110),
      children: [
        Row(
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Совместное прослушивание',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.6,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Слушайте музыку синхронно с друзьями — без выделенного сервера (E2EE)',
                  style: TextStyle(color: DotifyTheme.inkSecondary, fontSize: 13.5),
                ),
              ],
            ),
            const Spacer(),
            InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => ProfileEditDialog.show(context),
              child: Container(
                padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
                decoration: BoxDecoration(
                  color: DotifyTheme.bgSurface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: DotifyTheme.borderHairline),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LocalProfileAvatar(size: 30, showBorder: false),
                    const SizedBox(width: 8),
                    Text(
                      nick,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (rooms.statusError != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
            ),
            child: Text(
              rooms.statusError!,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (_, constraints) {
            final twoCol = constraints.maxWidth >= 780;
            final createCard = _buildCreateCard(rooms);
            final joinCard = _buildJoinCard(rooms);
            if (twoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: createCard),
                  const SizedBox(width: 16),
                  Expanded(child: joinCard),
                ],
              );
            }
            return Column(
              children: [
                createCard,
                const SizedBox(height: 16),
                joinCard,
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildCreateCard(ListenTogetherService rooms) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: DotifyTheme.bgSurface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: DotifyTheme.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Создать комнату',
            style: TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Интернет (код 6 симв.)'),
                selected: _createMode == RoomTransportMode.internet,
                onSelected: (_) =>
                    setState(() => _createMode = RoomTransportMode.internet),
              ),
              ChoiceChip(
                label: const Text('LAN / Radmin VPN'),
                selected: _createMode == RoomTransportMode.directLan,
                onSelected: (_) =>
                    setState(() => _createMode = RoomTransportMode.directLan),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Управление',
            style: TextStyle(color: DotifyTheme.inkSecondary, fontSize: 12),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: RoomPermissionMode.values.map((m) {
              return ChoiceChip(
                label: Text(_permLabel(m)),
                selected: _createPerm == m,
                onSelected: (_) => setState(() => _createPerm = m),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              onPressed: rooms.connecting
                  ? null
                  : () {
                      final port = int.tryParse(_directPortCtrl.text) ?? 24895;
                      unawaited(rooms.createRoom(
                        mode: _createMode,
                        permissions: _createPerm,
                        directPort: port,
                      ));
                    },
              icon: rooms.connecting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Icon(Icons.add_circle_outline_rounded),
              label: const Text(
                'Создать',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildJoinCard(ListenTogetherService rooms) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: DotifyTheme.bgSurface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: DotifyTheme.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Присоединиться',
            style: TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('По коду'),
                selected: _joinMode == RoomTransportMode.internet,
                onSelected: (_) =>
                    setState(() => _joinMode = RoomTransportMode.internet),
              ),
              ChoiceChip(
                label: const Text('Прямой IP (LAN / Radmin)'),
                selected: _joinMode == RoomTransportMode.directLan,
                onSelected: (_) =>
                    setState(() => _joinMode = RoomTransportMode.directLan),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _joinCodeCtrl,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              letterSpacing: 3,
              fontWeight: FontWeight.w700,
            ),
            decoration: InputDecoration(
              labelText: 'Код комнаты (например K7M9XP)',
              filled: true,
              fillColor: DotifyTheme.bgOled,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          if (_joinMode == RoomTransportMode.directLan) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _directIpCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'IP хоста',
                      filled: true,
                      fillColor: DotifyTheme.bgOled,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _directPortCtrl,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Порт',
                      filled: true,
                      fillColor: DotifyTheme.bgOled,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: DotifyTheme.borderHover),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              onPressed: rooms.connecting
                  ? null
                  : () {
                      final port = int.tryParse(_directPortCtrl.text) ?? 24895;
                      unawaited(rooms.joinRoom(
                        mode: _joinMode,
                        roomCode: _joinCodeCtrl.text,
                        directHost: _directIpCtrl.text,
                        directPort: port,
                      ));
                    },
              icon: const Icon(Icons.login_rounded),
              label: const Text(
                'Войти',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveRoom(BuildContext context, ListenTogetherService rooms) {
    final track = context.select<AudioPlayerService, dynamic>((p) => p.currentTrack);
    final members = rooms.members;
    final msgs = rooms.messages;
    rooms.clearUnreadChat();

    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 18, 26, 102),
      child: Column(
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: DotifyTheme.purpleDeep.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: DotifyTheme.purpleGlow.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_outline_rounded, size: 14, color: DotifyTheme.purpleSoft),
                    const SizedBox(width: 6),
                    Text(
                      rooms.roomCode,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 2.5,
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: rooms.roomCode));
                        AppToast.show(context, 'Код комнаты скопирован');
                      },
                      child: const Icon(Icons.copy_rounded, size: 15, color: Colors.white70),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                rooms.transport == RoomTransportMode.internet
                    ? 'Internet E2EE'
                    : 'LAN ${rooms.localLanIps.isNotEmpty ? rooms.localLanIps.first : ""}:${rooms.directPort}',
                style: const TextStyle(color: DotifyTheme.inkSecondary, fontSize: 12),
              ),
              const Spacer(),
              if (rooms.isHost)
                DropdownButton<RoomPermissionMode>(
                  value: rooms.permissionMode,
                  dropdownColor: const Color(0xFF14141B),
                  underline: const SizedBox.shrink(),
                  items: RoomPermissionMode.values
                      .map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(_permLabel(m)),
                          ))
                      .toList(),
                  onChanged: (m) {
                    if (m != null) rooms.setPermissionMode(m);
                  },
                ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () => rooms.leaveRoom(),
                icon: const Icon(Icons.logout_rounded, size: 16),
                label: Text(rooms.isHost ? 'Закрыть' : 'Выйти'),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Members strip
          SizedBox(
            height: 44,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: members.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final m = members[i];
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: DotifyTheme.bgSurface,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: m.isHost
                          ? DotifyTheme.purpleGlow.withValues(alpha: 0.5)
                          : DotifyTheme.borderHairline,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (m.isHost)
                        const Padding(
                          padding: EdgeInsets.only(right: 5),
                          child: Icon(Icons.workspace_premium_rounded,
                              size: 14, color: DotifyTheme.purpleSoft),
                        ),
                      Text(
                        m.nickname,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),

          // Main body: Synced Track + Reactions | Mini Chat
          Expanded(
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: DotifyTheme.bgSurface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: DotifyTheme.borderHairline),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: track != null && (track.displayImage as String).isNotEmpty
                              ? AppArtworkImage(
                                  imageUrl: track.displayImage as String,
                                  width: 190,
                                  height: 190,
                                  fit: BoxFit.cover,
                                )
                              : Container(
                                  width: 190,
                                  height: 190,
                                  color: const Color(0xFF171722),
                                  child: const Icon(Icons.music_note_rounded,
                                      size: 56, color: Colors.white30),
                                ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          track?.title ?? 'Ожидание трека...',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          track?.artist ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: DotifyTheme.inkSecondary,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 20),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [
                            for (final e in ListenTogetherService.availableReactions)
                              InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () => rooms.sendReaction(e),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(e, style: const TextStyle(fontSize: 20)),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 5,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: DotifyTheme.bgSurface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: DotifyTheme.borderHairline),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Чат комнаты',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: msgs.isEmpty
                              ? const Center(
                                  child: Text(
                                    'Напишите что-нибудь друзьям...',
                                    style: TextStyle(color: DotifyTheme.inkMuted),
                                  ),
                                )
                              : ListView.builder(
                                  controller: _chatScroll,
                                  itemCount: msgs.length,
                                  itemBuilder: (_, i) {
                                    final m = msgs[i];
                                    final isMe = m.senderId == rooms.peerId;
                                    return Align(
                                      alignment: isMe
                                          ? Alignment.centerRight
                                          : Alignment.centerLeft,
                                      child: Container(
                                        margin: const EdgeInsets.symmetric(vertical: 4),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isMe
                                              ? DotifyTheme.purpleDeep.withValues(alpha: 0.45)
                                              : Colors.white.withValues(alpha: 0.08),
                                          borderRadius: BorderRadius.circular(14),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              m.senderName,
                                              style: const TextStyle(
                                                color: DotifyTheme.purpleSoft,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            Text(
                                              m.text,
                                              style: const TextStyle(color: Colors.white),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _chatCtrl,
                                style: const TextStyle(color: Colors.white),
                                decoration: InputDecoration(
                                  hintText: 'Сообщение...',
                                  filled: true,
                                  fillColor: DotifyTheme.bgOled,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(999),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                                onSubmitted: (v) {
                                  unawaited(rooms.sendChat(v));
                                  _chatCtrl.clear();
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton.filled(
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: Colors.black,
                              ),
                              icon: const Icon(Icons.send_rounded, size: 18),
                              onPressed: () {
                                unawaited(rooms.sendChat(_chatCtrl.text));
                                _chatCtrl.clear();
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Global floating emoji reaction overlay shown across the app shell whenever
/// anyone in the active Shared Listening room sends an emoji reaction.
class RoomReactionOverlay extends StatefulWidget {
  final Widget child;
  const RoomReactionOverlay({super.key, required this.child});

  @override
  State<RoomReactionOverlay> createState() => _RoomReactionOverlayState();
}

class _RoomReactionOverlayState extends State<RoomReactionOverlay> {
  final List<({RoomReactionEvent ev, double xFrac})> _active = [];
  StreamSubscription<RoomReactionEvent>? _sub;
  final _rng = Random();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sub == null) {
      try {
        _sub = context.read<ListenTogetherService>().reactions.listen((ev) {
          if (!mounted) return;
          final x = 0.20 + _rng.nextDouble() * 0.60;
          setState(() => _active.add((ev: ev, xFrac: x)));
          Future<void>.delayed(const Duration(milliseconds: 2200), () {
            if (!mounted) return;
            setState(() => _active.removeWhere((item) => item.ev.id == ev.id));
          });
        });
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_active.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(
                builder: (_, box) => Stack(
                  children: [
                    for (final item in _active)
                      _FloatingReaction(
                        key: ValueKey<String>(item.ev.id),
                        emoji: item.ev.emoji,
                        sender: item.ev.senderName,
                        left: box.maxWidth * item.xFrac,
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _FloatingReaction extends StatelessWidget {
  final String emoji;
  final String sender;
  final double left;

  const _FloatingReaction({
    super.key,
    required this.emoji,
    required this.sender,
    required this.left,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 2000),
      curve: Curves.easeOutCubic,
      builder: (_, t, __) {
        return Positioned(
          left: left,
          bottom: 100 + t * 280,
          child: Opacity(
            opacity: (1.0 - t * 0.9).clamp(0.0, 1.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(emoji, style: const TextStyle(fontSize: 34)),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    sender,
                    style: const TextStyle(color: Colors.white, fontSize: 10),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
