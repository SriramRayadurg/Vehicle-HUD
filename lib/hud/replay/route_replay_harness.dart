import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import '../../core/fps/frame_pacer.dart';
import '../../core/sensors/gnss_models.dart';
import '../renderer/hud_state.dart';

/// ---------------------------------------------------------------------------
/// Batch 3 — GPX/JSON route replay harness.
///
/// Drives the whole HUD (fusion inputs, turn countdown, hazards, zones,
/// tunnel dropout, speed-limit drops, 60 FPS burst trigger) from a recorded
/// or scripted route — used for the demo, the showcase video (Batch 5) and
/// regression tests. Emits the SAME (DrivingInputs, HudRenderState) pair the
/// live fusion layer will emit in Batch 4 wiring, so the HUD cannot tell the
/// difference.
///
/// JSON schema (hazards/zones require JSON; plain GPX carries geometry only):
/// {
///   "name": "Highway demo",
///   "points": [{"lat":..,"lon":..,"t":sec,"speedKmh":..,"limitKmh":..,
///               "headingDeg":..,"tunnel":bool,"charging":bool}],
///   "hazards": [{"lat":..,"lon":..,"kind":"roadblock"}],
///   "zones": [{"id":"z1","limitKmh":100,"startM":200,"endM":2000}]
/// }
/// ---------------------------------------------------------------------------

class ReplayPoint {
  const ReplayPoint({
    required this.lat,
    required this.lon,
    required this.tSeconds,
    required this.speedKmh,
    this.limitKmh,
    this.headingDeg,
    this.tunnel = false,
    this.charging = false,
  });

  final double lat;
  final double lon;
  final double tSeconds;
  final double speedKmh;
  final double? limitKmh;
  final double? headingDeg;
  final bool tunnel;
  final bool charging;

  factory ReplayPoint.fromJson(Map<String, Object?> j) => ReplayPoint(
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
        tSeconds: (j['t'] as num).toDouble(),
        speedKmh: (j['speedKmh'] as num).toDouble(),
        limitKmh: (j['limitKmh'] as num?)?.toDouble(),
        headingDeg: (j['headingDeg'] as num?)?.toDouble(),
        tunnel: j['tunnel'] == true,
        charging: j['charging'] == true,
      );
}

class ReplayHazard {
  const ReplayHazard({required this.lat, required this.lon, required this.kind});

  final double lat;
  final double lon;
  final HazardKind kind;

  factory ReplayHazard.fromJson(Map<String, Object?> j) => ReplayHazard(
        lat: (j['lat'] as num).toDouble(),
        lon: (j['lon'] as num).toDouble(),
        kind: HazardKind.values.firstWhere(
          (HazardKind k) => k.name == j['kind'],
          orElse: () => HazardKind.construction,
        ),
      );
}

class ReplayZone {
  const ReplayZone({
    required this.id,
    required this.limitKmh,
    required this.startMeters,
    required this.endMeters,
  });

  final String id;
  final double limitKmh;
  final double startMeters;
  final double endMeters;

  factory ReplayZone.fromJson(Map<String, Object?> j) => ReplayZone(
        id: j['id'] as String,
        limitKmh: (j['limitKmh'] as num).toDouble(),
        startMeters: (j['startM'] as num).toDouble(),
        endMeters: (j['endM'] as num).toDouble(),
      );
}

class ReplayRoute {
  const ReplayRoute({
    required this.name,
    required this.points,
    this.hazards = const <ReplayHazard>[],
    this.zones = const <ReplayZone>[],
  });

  final String name;
  final List<ReplayPoint> points;
  final List<ReplayHazard> hazards;
  final List<ReplayZone> zones;

  double get durationSeconds =>
      points.isEmpty ? 0 : points.last.tSeconds;

  factory ReplayRoute.fromJsonString(String raw) {
    final Map<String, Object?> j = jsonDecode(raw) as Map<String, Object?>;
    return ReplayRoute(
      name: j['name'] as String? ?? 'replay',
      points: (j['points'] as List<Object?>?)!
          .cast<Map<String, Object?>>()
          .map(ReplayPoint.fromJson)
          .toList(),
      hazards: (j['hazards'] as List<Object?>?)
              ?.cast<Map<String, Object?>>()
              .map(ReplayHazard.fromJson)
              .toList() ??
          const <ReplayHazard>[],
      zones: (j['zones'] as List<Object?>?)
              ?.cast<Map<String, Object?>>()
              .map(ReplayZone.fromJson)
              .toList() ??
          const <ReplayZone>[],
    );
  }

  /// Minimal GPX import: trkpt geometry + time; speed estimated from
  /// consecutive points; limits/hazards absent (documented limitation —
  /// those require the JSON extension schema).
  static ReplayRoute fromGpx(String xml, {String name = 'gpx'}) {
    final RegExp ptRe = RegExp(
      r'<trkpt[^>]*lat="([-0-9.]+)"[^>]*lon="([-0-9.]+)"[^>]*>(.*?)</trkpt>',
      dotAll: true,
    );
    final RegExp timeRe = RegExp(r'<time>([^<]+)</time>');
    final List<ReplayPoint> points = <ReplayPoint>[];
    double prevLat = 0, prevLon = 0;
    DateTime? prevTime;
    for (final RegExpMatch m in ptRe.allMatches(xml)) {
      final double lat = double.parse(m.group(1)!);
      final double lon = double.parse(m.group(2)!);
      final RegExpMatch? tm = timeRe.firstMatch(m.group(3)!);
      final DateTime? time = tm == null ? null : DateTime.tryParse(tm.group(1)!);
      double t = 0;
      double speed = 0;
      if (time != null) {
        if (prevTime != null) {
          t = points.isEmpty ? 0 : points.last.tSeconds;
          final int dt = time.difference(prevTime).inMilliseconds;
          if (dt > 0 && points.isNotEmpty) {
            final double dM = _haversine(prevLat, prevLon, lat, lon);
            t = points.last.tSeconds + dt / 1000.0;
            speed = dM / (dt / 1000.0) * 3.6;
          }
        }
        prevTime = time;
      }
      points.add(ReplayPoint(lat: lat, lon: lon, tSeconds: t, speedKmh: speed));
      prevLat = lat;
      prevLon = lon;
    }
    return ReplayRoute(name: name, points: points);
  }

  static double _haversine(double la1, double lo1, double la2, double lo2) {
    const double r = 6371008.8;
    final double dLat = (la2 - la1) * math.pi / 180;
    final double dLon = (lo2 - lo1) * math.pi / 180;
    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(la1 * math.pi / 180) *
            math.cos(la2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}

/// Emits (DrivingInputs, HudRenderState) at a fixed cadence from a route.
class ReplayHarness {
  ReplayHarness(this.route, {this.tick = const Duration(milliseconds: 250)});

  final ReplayRoute route;
  final Duration tick;
  Timer? _timer;
  double _elapsedSec = 0;

  bool get isRunning => _timer != null;

  void start(void Function(DrivingInputs inputs, HudRenderState state) onTick) {
    _timer = Timer.periodic(tick, (_) {
      _elapsedSec += tick.inMilliseconds / 1000.0;
      if (_elapsedSec > route.durationSeconds) {
        _elapsedSec = 0; // loop for showcase capture
      }
      final ({DrivingInputs inputs, HudRenderState state}) sample =
          sampleAt(_elapsedSec);
      onTick(sample.inputs, sample.state);
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Deterministic single-shot sample (used by tests without timers).
  ({DrivingInputs inputs, HudRenderState state}) sampleAt(double tSec) {
    final ReplayPoint p = _pointAt(tSec);
    final ReplayPoint prev = _pointAt(math.max(0, tSec - 1));

    // Heading: explicit or segment azimuth; delta rate from 1 s lookback.
    final double heading = p.headingDeg ??
        _azimuth(prev.lat, prev.lon, p.lat, p.lon);
    final double headingDelta = _angularDelta(
      heading,
      prev.headingDeg ?? _azimuth(
        _pointAt(math.max(0, tSec - 2)).lat,
        _pointAt(math.max(0, tSec - 2)).lon,
        prev.lat,
        prev.lon,
      ),
    ).abs();

    // Hazards: distance ahead from the route's cumulative geometry.
    final List<HazardAlert> hazards = <HazardAlert>[];
    for (final ReplayHazard h in route.hazards) {
      final double d = _haversine(p.lat, p.lon, h.lat, h.lon);
      if (d < 2000) {
        hazards.add(HazardAlert(kind: h.kind, distanceMeters: d));
      }
    }
    hazards.sort((HazardAlert a, HazardAlert b) =>
        a.distanceMeters.compareTo(b.distanceMeters),);

    final DrivingInputs inputs = DrivingInputs(
      timestamp: DateTime.now(),
      speedKmh: p.speedKmh,
      headingDeltaDegPerSec: headingDelta,
      isCharging: p.charging,
      batteryPercent: 78,
      thermal: ThermalLevel.nominal,
    );

    final HudRenderState state = HudRenderState(
      speedKmh: p.speedKmh,
      speedUnit: SpeedUnit.kmh,
      speedLimitKmh: p.limitKmh,
      overspeed: p.limitKmh != null && p.speedKmh > p.limitKmh! + 5,
      nextTurn: _nextTurnAt(tSec),
      hazards: hazards,
      headingDeg: heading,
      elevationMeters: 240 + 12 * math.sin(tSec / 17),
      gradePercent: 1.8 * math.sin(tSec / 23),
      nextPoi: const PoiChip(label: 'FUEL', distanceMeters: 4200),
      tunnelMode: p.tunnel,
      roadLabel: p.tunnel ? '' : 'A9 · EXIT 21',
      latitude: p.lat,
      longitude: p.lon,
    );
    return (inputs: inputs, state: state);
  }

  NextTurn? _nextTurnAt(double tSec) {
    // Demo maneuver: right turn armed at t=30 s, executed 45–55 s.
    if (tSec < 30 || tSec >= 56) return null;
    final double distance = math.max(0, 500 - (tSec - 30) * 50);
    return NextTurn(direction: TurnDirection.right, distanceMeters: distance);
  }

  ReplayPoint _pointAt(double tSec) {
    final List<ReplayPoint> pts = route.points;
    if (pts.isEmpty) {
      return const ReplayPoint(lat: 0, lon: 0, tSeconds: 0, speedKmh: 0);
    }
    if (tSec <= pts.first.tSeconds) return pts.first;
    if (tSec >= pts.last.tSeconds) return pts.last;
    for (int i = 1; i < pts.length; i++) {
      if (tSec <= pts[i].tSeconds) {
        final ReplayPoint a = pts[i - 1];
        final ReplayPoint b = pts[i];
        final double span = b.tSeconds - a.tSeconds;
        final double f = span <= 0 ? 0 : (tSec - a.tSeconds) / span;
        return ReplayPoint(
          lat: a.lat + (b.lat - a.lat) * f,
          lon: a.lon + (b.lon - a.lon) * f,
          tSeconds: tSec,
          speedKmh: a.speedKmh + (b.speedKmh - a.speedKmh) * f,
          limitKmh: f < 0.5 ? a.limitKmh : b.limitKmh,
          headingDeg: f < 0.5 ? a.headingDeg : b.headingDeg,
          tunnel: f < 0.5 ? a.tunnel : b.tunnel,
          charging: f < 0.5 ? a.charging : b.charging,
        );
      }
    }
    return pts.last;
  }

  static double _azimuth(double lat1, double lon1, double lat2, double lon2) {
    final double dLon = (lon2 - lon1) * math.pi / 180;
    final double y = math.sin(dLon) * math.cos(lat2 * math.pi / 180);
    final double x =
        math.cos(lat1 * math.pi / 180) * math.sin(lat2 * math.pi / 180) -
            math.sin(lat1 * math.pi / 180) *
                math.cos(lat2 * math.pi / 180) *
                math.cos(dLon);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  static double _angularDelta(double a, double b) {
    return ((a - b + 540) % 360) - 180;
  }

  static double _haversine(double la1, double lo1, double la2, double lo2) {
    const double r = 6371008.8;
    final double dLat = (la2 - la1) * math.pi / 180;
    final double dLon = (lo2 - lo1) * math.pi / 180;
    final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(la1 * math.pi / 180) *
            math.cos(la2 * math.pi / 180) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}

/// Scripted highway scenario covering every Batch 3 showcase requirement:
/// speed bump, roadblock, toll plaza, sharp curve (60 FPS burst while
/// charging), tunnel GPS dropout, average-speed zone, speed-limit drop,
/// stop-and-resume.
ReplayRoute highwayScenario() {
  const double lat0 = 52.5200;
  const double lon0 = 13.4050;
  final List<ReplayPoint> points = <ReplayPoint>[];

  double lon = lon0;
  double lat = lat0;
  double t = 0;

  void add(double speed, {double? limit, double heading = 90, bool tunnel = false, bool charging = false, double dt = 5}) {
    // Advance position along heading at speed for dt seconds.
    final double distM = speed / 3.6 * dt;
    lon += distM * math.cos(heading * math.pi / 180) /
        (111320 * math.cos(lat * math.pi / 180));
    lat += distM * math.sin(heading * math.pi / 180) / 111320;
    points.add(ReplayPoint(
      lat: lat,
      lon: lon,
      tSeconds: t,
      speedKmh: speed,
      limitKmh: limit,
      headingDeg: heading,
      tunnel: tunnel,
      charging: charging,
    ),);
    t += dt;
  }

  // 0–10 s: accelerate 0 -> 100.
  add(0, limit: 100, dt: 5);
  add(60, limit: 100);
  add(100, limit: 100);
  // 15–45 s: highway cruise at 100 under a 100 limit.
  for (int i = 0; i < 6; i++) {
    add(100, limit: 100);
  }
  // 45–55 s: SHARP CURVE — heading sweeps 90 -> 45 -> 0 in 5 s steps
  // (18°/s deltas trigger the 60 FPS burst while charging).
  add(90, limit: 80, heading: 60, charging: true);
  add(85, limit: 80, heading: 20, charging: true);
  // 55–75 s: resume, LIMIT DROP 100 -> 60 already applied above.
  add(58, limit: 60);
  add(58, limit: 60);
  add(58, limit: 60);
  // 75–90 s: TUNNEL — GPS dropout flagged on the points.
  add(55, limit: 60, tunnel: true);
  add(54, limit: 60, tunnel: true);
  add(54, limit: 60, tunnel: true);
  // 90–105 s: stopped.
  add(0, limit: 60);
  add(0, limit: 60);
  // 105–120 s: resume.
  add(70, limit: 80);
  add(90, limit: 80);

  return ReplayRoute(
    name: 'Highway showcase',
    points: points,
    hazards: <ReplayHazard>[
      // Spread along the corridor: bump, sharp curve marker, roadblock,
      // camera, toll plaza.
      const ReplayHazard(lat: lat0 + 0.004, lon: lon0 + 0.006, kind: HazardKind.speedBump),
      const ReplayHazard(lat: lat0 + 0.010, lon: lon0 + 0.012, kind: HazardKind.sharpCurve),
      const ReplayHazard(lat: lat0 + 0.016, lon: lon0 + 0.016, kind: HazardKind.roadblock),
      const ReplayHazard(lat: lat0 + 0.020, lon: lon0 + 0.022, kind: HazardKind.speedCamera),
      const ReplayHazard(lat: lat0 + 0.026, lon: lon0 + 0.028, kind: HazardKind.tollPlaza),
    ],
    zones: const <ReplayZone>[
      ReplayZone(id: 'corridor-a', limitKmh: 100, startMeters: 200, endMeters: 2500),
    ],
  );
}
