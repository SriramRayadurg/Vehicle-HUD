import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/fps/frame_pacer.dart';
import 'package:windshield_hud/core/trip/trip_computer.dart';
import 'package:windshield_hud/hud/renderer/hud_state.dart';
import 'package:windshield_hud/hud/replay/route_replay_harness.dart';
import 'package:windshield_hud/hud/settings/settings_model.dart';

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1, 12);

  group('trip computer', () {
    test('accumulates odometer + moving time, ETA from remaining route', () {
      final TripComputer tc = TripComputer();
      tc.update(now: t0, speedKmh: 100, distanceDeltaM: 0);
      tc.update(
        now: t0.add(const Duration(seconds: 36)),
        speedKmh: 100,
        distanceDeltaM: 1000,
      );
      expect(tc.odometerKm, closeTo(1.0, 1e-9));
      expect(tc.movingTime, const Duration(seconds: 36));
      tc.setRemainingRouteKm(50);
      // Avg 100 km/h => 50 km in 30 min.
      expect(tc.etaMinutes, closeTo(30, 0.01));
    });

    test('gaps (>60 s) re-anchor without accumulating', () {
      final TripComputer tc = TripComputer();
      tc.update(now: t0, speedKmh: 100, distanceDeltaM: 500);
      tc.update(
        now: t0.add(const Duration(minutes: 5)), // phone call gap
        speedKmh: 100,
        distanceDeltaM: 500,
      );
      expect(tc.odometerKm, 0); // gap tick contributed nothing
    });

    test('snapshot round-trips; corrupt snapshot degrades to fresh trip',
        () async {
      final InMemoryTripSnapshotStore store = InMemoryTripSnapshotStore();
      final TripComputer tc = TripComputer(store: store);
      // 10 x 60 s ticks (gaps >60 s re-anchor by design, so drive in
      // realistic 1-minute increments): 10 km at 80 km/h => 13 km total.
      tc.update(now: t0, speedKmh: 80, distanceDeltaM: 0);
      for (int i = 1; i <= 10; i++) {
        tc.update(
          now: t0.add(Duration(seconds: 60 * i)),
          speedKmh: 80,
          distanceDeltaM: 1300,
        );
      }
      await tc.saveSnapshot();

      final TripComputer resumed = await TripComputer.resume(store);
      expect(resumed.odometerKm, closeTo(13.0, 1e-9));
      expect(resumed.movingTime, const Duration(minutes: 10));

      // Corrupt data must never crash the HUD.
      await store.write('{not json');
      final TripComputer fresh = await TripComputer.resume(store);
      expect(fresh.odometerKm, 0);
    });
  });

  group('settings matrix', () {
    test('JSON round-trip preserves every field', () {
      const HudSettings s = HudSettings(
        fpsPreference: UserFpsPreference.longHaulEco,
        distanceUnit: UnitDistance.mi,
        shortDistanceUnit: UnitShortDistance.ft,
        speedUnitKmh: false,
        clockFormat: ClockFormat.h12,
        roadLabelMode: RoadLabelMode.highwayNumber,
        overspeedToleranceKmh: 8,
        fatigueBreakMinutes: 150,
      );
      final HudSettings back = HudSettings.fromJsonString(s.toJsonString());
      expect(back.fpsPreference, UserFpsPreference.longHaulEco);
      expect(back.distanceUnit, UnitDistance.mi);
      expect(back.shortDistanceUnit, UnitShortDistance.ft);
      expect(back.speedUnitKmh, isFalse);
      expect(back.clockFormat, ClockFormat.h12);
      expect(back.roadLabelMode, RoadLabelMode.highwayNumber);
      expect(back.overspeedToleranceKmh, 8);
      expect(back.fatigueBreakMinutes, 150);
    });

    test('unit formatters honor the matrix', () {
      const HudSettings metric = HudSettings();
      expect(metric.distanceLabel(10), '10.0 km');
      expect(metric.speedLabel(100), '100 km/h');
      expect(metric.shortDistanceLabel(100), '100 m');
      expect(metric.clockLabel(DateTime.utc(2026, 1, 1, 13, 5)), '13:05');

      const HudSettings imperial = HudSettings(
        distanceUnit: UnitDistance.mi,
        shortDistanceUnit: UnitShortDistance.ft,
        speedUnitKmh: false,
        clockFormat: ClockFormat.h12,
      );
      expect(imperial.distanceLabel(10), '6.2 mi');
      expect(imperial.speedLabel(100), '62 mph');
      expect(imperial.shortDistanceLabel(100), '328 ft');
      expect(imperial.clockLabel(DateTime.utc(2026, 1, 1, 13, 5)), '1:05 PM');
    });

    test('road label mode composes street/highway names', () {
      const HudSettings both = HudSettings();
      expect(
        both.roadLabel(streetName: 'Hauptstrasse', highwayNumber: 'A9'),
        'A9 · Hauptstrasse',
      );
      const HudSettings numberOnly =
          HudSettings(roadLabelMode: RoadLabelMode.highwayNumber);
      expect(
        numberOnly.roadLabel(streetName: 'Hauptstrasse', highwayNumber: 'A9'),
        'A9',
      );
    });
  });

  group('replay harness', () {
    test('highway scenario covers every showcase requirement', () {
      final ReplayHarness harness = ReplayHarness(highwayScenario());

      // Acceleration + cruise.
      expect(harness.sampleAt(0).inputs.speedKmh, 0);
      final cruise = harness.sampleAt(20);
      expect(cruise.inputs.speedKmh, closeTo(100, 1));
      expect(cruise.state.speedLimitKmh, 100);

      // Sharp curve: heading delta > 15°/s WHILE CHARGING => 60 FPS burst
      // candidate for the FramePacer.
      final curve = harness.sampleAt(48);
      expect(curve.inputs.headingDeltaDegPerSec, greaterThan(15));
      expect(curve.inputs.isCharging, isTrue);

      // Speed-limit drop 100 -> 60 after the curve.
      expect(harness.sampleAt(60).state.speedLimitKmh, 60);

      // Tunnel GPS dropout flagged.
      expect(harness.sampleAt(80).state.tunnelMode, isTrue);

      // Stopped phase (scenario stop window is t=85-95 s).
      expect(harness.sampleAt(90).inputs.speedKmh, 0);

      // Hazards present within the lookahead window.
      final ({dynamic inputs, HudRenderState state}) early =
          harness.sampleAt(0);
      expect(early.state.hazards, isNotEmpty);
      final Set<HazardKind> kinds =
          early.state.hazards.map((HazardAlert h) => h.kind).toSet();
      expect(kinds, contains(HazardKind.speedBump));
    });

    test('GPX import estimates speed from consecutive points', () {
      const String gpx = '''
<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
<trkpt lat="52.5200" lon="13.4050"><time>2026-01-01T10:00:00Z</time></trkpt>
<trkpt lat="52.5210" lon="13.4050"><time>2026-01-01T10:00:36Z</time></trkpt>
</trkseg></trk></gpx>''';
      final ReplayRoute route = ReplayRoute.fromGpx(gpx);
      expect(route.points.length, 2);
      // ~111 m over 36 s => ~11.1 km/h.
      expect(route.points[1].speedKmh, closeTo(11.1, 0.5));
      expect(route.points[1].tSeconds, closeTo(36, 0.01));
    });

    test('route JSON schema parses hazards and zones', () {
      const String json = '''
{
  "name": "t",
  "points": [{"lat":52.5,"lon":13.4,"t":0,"speedKmh":50,"limitKmh":80}],
  "hazards": [{"lat":52.51,"lon":13.41,"kind":"roadblock"}],
  "zones": [{"id":"z1","limitKmh":90,"startM":0,"endM":500}]
}''';
      final ReplayRoute route = ReplayRoute.fromJsonString(json);
      expect(route.name, 't');
      expect(route.hazards.single.kind, HazardKind.roadblock);
      expect(route.zones.single.limitKmh, 90);
    });
  });
}
