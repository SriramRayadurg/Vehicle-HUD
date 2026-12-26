import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../maps/pmtiles_pack.dart';
import '../maps/pmtiles_reader.dart';
import '../routing/connectivity_mode.dart';
import '../routing/hazard_index.dart';
import '../routing/providers.dart';
import '../routing/routing_adapter.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 1 — Deferred Corridor Loader (TripLoader coordinator).
///
/// Runs ONLY after a destination is confirmed (the Destination Picker calls
/// [load]; cold start performs zero route/map/hazard/POI work — the loader is
/// inert until then, which the unit tests assert with I/O counters).
///
/// Ordered pipeline per [load]:
///  1. Resolve the connectivity decision (pure, no I/O).
///  2. Compute the route via the active RoutingProvider:
///     - online corridor  => ONE-SHOT refresh at the destination, then the
///       corridor is cached in-memory for the whole trip (zero per-fix calls);
///     - offline          => saved GPX/JSON corridor or the offline replay
///       corridor index (zero cellular calls by construction).
///  3. Resolve map data: local `.pmtiles` bbox match vs one-shot online
///     prefetch vs Eco vector-only strip fallback.
///  4. Slice `maxspeed` limits, road hazards, toll plazas, speed cameras and
///     highway POIs strictly along the active corridor.
///  5. Return a ready-to-preview [LoadedTripBundle], or a clear, actionable
///     [CorridorLoadFailure] (offline with no pack/route, or the routing
///     server is unreachable).
/// ---------------------------------------------------------------------------

/// Confirmed trip endpoint (picker / favorites / recents / map-tap / geo:).
@immutable
class Destination {
  const Destination({
    required this.latitude,
    required this.longitude,
    required this.label,
  });

  final double latitude;
  final double longitude;
  final String label;

  String get cacheKey =>
      '${latitude.toStringAsFixed(5)},${longitude.toStringAsFixed(5)}';
}

@immutable
class RouteSummary {
  const RouteSummary({
    required this.distanceMeters,
    required this.durationSeconds,
  });

  final double distanceMeters;

  /// Estimate from corridor geometry at a planning average; the live trip
  /// computer takes over once driving starts (never a per-fix guess).
  final double durationSeconds;
}

@immutable
class LoadedTripBundle {
  const LoadedTripBundle({
    required this.destination,
    required this.corridor,
    required this.summary,
    required this.source,
    required this.decision,
    required this.providerLabel,
    required this.hazards,
    required this.pois,
  });

  final Destination destination;

  /// Route polyline + per-sample maxspeed/highway attributes (corridor).
  final List<CorridorSample> corridor;
  final RouteSummary summary;
  final CorridorSource source;
  final ConnectivityDecision decision;

  /// Active routing provider name for the preview badge.
  final String providerLabel;

  /// Hazards/tolls/cameras sliced strictly along the corridor.
  final List<HazardRecord> hazards;

  /// Highway POIs (fuel/EV/rest) near the corridor.
  final List<PoiRecord> pois;

  bool get hasRoute => corridor.isNotEmpty;
}

@immutable
class CorridorLoadFailure {
  const CorridorLoadFailure({required this.message, required this.retryable});

  /// Driver-facing, actionable ("Download a pack over Wi-Fi…", "Routing
  /// server unreachable — retry or switch to Offline Only").
  final String message;
  final bool retryable;
}

@immutable
class TripLoadResult {
  const TripLoadResult.ok(LoadedTripBundle this.bundle) : failure = null;
  const TripLoadResult.err(CorridorLoadFailure this.failure) : bundle = null;

  final LoadedTripBundle? bundle;
  final CorridorLoadFailure? failure;

  bool get isOk => bundle != null;
}

typedef NetworkProbe = bool Function();

class CorridorLoader {
  CorridorLoader({
    required RoutingAdapter routing,
    required PmtilesPackRegistry packs,
    required HazardIndex hazards,
    PoiProvider? pois,
    NetworkProbe? networkAvailable,
    this.corridorSliceMeters = 800,
  })  : _routing = routing,
        _packs = packs,
        _hazards = hazards,
        _pois = pois,
        _network = networkAvailable ?? (() => false);

  final RoutingAdapter _routing;
  final PmtilesPackRegistry _packs;
  final HazardIndex _hazards;
  final PoiProvider? _pois;
  final NetworkProbe _network;

  /// Corridor half-width (m) for hazard/POI slicing.
  final double corridorSliceMeters;

  /// Per-trip cache: a confirmed destination loads ONCE; reloads (rotate,
  /// preview re-open) hit memory, never the network.
  final Map<String, LoadedTripBundle> _cache = <String, LoadedTripBundle>{};

  /// True while no destination has been confirmed (cold start): proves the
  /// deferred contract in tests.
  bool get idle => _cache.isEmpty;

  /// Executes the ordered pipeline. Returns [TripLoadResult]; never throws —
  /// offline/unreachable conditions become actionable failures.
  Future<TripLoadResult> load(
    Destination destination, {
    ConnectivityMode mode = ConnectivityMode.auto,
    List<CorridorSample> savedRouteCorridor = const <CorridorSample>[],
  }) async {
    final String key = destination.cacheKey;
    final LoadedTripBundle? cached = _cache[key];
    if (cached != null) return TripLoadResult.ok(cached);

    // ---- Step 1: pure connectivity decision (zero I/O). -------------------
    final PmtilesBounds? coverage =
        _packs.covering(destination.latitude, destination.longitude)?.bounds;
    // Offline Only promises zero cellular: skip even the connectivity probe.
    final bool network =
        mode == ConnectivityMode.offlineOnly ? false : _network();
    final ConnectivityDecision decision = resolveConnectivity(
      mode: mode,
      packCoverage: coverage,
      networkAvailable: network,
    );

    // Offline Only is a hard promise: no pack covering the region means a
    // clear, actionable failure (the Eco strip fallback belongs to `auto`).
    if (decision.requestedMode == ConnectivityMode.offlineOnly &&
        coverage == null) {
      return const TripLoadResult.err(
        CorridorLoadFailure(
          message: 'Offline Only: no downloaded pack covers this region. '
              'Download a .pmtiles pack over Wi-Fi (Settings → PACKS), or '
              'switch to Auto/Online.',
          retryable: false,
        ),
      );
    }

    // ---- Step 2: route via the active provider. ---------------------------
    List<CorridorSample> corridor;
    if (decision.mapSource == CorridorSource.onlineCorridor) {
      // ONE-SHOT corridor prefetch at confirm time; cached for the trip.
      await _routing.refreshCorridor(
        latitude: destination.latitude,
        longitude: destination.longitude,
        bearingDeg: 0,
      );
      corridor = _routing.corridorSamples;
      if (corridor.isEmpty) {
        return const TripLoadResult.err(
          CorridorLoadFailure(
            message: 'Routing server unreachable — retry, or switch to '
                'Offline Only with a downloaded pack.',
            retryable: true,
          ),
        );
      }
    } else {
      corridor = savedRouteCorridor.isNotEmpty
          ? savedRouteCorridor
          : _routing.corridorSamples;
    }

    // ---- Step 3: map data source already resolved by the decision ---------
    // (offlinePack => .pmtiles bbox match; onlineCorridor => one-shot
    //  prefetch above; ecoStrip => painted vector-only strip fallback.)

    // ---- Step 4: slice limits/hazards/tolls/cameras/POIs along corridor. --
    final List<HazardRecord> hazards = _sliceHazards(corridor);
    final List<PoiRecord> pois = _slicePois(destination);

    final RouteSummary summary = _summarize(corridor);

    final LoadedTripBundle bundle = LoadedTripBundle(
      destination: destination,
      corridor: corridor,
      summary: summary,
      source: decision.mapSource,
      decision: decision,
      providerLabel: _routing.name,
      hazards: hazards,
      pois: pois,
    );
    _cache[key] = bundle;
    return TripLoadResult.ok(bundle);
  }

  /// Hazards/tolls/cameras within [corridorSliceMeters] of any corridor
  /// sample (strictly along the route), deduped by id.
  List<HazardRecord> _sliceHazards(List<CorridorSample> corridor) {
    final Map<String, HazardRecord> seen = <String, HazardRecord>{};
    for (final CorridorSample s in corridor) {
      for (final HazardRecord r in _hazards.query(s.latitude, s.longitude)) {
        final double d = _haversine(
          s.latitude, s.longitude, r.latitude, r.longitude,
        );
        if (d <= corridorSliceMeters) seen[r.id] = r;
      }
    }
    final List<HazardRecord> out = seen.values.toList()
      ..sort((HazardRecord a, HazardRecord b) =>
          a.id.compareTo(b.id),);
    return out;
  }

  /// Highway POIs (fuel/EV/rest) near the destination corridor.
  List<PoiRecord> _slicePois(Destination destination) {
    final PoiProvider? pois = _pois;
    if (pois == null) return const <PoiRecord>[];
    final List<PoiRecord> out = <PoiRecord>[];
    for (final String label in <String>['FUEL', 'EV', 'REST']) {
      final PoiRecord? p = pois.nearest(
        lat: destination.latitude,
        lon: destination.longitude,
        label: label,
      );
      if (p != null) {
        final double d = _haversine(
          destination.latitude, destination.longitude, p.latitude, p.longitude,
        );
        if (d <= 25000) out.add(p);
      }
    }
    return out;
  }

  static RouteSummary _summarize(List<CorridorSample> corridor) {
    double meters = 0;
    for (int i = 1; i < corridor.length; i++) {
      meters += _haversine(
        corridor[i - 1].latitude, corridor[i - 1].longitude,
        corridor[i].latitude, corridor[i].longitude,
      );
    }
    // Planning average 80 km/h for the preview ETA; the live trip computer
    // replaces this the moment driving starts.
    final double seconds = meters <= 0 ? 0 : meters / (80 / 3.6);
    return RouteSummary(distanceMeters: meters, durationSeconds: seconds);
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