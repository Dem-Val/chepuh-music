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
import '../../../core/theme/dotify_theme.dart';

/// Monochrome white-to-lavender LED halftone dot-matrix wave orb powered by
/// `assets/shaders/dotify_wave.frag` and live `mpv_audio_kit` FFT bands.
/// Respects PulseSync's Wave FPS cap, intensity, smoothing, and enable settings.
class DotifyWaveCanvas extends StatefulWidget {
  final Color accentColor;
  final bool reactToAudio;

  const DotifyWaveCanvas({
    super.key,
    this.accentColor = DotifyTheme.purpleSoft,
    this.reactToAudio = true,
  });

  @override
  State<DotifyWaveCanvas> createState() => _DotifyWaveCanvasState();
}

class _DotifyWaveCanvasState extends State<DotifyWaveCanvas>
    with SingleTickerProviderStateMixin {
  static Future<ui.FragmentProgram?>? _programFuture;

  ui.FragmentShader? _shader;
  Ticker? _ticker;
  StreamSubscription<FftFrame>? _fftSub;

  double _time = 0.0;
  Duration? _lastTick;
  Duration _lastRender = Duration.zero;

  double _targetBass = 0.0;
  double _targetMid = 0.0;
  double _targetHigh = 0.0;

  double _bass = 0.0;
  double _mid = 0.0;
  double _high = 0.0;
  double _playingLevel = 0.0;

  final ValueNotifier<int> _frameNotifier = ValueNotifier<int>(0);
  int _frameCount = 0;

  static Future<ui.FragmentProgram?> _loadProgram() {
    return _programFuture ??= ui.FragmentProgram.fromAsset(
      'assets/shaders/dotify_wave.frag',
    ).then<ui.FragmentProgram?>((p) => p).catchError((_) => null);
  }

  @override
  void initState() {
    super.initState();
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
    setState(() => _shader = program.fragmentShader());
  }

  void _attachFft() {
    if (_fftSub != null) return;
    try {
      final player = context.read<AudioPlayerService>();
      _fftSub = player.fftStream.listen(_onFftFrame, onError: (_) {});
    } catch (_) {}
  }

  void _onFftFrame(FftFrame frame) {
    final bands = frame.bands;
    if (bands.isEmpty) return;
    double avg(int start, int end) {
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
    final bEnd = math.max(1, (n * 0.14).round());
    final mEnd = math.max(bEnd + 1, (n * 0.50).round());
    _targetBass = (avg(0, bEnd) * 2.2).clamp(0.0, 1.0);
    _targetMid = (avg(bEnd, mEnd) * 2.4).clamp(0.0, 1.0);
    _targetHigh = (avg(mEnd, n) * 2.8).clamp(0.0, 1.0);
  }

  void _onTick(Duration elapsed) {
    bool enabled = true;
    int fpsCap = 60;
    double intensity = 1.0;
    double smoothing = 0.65;
    try {
      final s = context.read<SettingsService>();
      enabled = s.waveEnabled;
      fpsCap = s.waveFpsCap;
      intensity = s.waveIntensity;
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

    _playingLevel += ((isPlaying ? 1.0 : 0.0) - _playingLevel) *
        math.min(1.0, dt * 3.5);

    final atkScale = (1.6 - smoothing).clamp(0.3, 1.4);
    double smooth(double cur, double target, double atk, double rel) {
      final rate = (target > cur ? atk : rel) * atkScale;
      return cur + (target - cur) * math.min(1.0, dt * rate);
    }

    if (isPlaying) {
      _bass = smooth(_bass, _targetBass * intensity, 18.0, 6.0);
      _mid = smooth(_mid, _targetMid * intensity, 14.0, 5.0);
      _high = smooth(_high, _targetHigh * intensity, 11.0, 4.5);
    } else {
      _targetBass *= 0.85;
      _targetMid *= 0.85;
      _targetHigh *= 0.85;
      _bass = smooth(_bass, (0.10 + 0.05 * math.sin(_time * 1.1)) * intensity, 3.0, 3.0);
      _mid = smooth(_mid, (0.06 + 0.03 * math.cos(_time * 0.85)) * intensity, 3.0, 3.0);
      _high = smooth(_high, 0.04 * intensity, 3.0, 3.0);
    }

    _frameNotifier.value = ++_frameCount;
  }

  @override
  void dispose() {
    _fftSub?.cancel();
    _ticker?.dispose();
    _frameNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    return RepaintBoundary(
      child: CustomPaint(
        painter: shader != null
            ? _DotifyShaderPainter(
                repaint: _frameNotifier,
                shader: shader,
                getState: () => (
                  time: _time,
                  bass: _bass,
                  mid: _mid,
                  high: _high,
                  playing: _playingLevel,
                  accent: widget.accentColor,
                ),
              )
            : _DotifyFallbackPainter(
                repaint: _frameNotifier,
                getState: () => (
                  time: _time,
                  bass: _bass,
                  accent: widget.accentColor,
                ),
              ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _DotifyShaderPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final ({
    double time,
    double bass,
    double mid,
    double high,
    double playing,
    Color accent,
  }) Function() getState;

  _DotifyShaderPainter({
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
    shader.setFloat(7, st.accent.r);
    shader.setFloat(8, st.accent.g);
    shader.setFloat(9, st.accent.b);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _DotifyShaderPainter oldDelegate) => true;
}

class _DotifyFallbackPainter extends CustomPainter {
  final ({double time, double bass, Color accent}) Function() getState;

  _DotifyFallbackPainter({
    required Listenable repaint,
    required this.getState,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final st = getState();
    canvas.drawRect(Offset.zero & size, Paint()..color = DotifyTheme.bgOled);
    final cx = size.width / 2;
    final cy = size.height / 2;
    final maxR = math.min(size.width, size.height) * 0.44 * (1.0 + st.bass * 0.16);
    const step = 10.0;
    final paint = Paint()..style = PaintingStyle.fill;

    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        final dx = (x - cx) * 0.72;
        final dy = y - cy;
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist > maxR) continue;
        final norm = 1.0 - dist / maxR;
        final ripple = 0.7 + 0.3 * math.sin(dist * 0.08 - st.time * 2.2);
        final alpha = (norm * ripple).clamp(0.0, 1.0);
        paint.color = Color.lerp(st.accent, Colors.white, alpha)!.withValues(alpha: alpha);
        canvas.drawCircle(Offset(x, y), 1.0 + alpha * 2.6, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotifyFallbackPainter oldDelegate) => true;
}
