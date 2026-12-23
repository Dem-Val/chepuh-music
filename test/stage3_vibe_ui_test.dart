import 'package:beatboss/core/theme/vibe_theme.dart';
import 'package:beatboss/features/wave/widgets/my_wave_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VibeTheme & VibeMoodPreset', () {
    test('defines all 7 mood presets with unique ids and 3 colors each', () {
      expect(VibeMoodPreset.presets.length, VibeMood.values.length);
      final ids = VibeMoodPreset.presets.map((p) => p.id).toSet();
      expect(ids.length, VibeMood.values.length);
      for (final preset in VibeMoodPreset.presets) {
        expect(preset.colors.length, 3);
      }
      expect(
        VibeMoodPreset.forMood(VibeMood.energetic).id,
        'energetic',
      );
    });
  });

  group('VibeGlassPanel', () {
    testWidgets('renders child cleanly in dark mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(
            body: VibeGlassPanel(
              child: Text('ChePuh Glass'),
            ),
          ),
        ),
      );
      expect(find.text('ChePuh Glass'), findsOneWidget);
    });
  });

  group('MyWaveCanvas', () {
    testWidgets('renders gracefully without AudioPlayerService provider',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 180,
              child: MyWaveCanvas(
                colors: [
                  VibeTheme.accentGold,
                  VibeTheme.accentViolet,
                  VibeTheme.accentRose,
                ],
                reactToAudio: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(MyWaveCanvas), findsOneWidget);
    });
  });
}
