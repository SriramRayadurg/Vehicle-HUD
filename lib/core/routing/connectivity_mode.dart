import 'package:flutter/foundation.dart';

import '../maps/pmtiles_reader.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 1 — Connectivity Mode state machine.
///
/// Three user-selectable modes (default `auto`), resolved into a deterministic
/// [ConnectivityDecision] BEFORE any I/O happens:
///  * `offlineOnly` — zero cellular calls, period: local Wi-Fi `.pmtiles`
///    packs, offline routing/GPX data, hazard geohash bundles and POI indexes
///    only. No pack covering the corridor => Eco vector-only strip.
///  * `online` — queries the configured OSM endpoints (Valhalla/GraphHopper
///    routing, Photon/Nominatim geocoding) and prefetches the lightweight 2D
///    vector corridor ONCE at destination confirmation, caching it locally so
///    driving makes zero per-fix network calls.
///  * `auto` (default) — local packs whenever they cover the route bounding
///    box; else online corridor when a connection is available; else Eco
///    vector-only strip.
///
/// The decision is a pure function (unit-tested matrix) so the Destination
/// Picker and the CorridorLoader never disagree about which mode is active.
/// ---------------------------------------------------------------------------

enum ConnectivityMode { auto, offlineOnly, online }

/// Where the map/route data for the confirmed trip actually comes from.
enum CorridorSource { offlinePack, onlineCorridor, ecoStrip }

@immutable
class ConnectivityDecision {
  const ConnectivityDecision({
    required this.requestedMode,
    required this.effectiveMode,
    required this.mapSource,
    required this.networkAvailable,
    required this.rationale,
  });

  /// What the user selected (or the default).
  final ConnectivityMode requestedMode;

  /// The mode the loader actually executes (offline fallbacks collapse to
  /// `offlineOnly`).
  final ConnectivityMode effectiveMode;

  /// Map/route data source for this trip.
  final CorridorSource mapSource;

  final bool networkAvailable;

  /// Short, driver-facing explanation shown in the picker / preview badge.
  final String rationale;

  /// True only when this decision may touch the network (once, at confirm).
  bool get usesNetwork =>
      mapSource == CorridorSource.onlineCorridor && networkAvailable;
}

/// Pure resolution of the connectivity state machine. No I/O here.
ConnectivityDecision resolveConnectivity({
  required ConnectivityMode mode,
  required PmtilesBounds? packCoverage,
  required bool networkAvailable,
}) {
  final bool hasPack = packCoverage != null;

  switch (mode) {
    case ConnectivityMode.offlineOnly:
      return ConnectivityDecision(
        requestedMode: mode,
        effectiveMode: ConnectivityMode.offlineOnly,
        mapSource: hasPack ? CorridorSource.offlinePack : CorridorSource.ecoStrip,
        networkAvailable: false,
        rationale: hasPack
            ? 'Offline Only: local pack covers the corridor — zero cellular calls.'
            : 'Offline Only: no pack covers this region — Eco vector strip, zero cellular calls.',
      );

    case ConnectivityMode.online:
      if (networkAvailable) {
        return ConnectivityDecision(
          requestedMode: mode,
          effectiveMode: ConnectivityMode.online,
          mapSource: CorridorSource.onlineCorridor,
          networkAvailable: true,
          rationale: 'Online: one-shot corridor prefetch, cached for the trip.',
        );
      }
      return ConnectivityDecision(
        requestedMode: mode,
        effectiveMode: ConnectivityMode.offlineOnly,
        mapSource: hasPack ? CorridorSource.offlinePack : CorridorSource.ecoStrip,
        networkAvailable: false,
        rationale: hasPack
            ? 'Online requested but offline — using local pack.'
            : 'Online requested but offline, no pack — Eco vector strip.',
      );

    case ConnectivityMode.auto:
      if (hasPack) {
        return ConnectivityDecision(
          requestedMode: mode,
          effectiveMode: ConnectivityMode.offlineOnly,
          mapSource: CorridorSource.offlinePack,
          networkAvailable: networkAvailable,
          rationale: 'Auto: local pack covers the corridor — offline, zero cellular calls.',
        );
      }
      if (networkAvailable) {
        return ConnectivityDecision(
          requestedMode: mode,
          effectiveMode: ConnectivityMode.online,
          mapSource: CorridorSource.onlineCorridor,
          networkAvailable: true,
          rationale: 'Auto: no pack — one-shot online corridor prefetch.',
        );
      }
      return ConnectivityDecision(
        requestedMode: mode,
        effectiveMode: ConnectivityMode.offlineOnly,
        mapSource: CorridorSource.ecoStrip,
        networkAvailable: false,
        rationale: 'Auto: completely offline with no pack — Eco vector strip.',
      );
  }
}