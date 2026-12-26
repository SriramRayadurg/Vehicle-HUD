import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/fps/frame_pacer.dart';
import 'package:windshield_hud/core/sensors/gnss_models.dart';
import 'package:windshield_hud/hud/guard/long_haul_guard.dart';
import 'package:windshield_hud/hud/renderer/calibration.dart';
import 'package:windshield_hud/hud/renderer/hud_painter.dart';
import 'package:windshield_hud/hud/renderer/hud_state.dart';
import 'package:windshield_hud/hud/renderer/hud_view.dart';
import 'package:windshield_hud/hud/replay/route_replay_harness.dart';
import 'package:windshield_hud/hud/replay/showcase_timeline.dart';
import 'package:windshield_hud/hud/themes/hud_theme_library.dart';
import 'package:windshield_hud/hud/themes/hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Batch 5 — Headless showcase capture harness.
///
/// Renders the PRODUCTION HUD widgets (HudPainter + GuardOverlayPanel +
/// OverheatBanner) across the shared showcase timeline and writes PNG frames
/// to docs/frames/ for the FFmpeg pipeline in scripts/record_showcase.*.
///
/// Gated behind SHOWCASE_CAPTURE=1 so the normal `flutter test` suite stays
/// fast:
///   SHOWCASE_CAPTURE=1 flutter test test/showcase_capture_test.dart
///
/// No device, no emulator, no network — pure widget-test rendering.
/// ---------------------------------------------------------------------------

const int _captureFps = 10;
const Size _frameSize = Size(1280, 720);

/// Family name the harness registers the bundled Apache-2.0 Roboto TTF under.
const String _showcaseFontFamily = 'HudShowcase';

void main() {
  testWidgets('capture showcase frames', (WidgetTester tester) async {
    if (Platform.environment['SHOWCASE_CAPTURE'] != '1') {
      markTestSkipped('set SHOWCASE_CAPTURE=1 to generate docs/frames');
      return;
    }

    final Directory framesDir = Directory('docs/frames');
    if (!framesDir.existsSync()) framesDir.createSync(recursive: true);
    await tester.binding.setSurfaceSize(_frameSize);

    // Real glyphs for the widget-test binding (default font draws boxes).
    final FontLoader fontLoader = FontLoader(_showcaseFontFamily);
    fontLoader.addFont(
      rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    );
    await fontLoader.load();

    final ReplayHarness harness = ReplayHarness(highwayScenario());
    final FramePacer pacer = FramePacer();
    final int totalFrames = (kShowcaseDurationSec * _captureFps).round();

    for (int i = 0; i < totalFrames; i++) {
      final double t = i / _captureFps;
      final ShowcaseSegment seg = segmentAt(t);

      // Replay sample for this video second.
      final routeT = seg.routeStartSec + (t - seg.startSec);
      final sample = harness.sampleAt(routeT.clamp(0, 119));
      pacer.update(sample.inputs);

      final HudTokens tokens = HudThemeLibrary.resolve(seg.theme, seg.lux)
          .withAlertPalette(AlertPalette.defaultTheme)
          .withNightVision(seg.nightVision);

      final GuardSnapshot guard = GuardSnapshot(
        estimatedPercentPerHour: 5.9,
        targetFps: pacer.targetFps,
        mode: pacer.mode,
        preference: UserFpsPreference.autoDynamic,
        isCharging: sample.inputs.isCharging,
        batteryPercent: 78,
        thermal: ThermalLevel.fair,
        gpsHz: sample.state.tunnelMode ? 0 : 1.0,
        readout: const TripReadout(
          odometerKm: 128.4,
          movingTime: Duration(hours: 1, minutes: 42),
          stoppedTime: Duration(minutes: 11),
          averageSpeedKmh: 84,
          etaMinutes: 96,
        ),
        banner: seg.banner,
      );

      await _captureFrame(
        tester,
        _ShowcaseFrame(
          tokens: tokens,
          state: sample.state,
          calibration: const MountCalibration(),
          density: seg.density,
          guard: guard,
          now: DateTime.utc(2026, 1, 1).add(Duration(milliseconds: (t * 1000).round())),
        ),
        'docs/frames/frame_${i.toString().padLeft(4, '0')}.png',
      );
    }

    // Cleanup marker consumed by the record scripts.
    File('docs/frames/.captured')
        .writeAsStringSync('$totalFrames frames @ $_captureFps fps');
  });
}

/// One showcase frame: the exact production widget stack.
class _ShowcaseFrame extends StatelessWidget {
  const _ShowcaseFrame({
    required this.tokens,
    required this.state,
    required this.calibration,
    required this.density,
    required this.guard,
    required this.now,
  });

  final HudTokens tokens;
  final HudRenderState state;
  final MountCalibration calibration;
  final LayoutDensity density;
  final GuardSnapshot guard;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: tokens.background,
        child: DefaultTextStyle(
          style: const TextStyle(fontFamily: _showcaseFontFamily),
          child: Stack(
        children: <Widget>[
          RepaintBoundary(
            child: CustomPaint(
              painter: HudPainter(
                tokens: tokens,
                state: state,
                calibration: calibration,
                burnIn: const BurnInSpec(enabled: false),
                density: density,
                now: now,
                brightnessIndicator: null,
                fontFamily: _showcaseFontFamily,
              ),
              size: _frameSize,
            ),
          ),
          if (density == LayoutDensity.full)
            GuardOverlayPanel(guard: guard),
          if (guard.banner != GuardBannerLevel.none)
            OverheatBanner(level: guard.banner),
        ],
        ),
      ),
    ),
  );
  }
}

Future<void> _captureFrame(
  WidgetTester tester,
  Widget widget,
  String path,
) async {
  await tester.pumpWidget(widget);
  await tester.pump(); // let the painter lay out

  await tester.runAsync(() async {
    final RenderRepaintBoundary boundary = tester.renderObject(
      find.byType(RepaintBoundary),
    );
    final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
    final ByteData? data =
        await image.toByteData(format: ui.ImageByteFormat.png);
    expect(data, isNotNull);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}
