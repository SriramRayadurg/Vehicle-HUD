import 'package:flutter_test/flutter_test.dart';
import 'package:windshield_hud/core/maps/pmtiles_pack.dart';
import 'package:windshield_hud/core/maps/pmtiles_reader.dart';
import 'package:windshield_hud/core/routing/connectivity_mode.dart';
import 'package:windshield_hud/core/routing/hazard_index.dart';
import 'package:windshield_hud/core/routing/providers.dart';
import 'package:windshield_hud/core/routing/routing_adapter.dart';
import 'package:windshield_hud/core/trip/corridor_loader.dart';
import 'package:windshield_hud/hud/renderer/hud_state.dart';

const PmtilesBounds _berlin = PmtilesBounds(
  westLon: 13.0, southLat: 52.3, eastLon: 13.8, northLat: 52.7,
);

const Destination _dest = Destination(
  latitude: 52.5, longitude: 13.4, label: 'Brandenburg Gate',
);

const String _fixture = '''
{
  "edges": [
    {"lat": 52.50, "lon": 13.40, "max_speed": 120, "highway": "motorway"},
    {"lat": 52.52, "lon": 13.42, "max_speed": 100, "highway": "motorway"},
    {"lat": 52.54, "lon": 13.44, "max_speed": 80, "highway": "trunk"}
  ]
}
''';

PmtilesPackRegistry _registryWithBerlin() => PmtilesPackRegistry(
      initial: <PmtilesPackInfo>[
        PmtilesPackInfo(
          id: 'berlin', name: 'Berlin', path: '/x', sizeBytes: 1,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
          bounds: _berlin, checksumSha256: 'a',
        ),
      ],
    );

HazardIndex _indexWith(HazardRecord a, [HazardRecord? b]) =>
    HazardIndex(<HazardRecord>[a, if (b != null) b]);

void main() {
  group('connectivity state machine (pure matrix)', () {
    test('auto prefers local packs over network', () {
      final ConnectivityDecision d = resolveConnectivity(
        mode: ConnectivityMode.auto, packCoverage: _berlin, networkAvailable: true,
      );
      expect(d.mapSource, CorridorSource.offlinePack);
      expect(d.effectiveMode, ConnectivityMode.offlineOnly);
      expect(d.usesNetwork, isFalse);
    });

    test('auto falls back to one-shot online corridor when no pack', () {
      final ConnectivityDecision d = resolveConnectivity(
        mode: ConnectivityMode.auto, packCoverage: null, networkAvailable: true,
      );
      expect(d.mapSource, CorridorSource.onlineCorridor);
      expect(d.usesNetwork, isTrue);
    });

    test('auto drops cleanly to Eco strip when offline with no pack', () {
      final ConnectivityDecision d = resolveConnectivity(
        mode: ConnectivityMode.auto, packCoverage: null, networkAvailable: false,
      );
      expect(d.mapSource, CorridorSource.ecoStrip);
      expect(d.usesNetwork, isFalse);
    });

    test('offline only never uses network even when available', () {
      final ConnectivityDecision d1 = resolveConnectivity(
        mode: ConnectivityMode.offlineOnly, packCoverage: _berlin, networkAvailable: true,
      );
      expect(d1.mapSource, CorridorSource.offlinePack);
      expect(d1.usesNetwork, isFalse);
      final ConnectivityDecision d2 = resolveConnectivity(
        mode: ConnectivityMode.offlineOnly, packCoverage: null, networkAvailable: true,
      );
      expect(d2.mapSource, CorridorSource.ecoStrip);
    });

    test('online prefetches when connected; degrades with actionable note', () {
      final ConnectivityDecision on = resolveConnectivity(
        mode: ConnectivityMode.online, packCoverage: null, networkAvailable: true,
      );
      expect(on.mapSource, CorridorSource.onlineCorridor);
      final ConnectivityDecision offPack = resolveConnectivity(
        mode: ConnectivityMode.online, packCoverage: _berlin, networkAvailable: false,
      );
      expect(offPack.mapSource, CorridorSource.offlinePack);
      expect(offPack.rationale, contains('offline'));
      final ConnectivityDecision offEco = resolveConnectivity(
        mode: ConnectivityMode.online, packCoverage: null, networkAvailable: false,
      );
      expect(offEco.mapSource, CorridorSource.ecoStrip);
    });
  });

  group('bounding-box PMTiles matching', () {
    test('covering() matches destination inside pack bounds only', () {
      final PmtilesPackRegistry r = _registryWithBerlin();
      expect(r.covering(52.5, 13.4), isNotNull);
      expect(r.covering(53.2, 13.4), isNull);
      expect(r.covering(52.5, 14.2), isNull);
    });
  });

  group('deferred loading (cold start performs zero fetches)', () {
    test('loader is inert until load(): zero I/O at construction', () async {
      int networkProbes = 0;
      int httpCalls = 0;
      final CorridorLoader loader = CorridorLoader(
        routing: ValhallaRoutingAdapter(
          baseUrl: 'https://valhalla.example',
          get: (String url) async {
            httpCalls++;
            return _fixture;
          },
        ),
        packs: _registryWithBerlin(),
        hazards: _indexWith(
          const HazardRecord(
            id: 'h1', kind: HazardKind.speedBump,
            latitude: 52.51, longitude: 13.41,
          ),
        ),
        networkAvailable: () {
          networkProbes++;
          return true;
        },
      );
      expect(loader.idle, isTrue);
      expect(networkProbes, 0);
      expect(httpCalls, 0);
    });

    test('offline-only without pack => actionable failure, zero network',
        () async {
      int networkProbes = 0;
      final CorridorLoader loader = CorridorLoader(
        routing: OfflineReplayRoutingAdapter(samples: const <CorridorSample>[]),
        packs: PmtilesPackRegistry(),
        hazards: HazardIndex(const <HazardRecord>[]),
        networkAvailable: () {
          networkProbes++;
          return true;
        },
      );
      final TripLoadResult result =
          await loader.load(_dest, mode: ConnectivityMode.offlineOnly);
      expect(result.isOk, isFalse);
      expect(result.failure!.message, contains('Offline Only'));
      expect(result.failure!.retryable, isFalse);
      expect(networkProbes, 0);
    });
  });

  group('ordered corridor pipeline', () {
    test('offline pack + saved route: bundle without any HTTP call', () async {
      const int httpCalls = 0;
      final CorridorLoader loader = CorridorLoader(
        routing: OfflineReplayRoutingAdapter(samples: const <CorridorSample>[]),
        packs: _registryWithBerlin(),
        hazards: _indexWith(
          const HazardRecord(
            id: 'near', kind: HazardKind.tollPlaza,
            latitude: 52.52, longitude: 13.42,
          ),
          const HazardRecord(
            id: 'far', kind: HazardKind.roadblock,
            latitude: 53.10, longitude: 13.90,
          ),
        ),
        pois: OfflinePoiProvider(pois: const <PoiRecord>[
          PoiRecord(
            id: 'fuel1', label: 'FUEL',
            latitude: 52.51, longitude: 13.41,
          ),
          PoiRecord(
            id: 'fuel2', label: 'FUEL',
            latitude: 53.90, longitude: 14.90,
          ),
        ],),
        networkAvailable: () => false,
      );
      final TripLoadResult result = await loader.load(
        _dest,
        mode: ConnectivityMode.offlineOnly,
        savedRouteCorridor: const <CorridorSample>[
          CorridorSample(
            latitude: 52.50, longitude: 13.40, speedLimitKmh: 120,
            roadClass: 'motorway',
          ),
          CorridorSample(
            latitude: 52.52, longitude: 13.42, speedLimitKmh: 100,
            roadClass: 'motorway',
          ),
        ],
      );
      expect(result.isOk, isTrue);
      final LoadedTripBundle b = result.bundle!;
      expect(b.source, CorridorSource.offlinePack);
      expect(b.hasRoute, isTrue);
      expect(b.summary.distanceMeters, greaterThan(0));
      // Hazards strictly along the corridor only.
      expect(b.hazards.map((HazardRecord h) => h.id), <String>['near']);
      // POIs within 25 km only.
      expect(b.pois.map((PoiRecord p) => p.id), <String>['fuel1']);
      expect(httpCalls, 0);
    });

    test('online: one-shot prefetch, then trip cache (no per-fix calls)',
        () async {
      int httpCalls = 0;
      final CorridorLoader loader = CorridorLoader(
        routing: ValhallaRoutingAdapter(
          baseUrl: 'https://valhalla.example',
          get: (String url) async {
            httpCalls++;
            return _fixture;
          },
        ),
        packs: PmtilesPackRegistry(),
        hazards: HazardIndex(const <HazardRecord>[]),
        networkAvailable: () => true,
      );
      final TripLoadResult first =
          await loader.load(_dest, mode: ConnectivityMode.online);
      expect(first.isOk, isTrue);
      expect(first.bundle!.source, CorridorSource.onlineCorridor);
      expect(first.bundle!.corridor, hasLength(3));
      expect(httpCalls, 1); // exactly one prefetch at confirm

      // Reload (preview re-open / rotation): served from trip cache.
      final TripLoadResult second =
          await loader.load(_dest, mode: ConnectivityMode.online);
      expect(second.isOk, isTrue);
      expect(httpCalls, 1); // zero additional network for the trip
    });

    test('online but server unreachable => retryable actionable failure',
        () async {
      final CorridorLoader loader = CorridorLoader(
        routing: ValhallaRoutingAdapter(
          baseUrl: 'https://valhalla.example',
          get: (String url) async => null,
        ),
        packs: PmtilesPackRegistry(),
        hazards: HazardIndex(const <HazardRecord>[]),
        networkAvailable: () => true,
      );
      final TripLoadResult result =
          await loader.load(_dest, mode: ConnectivityMode.online);
      expect(result.isOk, isFalse);
      expect(result.failure!.retryable, isTrue);
      expect(result.failure!.message, contains('unreachable'));
    });

    test('online while offline degrades to pack/eco without HTTP', () async {
      int httpCalls = 0;
      final CorridorLoader loader = CorridorLoader(
        routing: ValhallaRoutingAdapter(
          baseUrl: 'https://valhalla.example',
          get: (String url) async {
            httpCalls++;
            return _fixture;
          },
        ),
        packs: _registryWithBerlin(),
        hazards: HazardIndex(const <HazardRecord>[]),
        networkAvailable: () => false,
      );
      final TripLoadResult result = await loader.load(_dest);
      expect(result.isOk, isTrue);
      expect(result.bundle!.source, CorridorSource.offlinePack);
      expect(result.bundle!.decision.effectiveMode, ConnectivityMode.offlineOnly);
      expect(httpCalls, 0);
    });
  });
}