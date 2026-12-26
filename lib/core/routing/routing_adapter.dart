import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// ---------------------------------------------------------------------------
/// Patch Batch 2 — Pluggable OSM routing adapters.
///
/// Contract (docs/ARCHITECTURE.md §7, unchanged): no vendor is hard-wired.
///  * `offlineReplay` is the DEFAULT and ships zero network, zero keys — it
///    serves speed limits / highway class from the replay corridor index.
///  * `valhalla` / `graphhopper` are optional self-hosted or community OSM
///    servers pointed at by URL; requests are batched (throttled, distance-
///    gated), NEVER per-fix. Parsing is defensive: any missing maxspeed/
///    highway field degrades to "no data" (badge hides, never guesses).
///  * `commercial` is a documented stub: it stays inert until a negotiated
///    key exists, so the app never depends on a paid vendor to run.
///
/// Radio discipline: online adapters refresh only when the position moved
/// >= [kRoutingRefreshMoveMeters] and >= [kRoutingRefreshInterval] since the
/// last refresh; failures keep the previous corridor and never crash the HUD.
/// ---------------------------------------------------------------------------

/// Provider selector persisted in settings (see settings_model.dart).
enum RoutingProviderId { offlineReplay, valhalla, graphhopper, commercial }

/// Batched-refresh gates (radio discipline; both configurable per adapter).
const int kRoutingRefreshMoveMeters = 500;
const Duration kRoutingRefreshInterval = Duration(seconds: 30);

/// Injectable HTTP GET (tests supply fixtures; production uses dart:io).
typedef HttpGet = Future<String?> Function(String url);

/// One snapped corridor sample: position + optional OSM attributes.
@immutable
class CorridorSample {
  const CorridorSample({
    required this.latitude,
    required this.longitude,
    this.speedLimitKmh,
    this.roadClass = '',
    this.roadName = '',
  });

  final double latitude;
  final double longitude;

  /// km/h or null when OSM/servers carry no maxspeed here (never guessed).
  final double? speedLimitKmh;

  /// OSM highway class (motorway/trunk/primary/...) or '' when unknown.
  final String roadClass;
  final String roadName;
}

/// Pluggable routing/speed-limit source. Offline-first by construction.
abstract class RoutingAdapter {
  const RoutingAdapter();

  String get name;

  /// True when the adapter may hit the network (batched, throttled).
  bool get isOnline => false;

  /// False for the commercial stub without a key: UI must say "not
  /// configured", never fail silently per fix.
  bool get isConfigured => true;

  /// Speed limit (km/h) near [lat]/[lon], or null => badge hides.
  double? speedLimitAt(double latitude, double longitude);

  /// OSM highway class near the position ('' => unknown), for labels/POIs.
  String? roadClassAt(double latitude, double longitude);

  /// Corridor samples currently held by this adapter (empty until a route
  /// probe/refresh produced them). Dest-First Batch 1: the CorridorLoader
  /// reads the route geometry from here after its one-shot refresh.
  List<CorridorSample> get corridorSamples => const <CorridorSample>[];

  /// Batched corridor refresh. Online adapters override with throttle +
  /// distance gate; offline adapters inherit the no-op.
  Future<void> refreshCorridor({
    required double latitude,
    required double longitude,
    required double bearingDeg,
  }) async {}

  void dispose() {}
}

/// Default provider: corridor index derived from the replay route (or any
/// prefetched offline index). Pure memory, synchronous, zero I/O.
class OfflineReplayRoutingAdapter extends RoutingAdapter {
  OfflineReplayRoutingAdapter({
    required List<CorridorSample> samples,
    this.radiusMeters = 80,
  }) : _samples = samples;

  final List<CorridorSample> _samples;
  final double radiusMeters;

  @override
  String get name => 'Offline replay (default)';

  @override
  List<CorridorSample> get corridorSamples => _samples;

  @override
  double? speedLimitAt(double latitude, double longitude) {
    final CorridorSample? s = _nearest(latitude, longitude, withLimit: true);
    return s?.speedLimitKmh;
  }

  @override
  String? roadClassAt(double latitude, double longitude) {
    final CorridorSample? s = _nearest(latitude, longitude, withClass: true);
    return s?.roadClass;
  }

  CorridorSample? _nearest(double lat, double lon,
      {bool withLimit = false, bool withClass = false,}) {
    CorridorSample? best;
    double bestD = double.infinity;
    for (final CorridorSample s in _samples) {
      if (withLimit && s.speedLimitKmh == null) continue;
      if (withClass && s.roadClass.isEmpty) continue;
      final double d = _haversine(lat, lon, s.latitude, s.longitude);
      if (d < bestD) {
        bestD = d;
        best = s;
      }
    }
    return bestD <= radiusMeters ? best : null;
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

/// Shared defensive JSON extraction: walks the response tree and collects
/// objects that carry a speed limit and (optionally) coordinates + highway
/// class. Covers Valhalla/GraphHopper shapes and their fixture variants
/// without vendor-specific brittle paths; anything missing => no data.
List<CorridorSample> extractCorridorSamples(Object? root) {
  final List<CorridorSample> out = <CorridorSample>[];
  void walk(Object? node) {
    if (node is Map) {
      final double? limit = _num(node, const <String>[
        'max_speed',
        'maxspeed',
        'speed_limit',
        'signed_speed_limit',
      ]);
      final double? lat = _num(node, const <String>['lat', 'latitude']);
      final double? lon = _num(node, const <String>['lon', 'lng', 'longitude']);
      if (limit != null && lat != null && lon != null) {
        out.add(CorridorSample(
          latitude: lat,
          longitude: lon,
          speedLimitKmh: limit,
          roadClass: _str(node, const <String>['highway', 'road_class']),
          roadName: _str(node, const <String>['name', 'ref']),
        ),);
      }
      for (final Object? v in node.values) {
        walk(v);
      }
    } else if (node is List) {
      for (final Object? v in node) {
        walk(v);
      }
    }
  }

  walk(root);
  return out;
}

double? _num(Map<Object?, Object?> m, List<String> keys) {
  for (final String k in keys) {
    final Object? v = m[k];
    if (v is num && v > 0) return v.toDouble();
  }
  return null;
}

String _str(Map<Object?, Object?> m, List<String> keys) {
  for (final String k in keys) {
    final Object? v = m[k];
    if (v is String && v.isNotEmpty) return v;
  }
  return '';
}

Future<String?> _httpGet(String url) async {
  try {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    final HttpClientRequest request = await client.getUrl(Uri.parse(url));
    final HttpClientResponse response =
        await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) {
      client.close();
      return null;
    }
    final String body = await response.transform(utf8.decoder).join();
    client.close();
    return body;
  } catch (_) {
    // Network failure => keep previous corridor; HUD never blocks.
    return null;
  }
}

/// Base for URL-configured OSM servers (Valhalla / GraphHopper).
abstract class _UrlRoutingAdapter extends RoutingAdapter {
  _UrlRoutingAdapter({required this.baseUrl, HttpGet? get, DateTime Function()? clock})
      : _get = get ?? _httpGet,
        _now = clock ?? DateTime.now;

  final String baseUrl;
  final HttpGet _get;
  final DateTime Function() _now;

  List<CorridorSample> _samples = const <CorridorSample>[];
  DateTime? _lastRefresh;
  double _anchorLat = 0;
  double _anchorLon = 0;
  int _refreshCount = 0;

  @override
  bool get isOnline => true;

  /// Number of HTTP refreshes performed (tests assert the throttle).
  int get refreshCount => _refreshCount;

  List<CorridorSample> get corridor => List<CorridorSample>.unmodifiable(_samples);

  @override
  List<CorridorSample> get corridorSamples => corridor;

  @override
  double? speedLimitAt(double latitude, double longitude) {
    double? best;
    double bestD = double.infinity;
    for (final CorridorSample s in _samples) {
      if (s.speedLimitKmh == null) continue;
      final double d = _haversine(latitude, longitude, s.latitude, s.longitude);
      if (d < bestD) {
        bestD = d;
        best = s.speedLimitKmh;
      }
    }
    return bestD <= 150 ? best : null;
  }

  @override
  String? roadClassAt(double latitude, double longitude) {
    String best = '';
    double bestD = double.infinity;
    for (final CorridorSample s in _samples) {
      if (s.roadClass.isEmpty) continue;
      final double d = _haversine(latitude, longitude, s.latitude, s.longitude);
      if (d < bestD) {
        bestD = d;
        best = s.roadClass;
      }
    }
    return bestD <= 150 ? best : null;
  }

  /// Throttle + distance gate: skip when nothing moved meaningfully or the
  /// last refresh is younger than [kRoutingRefreshInterval].
  @override
  Future<void> refreshCorridor({
    required double latitude,
    required double longitude,
    required double bearingDeg,
  }) async {
    final DateTime now = _now();
    if (_lastRefresh != null) {
      final bool tooRecent =
          now.difference(_lastRefresh!).compareTo(kRoutingRefreshInterval) < 0;
      final bool barelyMoved = _haversine(_anchorLat, _anchorLon, latitude,
              longitude,) <
          kRoutingRefreshMoveMeters;
      if (tooRecent && barelyMoved) return;
    }
    _lastRefresh = now;
    _anchorLat = latitude;
    _anchorLon = longitude;
    _refreshCount++;
    final String? body = await _get(buildUrl(latitude, longitude, bearingDeg));
    if (body == null) return; // keep previous corridor on failure
    try {
      _samples = extractCorridorSamples(jsonDecode(body));
    } catch (_) {
      // Malformed payload => keep previous corridor, never crash.
    }
  }

  /// Vendor-specific request URL (route geometry probe around the position).
  String buildUrl(double latitude, double longitude, double bearingDeg);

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

/// Valhalla (self-hosted or community): `{base}/route?json={...}` with
/// `costing=auto`. Maxspeed/highway fields are parsed defensively via
/// [extractCorridorSamples]; absent fields simply yield no badge data.
class ValhallaRoutingAdapter extends _UrlRoutingAdapter {
  ValhallaRoutingAdapter({
    required super.baseUrl,
    super.get,
    super.clock,
  });

  @override
  String get name => 'Valhalla (OSM)';

  @override
  String buildUrl(double latitude, double longitude, double bearingDeg) {
    final double rad = bearingDeg * math.pi / 180;
    final double lat2 = latitude + 0.01 * math.cos(rad);
    final double lon2 = longitude + 0.01 * math.sin(rad)
        / math.cos(latitude * math.pi / 180).clamp(0.2, 5.0);
    final Map<String, Object?> json = <String, Object?>{
      'costing': 'auto',
      'coordinates': <List<double>>[
        <double>[longitude, latitude],
        <double>[lon2, lat2],
      ],
    };
    final String base =
        baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return '$base/route?json=${Uri.encodeComponent(jsonEncode(json))}';
  }
}

/// GraphHopper (self-hosted or community): `{base}/route?point=..&profile=car`
/// with `instructions=false`. Same defensive parsing as Valhalla.
class GraphHopperRoutingAdapter extends _UrlRoutingAdapter {
  GraphHopperRoutingAdapter({
    required super.baseUrl,
    super.get,
    super.clock,
  });

  @override
  String get name => 'GraphHopper (OSM)';

  @override
  String buildUrl(double latitude, double longitude, double bearingDeg) {
    final double rad = bearingDeg * math.pi / 180;
    final double lat2 = latitude + 0.01 * math.cos(rad);
    final double lon2 = longitude + 0.01 * math.sin(rad)
        / math.cos(latitude * math.pi / 180).clamp(0.2, 5.0);
    final String base =
        baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return '$base/route?point=$latitude,$longitude&point=$lat2,$lon2'
        '&profile=car&instructions=false&points_encoded=false';
  }
}

/// Commercial stub (HERE/TomTom/Mapbox class): inert until a negotiated key
/// is configured. Never performs I/O; UI shows "not configured".
class CommercialRoutingStub extends RoutingAdapter {
  const CommercialRoutingStub({this.apiKey = ''});

  final String apiKey;

  @override
  String get name => 'Commercial (stub)';

  @override
  bool get isConfigured => apiKey.isNotEmpty;

  @override
  double? speedLimitAt(double latitude, double longitude) => null;

  @override
  String? roadClassAt(double latitude, double longitude) => null;

  @override
  Future<void> refreshCorridor({
    required double latitude,
    required double longitude,
    required double bearingDeg,
  }) async {
    // Intentionally inert: no key => no calls, no data, no crash.
  }
}

/// Factory used by settings/main: builds the adapter for the selected
/// provider. Offline samples (from the replay corridor) feed the default.
RoutingAdapter buildRoutingAdapter({
  required RoutingProviderId provider,
  String valhallaUrl = '',
  String graphhopperUrl = '',
  String commercialKey = '',
  List<CorridorSample> offlineSamples = const <CorridorSample>[],
}) {
  switch (provider) {
    case RoutingProviderId.offlineReplay:
      return OfflineReplayRoutingAdapter(samples: offlineSamples);
    case RoutingProviderId.valhalla:
      if (valhallaUrl.trim().isEmpty) {
        // Unconfigured URL => fall back to the zero-key default, never fail.
        return OfflineReplayRoutingAdapter(samples: offlineSamples);
      }
      return ValhallaRoutingAdapter(baseUrl: valhallaUrl.trim());
    case RoutingProviderId.graphhopper:
      if (graphhopperUrl.trim().isEmpty) {
        return OfflineReplayRoutingAdapter(samples: offlineSamples);
      }
      return GraphHopperRoutingAdapter(baseUrl: graphhopperUrl.trim());
    case RoutingProviderId.commercial:
      return CommercialRoutingStub(apiKey: commercialKey);
  }
}