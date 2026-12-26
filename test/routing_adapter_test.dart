import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/routing/routing_adapter.dart';
import 'package:windshield_hud/hud/settings/settings_model.dart';

/// Valhalla-shaped fixture: route meta + edge attributes with maxspeed/highway.
const String _valhallaFixture = '''
{
  "trip": {"length": 1200},
  "legs": [
    {"summary": {"length": 1200, "time": 60},
     "maneuvers": [{"street_names": ["A9"], "type": 0}]}
  ],
  "edges": [
    {"lat": 52.50, "lon": 13.40, "max_speed": 120, "highway": "motorway",
     "name": "A9"},
    {"lat": 52.51, "lon": 13.41, "maxspeed": 80, "road_class": "trunk"}
  ]
}
''';

/// GraphHopper-shaped fixture (different key spellings, same semantics).
const String _graphhopperFixture = '''
{
  "paths": [
    {"annotations": [
      {"lat": 52.50, "lon": 13.40, "speed_limit": 100, "road_class": "primary"}
    ]}
  ]
}
''';

void main() {
  group('offline replay adapter (default)', () {
    final OfflineReplayRoutingAdapter adapter =
        OfflineReplayRoutingAdapter(samples: const <CorridorSample>[
      CorridorSample(
        latitude: 52.50, longitude: 13.40, speedLimitKmh: 120,
        roadClass: 'motorway',
      ),
      CorridorSample(latitude: 52.90, longitude: 13.90),
    ],);

    test('serves corridor limits synchronously, zero I/O', () {
      expect(adapter.speedLimitAt(52.5001, 13.4001), 120);
      expect(adapter.roadClassAt(52.5, 13.4), 'motorway');
    });

    test('outside corridor radius => null (badge hides, never guesses)', () {
      expect(adapter.speedLimitAt(53.5, 14.5), isNull);
    });

    test('samples without limits are skipped for limit queries', () {
      // 52.90/13.90 has no limit: nearest-with-limit is still far => null.
      expect(adapter.speedLimitAt(52.89, 13.89), isNull);
    });
  });

  group('defensive OSM JSON extraction', () {
    test('parses maxspeed/maxspeed/speed_limit + highway/road_class', () {
      final List<CorridorSample> samples =
          extractCorridorSamples(jsonDecode(_valhallaFixture));
      expect(samples, hasLength(2));
      expect(samples[0].speedLimitKmh, 120);
      expect(samples[0].roadClass, 'motorway');
      expect(samples[1].speedLimitKmh, 80);
      expect(samples[1].roadClass, 'trunk');
    });

    test('GraphHopper key spellings parse too', () {
      final List<CorridorSample> samples =
          extractCorridorSamples(jsonDecode(_graphhopperFixture));
      expect(samples, hasLength(1));
      expect(samples.single.speedLimitKmh, 100);
      expect(samples.single.roadClass, 'primary');
    });

    test('fixtures without speed data yield no samples (never guessed)', () {
      expect(extractCorridorSamples(jsonDecode('{"legs":[]}')), isEmpty);
    });
  });

  group('Valhalla adapter', () {
    test('builds /route?json= URL with costing=auto', () {
      final ValhallaRoutingAdapter a =
          ValhallaRoutingAdapter(baseUrl: 'https://valhalla.example/');
      final String url = a.buildUrl(52.5, 13.4, 90);
      expect(url, startsWith('https://valhalla.example/route?json='));
      final String jsonPart = Uri.decodeComponent(url.split('json=').last);
      expect(jsonDecode(jsonPart)['costing'], 'auto');
    });

    test('refresh parses corridor; limits resolve near samples only',
        () async {
      final ValhallaRoutingAdapter a = ValhallaRoutingAdapter(
        baseUrl: 'https://valhalla.example',
        get: (String url) async => _valhallaFixture,
      );
      await a.refreshCorridor(latitude: 52.5, longitude: 13.4, bearingDeg: 0);
      expect(a.refreshCount, 1);
      expect(a.speedLimitAt(52.5, 13.4), 120);
      expect(a.speedLimitAt(53.5, 14.5), isNull);
    });

    test('network failure keeps previous corridor, never throws', () async {
      int calls = 0;
      final ValhallaRoutingAdapter a = ValhallaRoutingAdapter(
        baseUrl: 'https://valhalla.example',
        get: (String url) async {
          calls++;
          return calls == 1 ? _valhallaFixture : null;
        },
      );
      await a.refreshCorridor(latitude: 52.5, longitude: 13.4, bearingDeg: 0);
      // Move far enough to bypass the distance gate, but the server fails.
      await a.refreshCorridor(latitude: 52.6, longitude: 13.4, bearingDeg: 0);
      expect(a.refreshCount, 2);
      expect(a.speedLimitAt(52.5, 13.4), 120); // previous corridor kept
    });

    test('malformed payload keeps previous corridor', () async {
      final ValhallaRoutingAdapter a = ValhallaRoutingAdapter(
        baseUrl: 'https://valhalla.example',
        get: (String url) async => '{not json',
      );
      await a.refreshCorridor(latitude: 52.5, longitude: 13.4, bearingDeg: 0);
      expect(a.corridor, isEmpty);
    });
  });

  group('radio discipline (throttle + distance gate)', () {
    test('no per-fix refresh: same spot within interval => one request',
        () async {
      DateTime now = DateTime.utc(2026, 1, 1, 12);
      int calls = 0;
      final ValhallaRoutingAdapter a = ValhallaRoutingAdapter(
        baseUrl: 'https://valhalla.example',
        get: (String url) async {
          calls++;
          return _valhallaFixture;
        },
        clock: () => now,
      );
      for (int i = 0; i < 50; i++) {
        await a.refreshCorridor(
            latitude: 52.5 + i * 1e-6, longitude: 13.4, bearingDeg: 0,);
      }
      expect(calls, 1);
      // Advance past the interval => next refresh allowed.
      now = now.add(const Duration(seconds: 31));
      await a.refreshCorridor(latitude: 52.5, longitude: 13.4, bearingDeg: 0);
      expect(calls, 2);
    });

    test('large move bypasses the interval gate', () async {
      int calls = 0;
      final ValhallaRoutingAdapter a = ValhallaRoutingAdapter(
        baseUrl: 'https://valhalla.example',
        get: (String url) async {
          calls++;
          return _valhallaFixture;
        },
      );
      await a.refreshCorridor(latitude: 52.5, longitude: 13.4, bearingDeg: 0);
      await a.refreshCorridor(latitude: 52.55, longitude: 13.4, bearingDeg: 0);
      expect(calls, 2); // ~5.5 km moved => refresh even at t=0
    });
  });

  group('GraphHopper adapter', () {
    test('builds point/profile URL and parses fixtures', () async {
      final GraphHopperRoutingAdapter a = GraphHopperRoutingAdapter(
        baseUrl: 'https://graph.example',
        get: (String url) async => _graphhopperFixture,
      );
      final String url = a.buildUrl(52.5, 13.4, 0);
      expect(url, contains('profile=car'));
      expect(url, contains('point=52.5,13.4'));
      await a.refreshCorridor(latitude: 52.5, longitude: 13.4, bearingDeg: 0);
      expect(a.speedLimitAt(52.5, 13.4), 100);
    });
  });

  group('commercial stub', () {
    test('inert without key: no I/O, no data, no crash', () async {
      const CommercialRoutingStub stub =
          CommercialRoutingStub(apiKey: '');
      expect(stub.isConfigured, isFalse);
      expect(stub.speedLimitAt(52.5, 13.4), isNull);
      await stub.refreshCorridor(
          latitude: 52.5, longitude: 13.4, bearingDeg: 0,);
    });

    test('configured flag follows the key', () {
      expect(const CommercialRoutingStub(apiKey: 'k').isConfigured, isTrue);
    });
  });

  group('buildRoutingAdapter factory', () {
    test('empty URLs fall back to the zero-key offline default', () {
      expect(
        buildRoutingAdapter(provider: RoutingProviderId.valhalla),
        isA<OfflineReplayRoutingAdapter>(),
      );
      expect(
        buildRoutingAdapter(provider: RoutingProviderId.graphhopper),
        isA<OfflineReplayRoutingAdapter>(),
      );
      expect(
        buildRoutingAdapter(
            provider: RoutingProviderId.valhalla, valhallaUrl: 'https://v',),
        isA<ValhallaRoutingAdapter>(),
      );
      expect(
        buildRoutingAdapter(provider: RoutingProviderId.commercial),
        isA<CommercialRoutingStub>(),
      );
    });
  });

  group('settings persistence', () {
    test('routing fields round-trip; default is offlineReplay', () {
      const HudSettings base = HudSettings();
      expect(base.routingProvider, RoutingProviderId.offlineReplay);
      final HudSettings updated = base.copyWith(
        routingProvider: RoutingProviderId.graphhopper,
        graphhopperUrl: 'https://graph.example',
        commercialKey: 'secret',
      );
      final HudSettings parsed =
          HudSettings.fromJsonString(updated.toJsonString());
      expect(parsed.routingProvider, RoutingProviderId.graphhopper);
      expect(parsed.graphhopperUrl, 'https://graph.example');
      expect(parsed.commercialKey, 'secret');
      // Legacy v1 payloads keep the zero-key default.
      final HudSettings legacy = HudSettings.fromJson(<String, Object?>{'v': 1});
      expect(legacy.routingProvider, RoutingProviderId.offlineReplay);
    });
  });
}