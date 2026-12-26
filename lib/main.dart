import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/audio/audio_controller.dart';
import 'core/fps/frame_pacer.dart';
import 'core/routing/fatigue_reminder.dart';
import 'core/sensors/gnss_models.dart';
import 'core/trip/trip_computer.dart';
import 'hud/guard/long_haul_guard.dart';
import 'hud/renderer/calibration.dart';
import 'hud/renderer/hud_state.dart';
import 'hud/renderer/hud_view.dart';
import 'hud/replay/route_replay_harness.dart';
import 'hud/themes/hud_theme_library.dart';
import 'hud/themes/hud_tokens.dart';
import 'platform/lifecycle_hooks.dart';

/// Batch 3 bootstrap. Cold start stays pure `#000000` (zero white flash at
/// night). The app shell now drives: GPX/JSON route replay harness ->
/// FramePacer + TripComputer + FatigueReminder -> HudView + Long-Haul Guard.
/// Batch 4 swaps the replay source for the live fusion pipeline + native
/// foreground service without touching the HUD below.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.black,
      systemNavigationBarColor: Colors.black,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const WindshieldHudApp());
}

class WindshieldHudApp extends StatelessWidget {
  const WindshieldHudApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Windshield HUD',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF000000),
      ),
      home: const AppShell(),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final FramePacer _pacer = FramePacer();
  final BatteryDrainEstimator _drain = BatteryDrainEstimator();
  final ThermalAdvisor _advisor = const ThermalAdvisor();
  final TripComputer _trip = TripComputer();
  final FatigueReminder _fatigue = FatigueReminder();
  final AudioController _audio = AudioController();
  late final TripLifecycleGuard _lifecycle = TripLifecycleGuard(_trip);
  late final ReplayHarness _replay =
      ReplayHarness(highwayScenario(), tick: const Duration(seconds: 1));

  bool _fatigueDue = false;

  MountCalibration _calibration = const MountCalibration();
  LayoutDensity _density = LayoutDensity.full;
  HudRenderState _state = const HudRenderState();

  // Demo theme controls (Batch 3 moves these into the Settings matrix).
  ThemeId _theme = ThemeId.sport;
  LuxMode _lux = LuxMode.night;
  NightVisionTint _nightVision = NightVisionTint.none;
  AlertPalette _palette = AlertPalette.defaultTheme;
  double _fontWeightScale = 0.5;

  GuardSnapshot? _guard;
  ThermalLevel _thermal = ThermalLevel.nominal;
  bool _charging = false;
  double _battery = 78;

  @override
  void initState() {
    super.initState();
    _lifecycle.install();
    _replay.start(_onTick);
  }

  @override
  void dispose() {
    _lifecycle.uninstall();
    _replay.stop();
    super.dispose();
  }

  void _onTick(DrivingInputs inputs, HudRenderState state) {
    _pacer.update(inputs);
    _drain.addSample(inputs.timestamp, inputs.batteryPercent);
    _thermal = inputs.thermal;
    _charging = inputs.isCharging;
    _battery = inputs.batteryPercent;

    // Trip computer: RAM-only accumulation; distance delta approximated from
    // fused speed at the 1 Hz tick (live layer feeds true fix deltas).
    _trip.update(
      now: inputs.timestamp,
      speedKmh: inputs.speedKmh,
      distanceDeltaM: inputs.speedKmh / 3.6,
    );

    // Fatigue reminder -> earcon + banner (audio is demo-safe).
    final bool fired = _fatigue.update(
      speedKmh: inputs.speedKmh,
      now: inputs.timestamp,
    );
    if (fired) {
      _audio.breakReminder(now: inputs.timestamp);
      _fatigueDue = true;
    }

    setState(() {
      _state = state;
      _guard = GuardSnapshot(
        estimatedPercentPerHour: _drain.percentPerHour(),
        targetFps: _pacer.targetFps,
        mode: _pacer.mode,
        preference: _pacer.preference,
        isCharging: _charging,
        batteryPercent: _battery,
        thermal: _thermal,
        gpsHz: state.tunnelMode ? 0 : (inputs.speedKmh < 2 ? 0.02 : 1.0),
        readout: _trip.toReadout(),
        banner: _advisor.advise(
          thermal: _thermal,
          isCharging: _charging,
          brightnessOverride: _calibration.brightnessOverride,
        ),
      );
    });
  }

  HudTokens _tokens() {
    return HudThemeLibrary.resolve(_theme, _lux)
        .withAlertPalette(_palette)
        .withNightVision(_nightVision)
        .copyWith(fontWeightScale: _fontWeightScale);
  }

  @override
  Widget build(BuildContext context) {
    final HudTokens tokens = _tokens();
    return ColoredBox(
      color: tokens.background,
      child: Stack(
        children: <Widget>[
          HudView(
            pacer: _pacer,
            state: _state,
            tokens: tokens,
            calibration: _calibration,
            density: _density,
            guard: _guard,
            onCalibrationChanged: (MountCalibration c) =>
                setState(() => _calibration = c),
            onDensityChanged: (LayoutDensity d) =>
                setState(() => _density = d),
            onBrightnessChanged: (double? v) => setState(() =>
                _calibration = _calibration.copyWith(brightnessOverride: v),),
          ),
          if (!_calibration.touchLock) _DemoControlsBar(
            theme: _theme,
            lux: _lux,
            nightVision: _nightVision,
            palette: _palette,
            onCycleTheme: () => setState(() => _theme =
                ThemeId.values[(_theme.index + 1) % ThemeId.values.length],),
            onToggleLux: () => setState(() =>
                _lux = _lux == LuxMode.night ? LuxMode.day : LuxMode.night,),
            onCycleNightVision: () => setState(() => _nightVision =
                NightVisionTint.values[(_nightVision.index + 1) %
                    NightVisionTint.values.length],),
            onCyclePalette: () => setState(() => _palette =
                AlertPalette.values[(_palette.index + 1) %
                    AlertPalette.values.length],),
            onCycleFontWeight: () => setState(() {
              const List<double> steps = <double>[0.25, 0.5, 0.75, 1.0];
              final int i = steps.indexOf(_fontWeightScale);
              _fontWeightScale = steps[(i + 1) % steps.length];
            }),
          ),
          if (_fatigueDue)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: GestureDetector(
                onTap: () {
                  _fatigue.acknowledge(DateTime.now());
                  setState(() => _fatigueDue = false);
                },
                child: Container(
                  color: const Color(0xFFFFB300),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: const Text(
                    'BREAK REMINDER — 2 H CONTINUOUS DRIVING · TAP TO ACKNOWLEDGE',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFF000000),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                    ),
                  ),
                ),
              ),
            ),
          if (_calibration.touchLock)
            Positioned(
              left: 8,
              top: 8,
              child: _TinyButton(
                label: 'UNLOCK',
                onTap: () => setState(() =>
                    _calibration =
                        _calibration.copyWith(touchLock: false),),
              ),
            ),
        ],
      ),
    );
  }
}

/// Demo-only theme/optics switcher (replaced by the Batch 3 Settings matrix).
class _DemoControlsBar extends StatelessWidget {
  const _DemoControlsBar({
    required this.theme,
    required this.lux,
    required this.nightVision,
    required this.palette,
    required this.onCycleTheme,
    required this.onToggleLux,
    required this.onCycleNightVision,
    required this.onCyclePalette,
    required this.onCycleFontWeight,
  });

  final ThemeId theme;
  final LuxMode lux;
  final NightVisionTint nightVision;
  final AlertPalette palette;
  final VoidCallback onCycleTheme;
  final VoidCallback onToggleLux;
  final VoidCallback onCycleNightVision;
  final VoidCallback onCyclePalette;
  final VoidCallback onCycleFontWeight;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 8,
      bottom: 8,
      child: Wrap(
        spacing: 6,
        children: <Widget>[
          _TinyButton(label: theme.name.toUpperCase(), onTap: onCycleTheme),
          _TinyButton(label: lux == LuxMode.night ? 'NIGHT' : 'DAY', onTap: onToggleLux),
          _TinyButton(
            label: nightVision == NightVisionTint.none
                ? 'NV OFF'
                : 'NV ${nightVision.name.toUpperCase()}',
            onTap: onCycleNightVision,
          ),
          _TinyButton(
            label: palette == AlertPalette.defaultTheme
                ? 'PALETTE STD'
                : palette.name.toUpperCase(),
            onTap: onCyclePalette,
          ),
          _TinyButton(label: 'FONT WT', onTap: onCycleFontWeight),
        ],
      ),
    );
  }
}

class _TinyButton extends StatelessWidget {
  const _TinyButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: const Color(0xFF000000),
          border: Border.all(color: const Color(0xFF2A3140), width: 1),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xFF78849A),
            fontSize: 10,
            letterSpacing: 1.1,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
