import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/audio/audio_controller.dart';
import 'core/fps/frame_pacer.dart';
import 'core/geocoding/geocoding_provider.dart';
import 'core/maps/hud_map_style.dart';
import 'core/maps/pmtiles_pack.dart';
import 'core/maps/pmtiles_reader.dart';
import 'core/routing/connectivity_mode.dart';
import 'core/routing/fatigue_reminder.dart';
import 'core/routing/hazard_index.dart';
import 'core/routing/routing_adapter.dart';
import 'core/sensors/gnss_models.dart';
import 'core/trip/corridor_loader.dart';
import 'core/trip/trip_computer.dart';
import 'hud/dest/corridor_loading.dart';
import 'hud/dest/dest_bookmarks.dart';
import 'hud/dest/dest_saved_route.dart';
import 'hud/dest/destination_picker.dart';
import 'hud/dest/route_preview.dart';
import 'hud/guard/long_haul_guard.dart';
import 'hud/renderer/calibration.dart';
import 'hud/renderer/hud_state.dart';
import 'hud/renderer/hud_view.dart';
import 'hud/replay/route_replay_harness.dart';
import 'hud/settings/offline_pack_manager.dart';
import 'hud/settings/routing_settings.dart';
import 'hud/settings/settings_model.dart';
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

/// Dest-First Batch 2 entry phase machine (file-private).
enum _ShellPhase { splash, picker, loading, preview, hud }

class AppShell extends StatefulWidget {
  const AppShell({super.key, this.incomingGeoUri});

  /// Dest-First Batch 2 — `geo:` share-intent / deep-link handoff (native
  /// platforms pass the URI here; null on cold start).
  final String? incomingGeoUri;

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

  /// Patch Batch 1 — offline PMTiles packs. Empty by default: the HUD keeps
  /// the painted Eco vector strip until the user installs a region pack via
  /// the Wi-Fi-only Offline Pack Manager (zero mandatory downloads/keys).
  final PmtilesPackRegistry _mapRegistry = PmtilesPackRegistry();

  /// Patch Batch 2 — pluggable routing. Default = offline replay corridor
  /// (zero network/keys); Valhalla/GraphHopper need only an optional URL;
  /// commercial stays an inert stub.
  RoutingProviderId _routingId = RoutingProviderId.offlineReplay;
  String _valhallaUrl = '';
  String _graphhopperUrl = '';
  String _commercialKey = '';

  /// Dest-First Batch 1 — connectivity state machine input (Auto default).
  ConnectivityMode _connectivity = ConnectivityMode.auto;
  RoutingAdapter? _routing;

  /// Dest-First Batch 2 — entry phase machine: #000000 splash -> picker ->
  /// loading -> preview -> hud. Corridor loading happens ONLY after a
  /// destination is confirmed (cold start loads nothing).
  _ShellPhase _phase = _ShellPhase.splash;
  Timer? _splashTimer;
  LoadedTripBundle? _bundle;
  CorridorLoadFailure? _loadFailure;
  Destination? _pendingDest;
  final DestBookmarks _bookmarks = DestBookmarks();
  final HudSettings _settings = const HudSettings();
  late final HazardIndex _demoHazards = HazardIndex(
    _replay.route.hazards
        .asMap()
        .entries
        .map((MapEntry<int, ReplayHazard> e) => HazardRecord(
              id: 'demo-${e.value.kind.name}-${e.key}',
              kind: e.value.kind,
              latitude: e.value.lat,
              longitude: e.value.lon,
            ),),
  );
  final OfflinePackManager _packManager = OfflinePackManager(
    initial: <OfflinePack>[
      OfflinePack(
        id: 'berlin-vector',
        name: 'Berlin vector (demo)',
        kind: PackKind.mapVector,
        sizeBytes: 46 * 1024 * 1024,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1735689600000),
        bounds: const PmtilesBounds(
          westLon: 13.0, southLat: 52.3, eastLon: 13.8, northLat: 52.7,
        ),
      ),
    ],
  );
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
    _rebuildRouting();
    _replay.start(_onTick);
    // Dest-First Batch 2: #000000 splash, then the Destination Picker (or a
    // direct Route Preview when launched from a geo: share intent).
    _splashTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      final GeocodeResult? geo = parseGeoUri(widget.incomingGeoUri);
      if (geo != null) {
        _selectDestination(Destination(
          latitude: geo.latitude,
          longitude: geo.longitude,
          label: geo.label,
        ),);
        return;
      }
      setState(() => _phase = _ShellPhase.picker);
    });
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _lifecycle.uninstall();
    _replay.stop();
    _routing?.dispose();
    super.dispose();
  }

  // ------------------------------------------------- Dest-First Batch 2 flow --

  /// Demo connectivity probe: the app is "online" only when an OSM routing
  /// server URL is configured; otherwise the offline path runs (zero keys,
  /// zero cellular by default).
  bool _networkAvailable() =>
      _routingId != RoutingProviderId.offlineReplay &&
      (_valhallaUrl.trim().isNotEmpty || _graphhopperUrl.trim().isNotEmpty);

  GeocodingProvider _geocoder() => buildGeocodingProvider(
        provider: _settings.geocodingProvider,
        photonUrl: _settings.photonUrl,
        nominatimUrl: _settings.nominatimUrl,
      );

  /// Runs the CorridorLoader ONLY after a destination is confirmed.
  Future<void> _selectDestination(
    Destination destination, {
    List<CorridorSample>? savedCorridor,
  }) async {
    _pendingDest = destination;
    setState(() {
      _phase = _ShellPhase.loading;
      _bundle = null;
      _loadFailure = null;
    });
    final CorridorLoader loader = CorridorLoader(
      routing: _routing!,
      packs: _mapRegistry,
      hazards: _demoHazards,
      networkAvailable: _networkAvailable,
    );
    final TripLoadResult result = await loader.load(
      destination,
      mode: _connectivity,
      savedRouteCorridor: savedCorridor ?? _offlineCorridorSamples(),
    );
    if (!mounted) return;
    setState(() {
      _bookmarks.addRecent(destination);
      if (result.isOk) {
        _bundle = result.bundle;
        _loadFailure = null;
      } else {
        _bundle = null;
        _loadFailure = result.failure;
      }
      _phase = _ShellPhase.preview;
    });
  }

  /// Patch Batch 2 — rebuild the active routing adapter from settings. The
  /// offline default is fed from the replay corridor (points carry limits).
  void _rebuildRouting() {
    final RoutingAdapter next = buildRoutingAdapter(
      provider: _routingId,
      valhallaUrl: _valhallaUrl,
      graphhopperUrl: _graphhopperUrl,
      commercialKey: _commercialKey,
      offlineSamples: _offlineCorridorSamples(),
    );
    _routing?.dispose();
    _routing = next;
  }

  List<CorridorSample> _offlineCorridorSamples() => _replay.route.points
      .map((ReplayPoint p) => CorridorSample(
            latitude: p.lat,
            longitude: p.lon,
            speedLimitKmh: p.limitKmh,
          ),)
      .toList();

  /// Batched corridor refresh for online adapters (throttled inside the
  /// adapter: >=500 m or >=30 s, never per-fix). Fire-and-forget: failures
  /// keep the previous corridor and never block the HUD tick.
  void _refreshRouting(HudRenderState state) {
    final double? lat = state.latitude;
    final double? lon = state.longitude;
    final RoutingAdapter? routing = _routing;
    if (lat == null || lon == null || routing == null || !routing.isOnline) {
      return;
    }
    routing.refreshCorridor(
      latitude: lat,
      longitude: lon,
      bearingDeg: state.headingDeg,
    );
  }

  /// Online adapters may override the harness limit with corridor data; the
  /// offline default returns the state untouched (zero behavior change).
  HudRenderState _applyRouting(HudRenderState state) {
    final RoutingAdapter? routing = _routing;
    if (routing == null || routing is OfflineReplayRoutingAdapter) return state;
    final double? lat = state.latitude;
    final double? lon = state.longitude;
    if (lat == null || lon == null) return state;
    final double? limit = routing.speedLimitAt(lat, lon);
    if (limit == null) return state;
    return state.copyWith(
      speedLimitKmh: limit,
      overspeed: state.speedKmh > limit + 5,
    );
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

    // Patch Batch 2: batched corridor refresh (online adapters only).
    _refreshRouting(state);

    setState(() {
      _state = _applyRouting(state);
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

  // ------------------------------------------------------------- Patch 2 UI --

  void _openRoutingSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0A0D13),
      builder: (BuildContext ctx) => RoutingSettingsSheet(
        provider: _routingId,
        valhallaUrl: _valhallaUrl,
        graphhopperUrl: _graphhopperUrl,
        commercialKey: _commercialKey,
        connectivity: _connectivity,
        onConnectivityChanged: (ConnectivityMode m) =>
            setState(() => _connectivity = m),
        onApply: (
          RoutingProviderId provider, {
          required String valhallaUrl,
          required String graphhopperUrl,
          required String commercialKey,
        }) {
          setState(() {
            _routingId = provider;
            _valhallaUrl = valhallaUrl;
            _graphhopperUrl = graphhopperUrl;
            _commercialKey = commercialKey;
            _rebuildRouting();
          });
        },
      ),
    );
  }

  void _openPacksSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0A0D13),
      builder: (BuildContext ctx) => SizedBox(
        height: 420,
        child: PackManagerView(
          manager: _packManager,
          onDeleted: () => setState(() {}),
          verify: _verifyPack,
        ),
      ),
    );
  }

  Future<bool> _verifyPack(OfflinePack pack) async {
    final String? path = pack.path;
    final String? expected = pack.checksumSha256;
    if (path == null || expected == null) return false;
    return (await sha256File(path)) == expected;
  }

  @override
  Widget build(BuildContext context) {
    final HudTokens tokens = _tokens();

    // Dest-First Batch 2 entry phase machine.
    switch (_phase) {
      case _ShellPhase.splash:
        return ColoredBox(
          color: tokens.background,
          child: const Center(
            child: Text(
              'WINDSHIELD HUD',
              style: TextStyle(
                color: Color(0xFF1A2130),
                fontSize: 14,
                letterSpacing: 3.0,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        );
      case _ShellPhase.picker:
        return DestinationPicker(
          tokens: tokens,
          connectivity: _connectivity,
          onConnectivityChanged: (ConnectivityMode m) =>
              setState(() => _connectivity = m),
          geocoder: _geocoder(),
          bookmarks: _bookmarks,
          locked: _state.speedKmh >= 2,
          onPick: _selectDestination,
          onFreeDrive: () => setState(() => _phase = _ShellPhase.hud),
          onSavedRoute: (SavedRoute route) {
            final CorridorSample last = route.points.last;
            _selectDestination(
              Destination(
                latitude: last.latitude,
                longitude: last.longitude,
                label: route.name,
              ),
              savedCorridor: route.points,
            );
          },
        );
      case _ShellPhase.loading:
        final PmtilesPackInfo? cover = _pendingDest == null
            ? null
            : _mapRegistry.covering(
                _pendingDest!.latitude, _pendingDest!.longitude,
              );
        final bool net = _networkAvailable();
        return CorridorLoadingView(
          tokens: tokens,
          mode: _connectivity,
          source: cover != null
              ? CorridorSource.offlinePack
              : net
                  ? CorridorSource.onlineCorridor
                  : CorridorSource.ecoStrip,
        );
      case _ShellPhase.preview:
        final PmtilesPackInfo? pack = _bundle == null
            ? null
            : _mapRegistry.covering(
                _bundle!.destination.latitude, _bundle!.destination.longitude,
              );
        return RoutePreviewCard(
          bundle: _bundle,
          tokens: tokens,
          settings: _settings,
          pack: pack,
          failure: _loadFailure,
          onRetry: _loadFailure?.retryable == true && _pendingDest != null
              ? () => _selectDestination(_pendingDest!)
              : null,
          onBack: () => setState(() => _phase = _ShellPhase.picker),
          onStart: () => setState(() => _phase = _ShellPhase.hud),
        );
      case _ShellPhase.hud:
        break;
    }

    final PmtilesPackInfo? mapPack =
        _state.latitude != null && _state.longitude != null
            ? _mapRegistry.covering(_state.latitude!, _state.longitude!)
            : null;
    final HudMapStyleVariant mapVariant = hudMapVariantFor(
      nightOrMirror: _lux == LuxMode.night,
      nightVisionTint: _nightVision.name,
      colorblindPalette: _palette != AlertPalette.defaultTheme,
    );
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
            mapRegistry: _mapRegistry,
            mapPack: mapPack,
            mapVariant: mapVariant,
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
            onOpenRouting: _openRoutingSheet,
            onOpenPacks: _openPacksSheet,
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
    required this.onOpenRouting,
    required this.onOpenPacks,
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
  final VoidCallback onOpenRouting;
  final VoidCallback onOpenPacks;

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
          _TinyButton(label: 'ROUTE', onTap: onOpenRouting),
          _TinyButton(label: 'PACKS', onTap: onOpenPacks),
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
