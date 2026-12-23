import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../../../core/services/audio_player_service.dart';
import '../../../core/services/mpv_kit_bridge.dart' show FftFrame;
import '../../../core/services/settings_service.dart';
import '../../../core/theme/vibe_theme.dart';

/// GPU fragment-shader aura reacting in real time to `mpv_audio_kit` FFT bands.
/// Falls back cleanly to a smooth CustomPainter when shaders are unavailable.
class MyWaveCanvas extends StatefulWidget {
  final List<Color> colors;
  final bool reactToAudio;
  final double intensity;
  final double opacity;

  const MyWaveCanvas({
    super.key,
    required this.colors,
    this.reactToAudio = true,
    this.intensity = 1.0,
    this.opacity = 1.0,
  });

  @override
  State<MyWaveCanvas> createState() => _MyWaveCanvasState();
}

class _MyWaveCanvasState extends State<MyWaveCanvas>
    with SingleTickerProviderStateMixin {
  static Future<ui.FragmentProgram?>? _programFuture;

  ui.FragmentShader? _shader;
  Ticker? _ticker;
  StreamSubscription<FftFrame>? _fftSub;

  double _time = 0.0;
  Duration? _lastTick;
  Duration _lastRender = Duration.zero;

  // Target FFT levels from audio stream
  double _targetBass = 0.0;
  double _targetMid = 0.0;
  double _targetHigh = 0.0;

  // Smoothed envelope values sent to shader
  double _bass = 0.0;
  double _mid = 0.0;
  double _high = 0.0;
  double _playingLevel = 0.0;

  // Smoothly interpolated palette colors
  late Color _c1;
  late Color _c2;
  late Color _c3;

  final ValueNotifier<int> _frameNotifier = ValueNotifier<int>(0);
  int _frameCount = 0;

  static Future<ui.FragmentProgram?> _loadProgram() {
    return _programFuture ??= ui.FragmentProgram.fromAsset(
      'assets/shaders/my_wave.frag',
    ).then<ui.FragmentProgram?>((p) => p).catchError((_) => null);
  }

  List<Color> get _effectiveColors {
    final src = widget.colors;
    return [
      src.isNotEmpty ? src[0] : VibeTheme.accentGold,
      src.length > 1 ? src[1] : VibeTheme.accentViolet,
      src.length > 2 ? src[2] : VibeTheme.accentRose,
    ];
  }

  @override
  void initState() {
    super.initState();
    final cols = _effectiveColors;
    _c1 = cols[0];
    _c2 = cols[1];
    _c3 = cols[2];

    _initShader();
    _ticker = createTicker(_onTick)..start();

    if (widget.reactToAudio && !kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _attachFft();
      });
    }
  }

  Future<void> _initShader() async {
    final program = await _loadProgram();
    if (!mounted || program == null) return;
    setState(() {
      _shader = program.fragmentShader();
    });
  }

  void _attachFft() {
    if (_fftSub != null) return;
    try {
      final player = context.read<AudioPlayerService>();
      _fftSub = player.fftStream.listen(
        _onFftFrame,
        onError: (_) {},
      );
    } catch (_) {
      // Safe when mounted without AudioPlayerService provider (e.g. tests).
    }
  }

  void _onFftFrame(FftFrame frame) {
    final bands = frame.bands;
    if (bands.isEmpty) return;

    double avgRange(int start, int end) {
      final s = start.clamp(0, bands.length);
      final e = end.clamp(s, bands.length);
      if (e <= s) return 0.0;
      var sum = 0.0;
      for (var i = s; i < e; i++) {
        sum += bands[i].abs();
      }
      return sum / (e - s);
    }

    final n = bands.length;
    final bassEnd = math.max(1, (n * 0.14).round());
    final midEnd = math.max(bassEnd + 1, (n * 0.50).round());

    _targetBass = (avgRange(0, bassEnd) * 2.1).clamp(0.0, 1.0);
    _targetMid = (avgRange(bassEnd, midEnd) * 2.4).clamp(0.0, 1.0);
    _targetHigh = (avgRange(midEnd, n) * 2.8).clamp(0.0, 1.0);
  }

  void _onTick(Duration elapsed) {
    bool enabled = true;
    int fpsCap = 60;
    double userIntensity = 1.0;
    double smoothing = 0.65;
    try {
      final s = context.read<SettingsService>();
      enabled = s.waveEnabled;
      fpsCap = s.waveFpsCap;
      userIntensity = s.waveIntensity;
      smoothing = s.waveSmoothing;
    } catch (_) {}
    if (!enabled) return;

    final minStepUs = (1000000 / fpsCap).round();
    if (_lastRender != Duration.zero &&
        (elapsed - _lastRender).inMicroseconds < minStepUs) {
      return;
    }
    _lastRender = elapsed;

    final prev = _lastTick;
    _lastTick = elapsed;
    final dt = prev == null
        ? 0.016
        : ((elapsed - prev).inMicroseconds / 1000000.0).clamp(0.001, 0.06);

    _time += dt;

    bool isPlaying = false;
    if (widget.reactToAudio) {
      try {
        isPlaying = context.read<AudioPlayerService>().isPlaying;
      } catch (_) {}
    }

    final targetPlay = isPlaying ? 1.0 : 0.0;
    _playingLevel += (targetPlay - _playingLevel) * math.min(1.0, dt * 3.5);

    // Smooth attack / release envelope for silky beat reactivity
    final atkScale = (1.6 - smoothing).clamp(0.3, 1.4);
    double smooth(double current, double target, double attack, double release) {
      final rate = (target > current ? attack : release) * atkScale;
      return current + (target - current) * math.min(1.0, dt * rate);
    }

    final effIntensity = widget.intensity * userIntensity;
    if (isPlaying) {
      _bass = smooth(_bass, _targetBass * effIntensity, 16.0, 5.5);
      _mid = smooth(_mid, _targetMid * effIntensity, 12.0, 4.5);
      _high = smooth(_high, _targetHigh * effIntensity, 10.0, 4.0);
    } else {
      _targetBass *= 0.85;
      _targetMid *= 0.85;
      _targetHigh *= 0.85;
      _bass = smooth(_bass, (0.08 + 0.04 * math.sin(_time * 1.1)) * effIntensity, 3.0, 3.0);
      _mid = smooth(_mid, (0.06 + 0.03 * math.cos(_time * 0.9)) * effIntensity, 3.0, 3.0);
      _high = smooth(_high, 0.04 * effIntensity, 3.0, 3.0);
    }

    final cols = _effectiveColors;
    final colorLerp = math.min(1.0, dt * 2.8);
    _c1 = Color.lerp(_c1, cols[0], colorLerp) ?? cols[0];
    _c2 = Color.lerp(_c2, cols[1], colorLerp) ?? cols[1];
    _c3 = Color.lerp(_c3, cols[2], colorLerp) ?? cols[2];

    _frameCount++;
    _frameNotifier.value = _frameCount;
  }

  @override
  void dispose() {
    _fftSub?.cancel();
    _fftSub = null;
    _ticker?.dispose();
    _frameNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    return RepaintBoundary(
      child: Opacity(
        opacity: widget.opacity.clamp(0.0, 1.0),
        child: CustomPaint(
          painter: shader != null
              ? _WaveShaderPainter(
                  repaint: _frameNotifier,
                  shader: shader,
                  getState: () => (
                    time: _time,
                    bass: _bass,
                    mid: _mid,
                    high: _high,
                    playing: _playingLevel,
                    c1: _c1,
                    c2: _c2,
                    c3: _c3,
                  ),
                )
              : _FallbackWavePainter(
                  repaint: _frameNotifier,
                  getState: () => (
                    time: _time,
                    bass: _bass,
                    c1: _c1,
                    c2: _c2,
                    c3: _c3,
                  ),
                ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

typedef _WaveState = ({
  double time,
  double bass,
  double mid,
  double high,
  double playing,
  Color c1,
  Color c2,
  Color c3,
});

class _WaveShaderPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final _WaveState Function() getState;

  _WaveShaderPainter({
    required Listenable repaint,
    required this.shader,
    required this.getState,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final st = getState();

    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(2, st.time);
    shader.setFloat(3, st.bass);
    shader.setFloat(4, st.mid);
    shader.setFloat(5, st.high);
    shader.setFloat(6, st.playing);

    shader.setFloat(7, st.c1.r);
    shader.setFloat(8, st.c1.g);
    shader.setFloat(9, st.c1.b);

    shader.setFloat(10, st.c2.r);
    shader.setFloat(11, st.c2.g);
    shader.setFloat(12, st.c2.b);

    shader.setFloat(13, st.c3.r);
    shader.setFloat(14, st.c3.g);
    shader.setFloat(15, st.c3.b);

    final paint = Paint()..shader = shader;
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _WaveShaderPainter oldDelegate) => true;
}

class _FallbackWavePainter extends CustomPainter {
  final ({double time, double bass, Color c1, Color c2, Color c3}) Function()
      getState;

  _FallbackWavePainter({
    required Listenable repaint,
    required this.getState,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final st = getState();
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = VibeTheme.bgCanvas);

    final maxDim = math.max(size.width, size.height);
    final pulse = 1.0 + st.bass * 0.25;

    void drawOrb(Offset center, double radius, Color color, double alpha) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    drawOrb(
      Offset(
        size.width * (0.35 + 0.14 * math.sin(st.time * 0.6)),
        size.height * (0.45 + 0.12 * math.cos(st.time * 0.5)),
      ),
      maxDim * 0.45 * pulse,
      st.c1,
      0.52,
    );
    drawOrb(
      Offset(
        size.width * (0.68 + 0.12 * math.cos(st.time * 0.7)),
        size.height * (0.52 + 0.14 * math.sin(st.time * 0.6)),
      ),
      maxDim * 0.48 * pulse,
      st.c2,
      0.48,
    );
    drawOrb(
      Offset(
        size.width * (0.50 + 0.10 * math.sin(st.time * 0.4 + 1.4)),
        size.height * (0.72 + 0.10 * math.cos(st.time * 0.8)),
      ),
      maxDim * 0.42,
      st.c3,
      0.40,
    );
  }

  @override
  bool shouldRepaint(covariant _FallbackWavePainter oldDelegate) => true;
}
