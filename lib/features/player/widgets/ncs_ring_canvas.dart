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

/// NCS-style glowing pulsing SDF ring + orbiting radial particles reacting to
/// live 100Hz bass & 1kHz mid FFT bins (`assets/shaders/ncs_ring.frag`).
class NcsRingCanvas extends StatefulWidget {
  final Color accentColor;
  const NcsRingCanvas({
    super.key,
    this.accentColor = DotifyTheme.purpleSoft,
  });

  @override
  State<NcsRingCanvas> createState() => _NcsRingCanvasState();
}

class _NcsRingCanvasState extends State<NcsRingCanvas>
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
  final ValueNotifier<int> _frame = ValueNotifier(0);

  static Future<ui.FragmentProgram?> _loadProgram() {
    return _programFuture ??= ui.FragmentProgram.fromAsset(
      'assets/shaders/ncs_ring.frag',
    ).then<ui.FragmentProgram?>((p) => p).catchError((_) => null);
  }

  @override
  void initState() {
    super.initState();
    _loadProgram().then((p) {
      if (mounted && p != null) {
        setState(() => _shader = p.fragmentShader());
      }
    });
    _ticker = createTicker(_onTick)..start();
    if (!kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          _fftSub = context.read<AudioPlayerService>().fftStream.listen((f) {
            final bands = f.bands;
            if (bands.isEmpty) return;
            double avg(int s, int e) {
              final a = s.clamp(0, bands.length);
              final b = e.clamp(a, bands.length);
              if (b <= a) return 0.0;
              var sum = 0.0;
              for (var i = a; i < b; i++) {
                sum += bands[i].abs();
              }
              return sum / (b - a);
            }

            final n = bands.length;
            _targetBass = (avg(0, math.max(1, (n * 0.14).round())) * 2.4).clamp(0.0, 1.0);
            _targetMid = (avg((n * 0.14).round(), (n * 0.5).round()) * 2.5).clamp(0.0, 1.0);
            _targetHigh = (avg((n * 0.5).round(), n) * 2.8).clamp(0.0, 1.0);
          });
        } catch (_) {}
      });
    }
  }

  void _onTick(Duration elapsed) {
    var fpsCap = 60;
    var intensity = 1.0;
    var smoothing = 0.65;
    try {
      final s = context.read<SettingsService>();
      fpsCap = s.waveFpsCap;
      intensity = s.waveIntensity;
      smoothing = s.waveSmoothing;
    } catch (_) {}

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

    var playing = false;
    try {
      playing = context.read<AudioPlayerService>().isPlaying;
    } catch (_) {}

    final atkScale = (1.6 - smoothing).clamp(0.3, 1.4);
    double smooth(double c, double t, double a, double r) =>
        c + (t - c) * math.min(1.0, dt * (t > c ? a : r) * atkScale);

    if (playing) {
      _bass = smooth(_bass, _targetBass * intensity, 20.0, 6.0);
      _mid = smooth(_mid, _targetMid * intensity, 15.0, 5.0);
      _high = smooth(_high, _targetHigh * intensity, 12.0, 4.5);
    } else {
      _bass = smooth(_bass, 0.06 + 0.03 * math.sin(_time * 1.4), 3.0, 3.0);
      _mid = smooth(_mid, 0.04, 3.0, 3.0);
      _high = smooth(_high, 0.02, 3.0, 3.0);
    }
    _frame.value++;
  }

  @override
  void dispose() {
    _fftSub?.cancel();
    _ticker?.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    if (shader == null) {
      return CustomPaint(
        painter: _NcsFallbackPainter(
          repaint: _frame,
          getState: () => (time: _time, bass: _bass, accent: widget.accentColor),
        ),
        child: const SizedBox.expand(),
      );
    }
    return CustomPaint(
      painter: _NcsShaderPainter(
        repaint: _frame,
        shader: shader,
        getState: () => (
          time: _time,
          bass: _bass,
          mid: _mid,
          high: _high,
          accent: widget.accentColor,
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _NcsShaderPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final ({double time, double bass, double mid, double high, Color accent}) Function() getState;

  _NcsShaderPainter({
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
    shader.setFloat(6, st.accent.r);
    shader.setFloat(7, st.accent.g);
    shader.setFloat(8, st.accent.b);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _NcsShaderPainter oldDelegate) => true;
}

class _NcsFallbackPainter extends CustomPainter {
  final ({double time, double bass, Color accent}) Function() getState;
  _NcsFallbackPainter({required Listenable repaint, required this.getState})
      : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final st = getState();
    final center = Offset(size.width / 2, size.height / 2);
    final baseR = math.min(size.width, size.height) * (0.28 + st.bass * 0.05);
    canvas.drawCircle(
      center,
      baseR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = Colors.white,
    );
    canvas.drawCircle(
      center,
      baseR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14.0
        ..color = st.accent.withValues(alpha: 0.25),
    );
  }

  @override
  bool shouldRepaint(covariant _NcsFallbackPainter oldDelegate) => true;
}
