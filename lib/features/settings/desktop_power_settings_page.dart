import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/services/audio_player_service.dart';
import '../../core/services/obs_overlay_server.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/dotify_theme.dart';
import '../../core/utils/app_toast.dart';
import '../../core/utils/platform_helper.dart';
import '../player/styles/dotify_players.dart';

/// PulseSync Desktop Power Features settings page:
/// - Wave / Visualizer performance (enable, FPS cap 30/60/120, intensity, smoothing)
/// - Windows Taskbar Thumbbar (`ITaskbarList3`) & Cover-as-Thumbnail (`DwmSetIconicThumbnail`)
/// - Global system-wide hotkeys + interactive Keybind Recorder
/// - Audio Output Device picker + Playback Speed & Pitch presets
/// - Built-in OBS Browser Source "Now Playing" loopback HTTP/WS server
/// - Shared Listening WSS Relay URL
class DesktopPowerSettingsPage extends StatefulWidget {
  const DesktopPowerSettingsPage({super.key});

  @override
  State<DesktopPowerSettingsPage> createState() =>
      _DesktopPowerSettingsPageState();
}

class _DesktopPowerSettingsPageState extends State<DesktopPowerSettingsPage> {
  String? _recordingAction;
  late final TextEditingController _obsPortCtrl;
  late final TextEditingController _relayCtrl;

  static const _hotkeyLabels = <String, String>{
    'playPause': 'Пауза / Воспроизведение',
    'nextTrack': 'Следующий трек',
    'prevTrack': 'Предыдущий трек',
    'likeTrack': 'Добавить в любимое',
  };

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsService>();
    _obsPortCtrl = TextEditingController(text: '${s.obsServerPort}');
    _relayCtrl = TextEditingController(text: s.roomRelayUrl);
  }

  @override
  void dispose() {
    _obsPortCtrl.dispose();
    _relayCtrl.dispose();
    super.dispose();
  }

  String _formatCombo(KeyEvent event) {
    final parts = <String>[];
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed) parts.add('Ctrl');
    if (hw.isAltPressed) parts.add('Alt');
    if (hw.isShiftPressed) parts.add('Shift');
    if (hw.isMetaPressed) parts.add('Win');

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.altLeft ||
        key == LogicalKeyboardKey.altRight ||
        key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight ||
        key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight) {
      return '';
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      parts.add('Left');
    } else if (key == LogicalKeyboardKey.arrowRight) {
      parts.add('Right');
    } else if (key == LogicalKeyboardKey.arrowUp) {
      parts.add('Up');
    } else if (key == LogicalKeyboardKey.arrowDown) {
      parts.add('Down');
    } else if (key == LogicalKeyboardKey.space) {
      parts.add('Space');
    } else {
      final label = key.keyLabel.toUpperCase();
      if (label.isEmpty) return '';
      parts.add(label);
    }
    return parts.join('+');
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>();
    final obs = context.watch<ObsOverlayServer>();
    final player = context.read<AudioPlayerService>();
    final isWin = !kIsWeb && PlatformHelper.isWindows;

    return Focus(
      autofocus: _recordingAction != null,
      onKeyEvent: (_, event) {
        final action = _recordingAction;
        if (action == null || event is! KeyDownEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          setState(() => _recordingAction = null);
          return KeyEventResult.handled;
        }
        final combo = _formatCombo(event);
        if (combo.isEmpty) return KeyEventResult.handled;
        settings.setGlobalHotkey(action, combo);
        setState(() => _recordingAction = null);
        AppToast.show(context, 'Назначено: $combo');
        return KeyEventResult.handled;
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          title: const Text('PulseSync · Десктоп и оверлей'),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
          children: [
            _sectionCard(
              title: 'Анимация волны и визуалайзера',
              children: [
                SwitchListTile(
                  title: const Text('Включить живую волну'),
                  subtitle: const Text('Отключите для экономии CPU/GPU'),
                  value: settings.waveEnabled,
                  onChanged: settings.setWaveEnabled,
                ),
                ListTile(
                  title: const Text('Лимит FPS волны'),
                  trailing: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 30, label: Text('30')),
                      ButtonSegment(value: 60, label: Text('60')),
                      ButtonSegment(value: 120, label: Text('120')),
                    ],
                    selected: {settings.waveFpsCap},
                    onSelectionChanged: (s) => settings.setWaveFpsCap(s.first),
                  ),
                ),
                _sliderRow(
                  'Интенсивность',
                  settings.waveIntensity,
                  0.4,
                  1.8,
                  '${settings.waveIntensity.toStringAsFixed(2)}x',
                  settings.setWaveIntensity,
                ),
                _sliderRow(
                  'Сглаживание',
                  settings.waveSmoothing,
                  0.2,
                  1.0,
                  '${(settings.waveSmoothing * 100).round()}%',
                  settings.setWaveSmoothing,
                ),
              ],
            ),
            const SizedBox(height: 14),
            _sectionCard(
              title: 'Звук и скорость',
              children: [
                ListTile(
                  leading: const Icon(Icons.speaker_outlined),
                  title: const Text('Устройство вывода звука'),
                  subtitle: Text(
                    player.activeAudioDevice?.description ??
                        settings.preferredAudioDevice,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showAudioDevicePicker(context),
                ),
                ListTile(
                  leading: const Icon(Icons.speed_rounded),
                  title: const Text('Скорость и питч (Slowed / Nightcore)'),
                  subtitle: Text(
                    '${settings.playbackRate.toStringAsFixed(2)}x · pitch ${settings.playbackPitch.toStringAsFixed(2)}x',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showSpeedPitchSheet(context),
                ),
              ],
            ),
            if (isWin) ...[
              const SizedBox(height: 14),
              _sectionCard(
                title: 'Панель задач Windows',
                children: [
                  SwitchListTile(
                    title: const Text('Кнопки управления на превью'),
                    subtitle: const Text(
                      'Предыдущий / Пауза / Следующий прямо на панели задач',
                    ),
                    value: settings.taskbarThumbbarEnabled,
                    onChanged: settings.setTaskbarThumbbarEnabled,
                  ),
                  SwitchListTile(
                    title: const Text('Обложка трека вместо превью окна'),
                    subtitle: const Text(
                      'Показывает квадратную обложку при наведении на иконку',
                    ),
                    value: settings.taskbarThumbnailEnabled,
                    onChanged: settings.setTaskbarThumbnailEnabled,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _sectionCard(
                title: 'Глобальные горячие клавиши',
                children: [
                  SwitchListTile(
                    title: const Text('Работать поверх игр и браузера'),
                    subtitle: const Text(
                      'Нажмите на комбинацию, чтобы записать новую (Esc — отмена)',
                    ),
                    value: settings.globalHotkeysEnabled,
                    onChanged: settings.setGlobalHotkeysEnabled,
                  ),
                  for (final entry in _hotkeyLabels.entries)
                    ListTile(
                      title: Text(entry.value),
                      trailing: OutlinedButton(
                        onPressed: () {
                          setState(() => _recordingAction = entry.key);
                        },
                        child: Text(
                          _recordingAction == entry.key
                              ? 'Нажмите клавиши...'
                              : (settings.globalHotkeys[entry.key] ?? 'Не задано'),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 14),
            _sectionCard(
              title: 'OBS Browser Source (Now Playing)',
              children: [
                SwitchListTile(
                  title: const Text('Локальный OBS-виджет (127.0.0.1)'),
                  subtitle: Text(
                    obs.isRunning
                        ? 'Активно: ${obs.obsUrl}'
                        : 'Включите, чтобы получить прозрачный оверлей для стримов',
                  ),
                  value: settings.obsServerEnabled,
                  onChanged: settings.setObsServerEnabled,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 110,
                        child: TextField(
                          controller: _obsPortCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Порт',
                            isDense: true,
                          ),
                          onSubmitted: (v) {
                            final p = int.tryParse(v);
                            if (p != null) settings.setObsServerPort(p);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: () {
                          final url = 'http://127.0.0.1:${settings.obsServerPort}/obs';
                          Clipboard.setData(ClipboardData(text: url));
                          AppToast.show(context, 'Скопировано: $url');
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Копировать URL'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _sectionCard(
              title: 'Совместное прослушивание · Релей',
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: TextField(
                    controller: _relayCtrl,
                    decoration: const InputDecoration(
                      labelText: 'WSS MQTT-релей (по умолчанию EMQX)',
                      helperText:
                          'E2EE шифрование AES-256-GCM работает на стороне клиента',
                    ),
                    onSubmitted: settings.setRoomRelayUrl,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionCard({required String title, required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: DotifyTheme.bgSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: DotifyTheme.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                color: DotifyTheme.purpleSoft,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
              ),
            ),
          ),
          ...children,
        ],
      ),
    );
  }

  Widget _sliderRow(
    String label,
    double value,
    double min,
    double max,
    String display,
    ValueChanged<double> onChanged,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          SizedBox(width: 110, child: Text(label)),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(display, textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}
