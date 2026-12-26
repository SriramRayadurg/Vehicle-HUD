import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/routing/avg_speed_zones.dart';
import 'package:windshield_hud/core/routing/fatigue_reminder.dart';
import 'package:windshield_hud/core/routing/hazard_index.dart';
import 'package:windshield_hud/core/routing/turn_state_machine.dart';
import 'package:windshield_hud/hud/renderer/hud_state.dart';

void main() {
  final DateTime t0 = DateTime.utc(2026, 1, 1, 12);

  group('turn state machine', () {
    test('arms at 800 m, executes on heading spike, hands over', () {
      final TurnStateMachine m = TurnStateMachine();
      // Beyond arm distance: idle.
      expect(
        m.update(TurnUpdate(
          timestamp: t0,
          distanceMeters: 900,
          direction: TurnDirection.right,
          headingDeltaDegPerSec: 1,
        ),),
        isNull,
      );
      // Within arm distance: armed countdown visible.
      final NextTurn? armed = m.update(TurnUpdate(
        timestamp: t0.add(const Duration(seconds: 1)),
        distanceMeters: 700,
        direction: TurnDirection.right,
        headingDeltaDegPerSec: 1,
      ),);
      expect(armed, isNotNull);
      expect(armed!.direction, TurnDirection.right);
      expect(m.burstCandidate, isTrue);
      // Heading spike => executing.
      m.update(TurnUpdate(
        timestamp: t0.add(const Duration(seconds: 20)),
        distanceMeters: 100,
        direction: TurnDirection.right,
        headingDeltaDegPerSec: 20,
      ),);
      expect(m.phase, TurnPhase.executing);
      // Passed => reset for the next maneuver.
      m.update(TurnUpdate(
        timestamp: t0.add(const Duration(seconds: 30)),
        distanceMeters: 0,
        direction: TurnDirection.right,
        headingDeltaDegPerSec: 5,
      ),);
      expect(m.phase, TurnPhase.none);
    });

    test('lost routing maneuver resets the machine', () {
      final TurnStateMachine m = TurnStateMachine();
      m.update(TurnUpdate(
        timestamp: t0,
        distanceMeters: 500,
        direction: TurnDirection.left,
        headingDeltaDegPerSec: 0,
      ),);
      expect(m.phase, TurnPhase.armed);
      m.update(TurnUpdate(
        timestamp: t0.add(const Duration(seconds: 1)),
        distanceMeters: null,
        headingDeltaDegPerSec: 0,
      ),);
      expect(m.phase, TurnPhase.none);
    });
  });

  group('geohash index', () {
    test('encoding is deterministic and locality-preserving', () {
      final String a = encodeGeohash(52.5200, 13.4050, precision: 6);
      final String b = encodeGeohash(52.5200, 13.4050, precision: 6);
      final String c = encodeGeohash(52.5201, 13.4051, precision: 6);
      expect(a, b);
      expect(a.substring(0, 4), c.substring(0, 4)); // neighbours share prefix
    });

    test('query finds hazards in cell + neighbors, misses far ones', () {
      final HazardIndex index = HazardIndex(<HazardRecord>[
        const HazardRecord(
          id: 'near',
          kind: HazardKind.speedBump,
          latitude: 52.5200,
          longitude: 13.4050,
        ),
        const HazardRecord(
          id: 'far',
          kind: HazardKind.tollPlaza,
          latitude: 53.5200,
          longitude: 14.4050,
        ),
      ]);
      final List<HazardRecord> found = index.query(52.5200, 13.4050);
      expect(found.map((HazardRecord r) => r.id), contains('near'));
      expect(found.map((HazardRecord r) => r.id), isNot(contains('far')));
      expect(index.length, 2);
    });
  });

  group('lead-time alerts', () {
    test('critical lead scales with speed and honors minimums', () {
      // 100 km/h: 8 s = 222 m -> min 250 m wins.
      expect(HazardAlertEngine.leadMeters(HazardSeverity.critical, 100), 250);
      // 140 km/h: 8 s = 311 m > min.
      expect(HazardAlertEngine.leadMeters(HazardSeverity.critical, 140),
          closeTo(311.1, 1),);
      // Info (toll): 10 s, min 400 m.
      expect(HazardAlertEngine.leadMeters(HazardSeverity.info, 100), 400);
    });

    test('alerts fire inside lead distance only', () {
      final HazardIndex index = HazardIndex(<HazardRecord>[
        const HazardRecord(
          id: 'block',
          kind: HazardKind.roadblock,
          latitude: 52.5200,
          longitude: 13.4100, // ~330 m east of query point
        ),
      ]);
      final HazardAlertEngine engine = HazardAlertEngine(index: index);
      // ~338 m ahead at 100 km/h => outside the 250 m critical lead.
      expect(
        engine.alertsAt(lat: 52.5200, lon: 13.4050, speedKmh: 100),
        isEmpty,
      );
      // Closer => alert fires.
      expect(
        engine.alertsAt(lat: 52.5200, lon: 13.4085, speedKmh: 100),
        isNotEmpty,
      );
    });
  });

  group('average-speed zones', () {
    test('running average and over-limit verdict on exit', () {
      final AvgSpeedZoneTracker tracker = AvgSpeedZoneTracker(
        zones: const <SpeedZone>[
          SpeedZone(id: 'z', limitKmh: 100, startMeters: 0, endMeters: 1000),
        ],
      );
      tracker.update(routeMeters: 0, speedKmh: 120, now: t0);
      // Live chip while inside.
      final AvgSpeedZone? live = tracker.update(
        routeMeters: 500,
        speedKmh: 120,
        now: t0.add(const Duration(seconds: 15)),
      );
      expect(live, isNotNull);
      expect(live!.limitKmh, 100);
      // Exit after 30 s over 1 km => avg 120 km/h => OVER.
      tracker.update(
        routeMeters: 1000,
        speedKmh: 120,
        now: t0.add(const Duration(seconds: 30)),
      );
      final ZoneVerdict v = tracker.completedVerdicts.single;
      expect(v.overLimit, isTrue);
      expect(v.runningAverageKmh, closeTo(120, 0.001));
    });

    test('compliant traversal does not flag', () {
      final AvgSpeedZoneTracker tracker = AvgSpeedZoneTracker(
        zones: const <SpeedZone>[
          SpeedZone(id: 'z', limitKmh: 100, startMeters: 0, endMeters: 1000),
        ],
      );
      tracker.update(routeMeters: 0, speedKmh: 96, now: t0);
      tracker.update(
        routeMeters: 1000,
        speedKmh: 96,
        now: t0.add(const Duration(seconds: 40)),
      );
      expect(tracker.completedVerdicts.single.overLimit, isFalse);
    });
  });

  group('fatigue reminder', () {
    test('fires at 2 h continuous driving, resets on acknowledge', () {
      final FatigueReminder f = FatigueReminder();
      DateTime now = t0;
      bool fired = false;
      // 241 samples x 30 s = 2 h of driving (first sample anchors).
      for (int i = 0; i < 241 && !fired; i++) {
        now = now.add(const Duration(seconds: 30));
        fired = f.update(speedKmh: 90, now: now);
      }
      expect(fired, isTrue);
      expect(f.due, isTrue);
      f.acknowledge(now);
      expect(f.due, isFalse);
      expect(f.continuousDriving, Duration.zero);
    });

    test('a 6-minute stop counts as a break', () {
      final FatigueReminder f = FatigueReminder();
      DateTime now = t0;
      for (int i = 0; i < 11; i++) {
        now = now.add(const Duration(seconds: 30));
        f.update(speedKmh: 90, now: now); // 5 min driving (first anchors)
      }
      expect(f.continuousDriving.inMinutes, 5);
      // Stop for 6 minutes.
      for (int i = 0; i < 12; i++) {
        now = now.add(const Duration(seconds: 30));
        f.update(speedKmh: 0, now: now);
      }
      expect(f.continuousDriving, Duration.zero);
    });
  });
}
