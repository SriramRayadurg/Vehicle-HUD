import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 2 — Pluggable geocoding providers.
///
/// Zero mandatory keys: the offline coordinate parser (lat,lon paste) and the
/// saved-route/favorites/recents/map-tap paths work out of the box. Photon and
/// Nominatim are optional self-hosted/community endpoints (URL only, no key);
/// an empty URL silently falls back to the offline provider.
/// ---------------------------------------------------------------------------

enum GeocodingProviderId { offlineCoordinate, photon, nominatim }

/// Injectable HTTP GET (tests supply fixtures; production uses dart:io).
typedef HttpGet = Future<String?> Function(String url);

@immutable
class GeocodeResult {
  const GeocodeResult({
    required this.label,
    required this.latitude,
    required this.longitude,
  });

  final String label;
  final double latitude;
  final double longitude;
}

abstract class GeocodingProvider {
  String get name;

  bool get isOnline => false;

  /// Suggestions for [query]; offline providers answer only exact lat,lon.
  Future<List<GeocodeResult>> search(String query);
}

/// Offline fallback: parses pasted `lat, lon` (also `lat; lon`), no I/O.
class OfflineCoordinateGeocoder implements GeocodingProvider {
  const OfflineCoordinateGeocoder();

  @override
  String get name => 'Offline coordinates';

  @override
  bool get isOnline => false;

  @override
  Future<List<GeocodeResult>> search(String query) async {
    final GeocodeResult? r = parseCoordinate(query);
    return r == null ? const <GeocodeResult>[] : <GeocodeResult>[r];
  }

  /// Pure parser: `52.5, 13.4` => result. Null when malformed/out of range.
  static GeocodeResult? parseCoordinate(String raw) {
    final RegExp re = RegExp(r'^\s*(-?\d+(?:\.\d+)?)\s*[,;]\s*(-?\d+(?:\.\d+)?)\s*$');
    final RegExpMatch? m = re.firstMatch(raw);
    if (m == null) return null;
    final double? lat = double.tryParse(m.group(1)!);
    final double? lon = double.tryParse(m.group(2)!);
    if (lat == null || lon == null) return null;
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
    return GeocodeResult(
      label: '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}',
      latitude: lat,
      longitude: lon,
    );
  }
}

/// `geo:` share-intent / deep-link parsing (pure, unit-tested).
GeocodeResult? parseGeoUri(String? uri) {
  if (uri == null || !uri.startsWith('geo:')) return null;
  final String body = uri.substring(4).split('?').first;
  return OfflineCoordinateGeocoder.parseCoordinate(body);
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
    return null; // geocoding failure => picker shows "no results", never crashes
  }
}

/// Photon (OSM search): `{base}/api?q=…&limit=…` GeoJSON-feature response.
class PhotonGeocoder implements GeocodingProvider {
  const PhotonGeocoder({required this.baseUrl, HttpGet? get})
      : _get = get ?? _httpGet;

  final String baseUrl;
  final HttpGet _get;

  @override
  String get name => 'Photon (OSM)';

  @override
  bool get isOnline => true;

  @override
  Future<List<GeocodeResult>> search(String query) async {
    final String base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final String? body = await _get(
      '$base/api?q=${Uri.encodeComponent(query)}&limit=5',
    );
    if (body == null) return const <GeocodeResult>[];
    try {
      final Map<String, Object?> json = jsonDecode(body) as Map<String, Object?>;
      final List<Object?> features =
          json['features'] as List<Object?>? ?? const <Object?>[];
      final List<GeocodeResult> out = <GeocodeResult>[];
      for (final Object? f in features) {
        if (f is! Map) continue;
        final Map<Object?, Object?> geometry =
            f['geometry'] as Map<Object?, Object?>? ?? const <Object?, Object?>{};
        final List<Object?> coords =
            geometry['coordinates'] as List<Object?>? ?? const <Object?>[];
        if (coords.length < 2) continue;
        final Object? lon = coords[0];
        final Object? lat = coords[1];
        if (lon is! num || lat is! num) continue;
        final Map<Object?, Object?> props =
            f['properties'] as Map<Object?, Object?>? ?? const <Object?, Object?>{};
        final String label =
            (props['name'] ?? props['osm_value'] ?? '').toString().isNotEmpty
                ? props['name']?.toString() ?? 'OSM feature'
                : '${lat.toStringAsFixed(4)}, ${lon.toStringAsFixed(4)}';
        out.add(GeocodeResult(label: label, latitude: lat.toDouble(), longitude: lon.toDouble()));
      }
      return out;
    } catch (_) {
      return const <GeocodeResult>[];
    }
  }
}

/// Nominatim (OSM search): `{base}/search?q=…&format=jsonv2` JSON array.
class NominatimGeocoder implements GeocodingProvider {
  const NominatimGeocoder({required this.baseUrl, HttpGet? get})
      : _get = get ?? _httpGet;

  final String baseUrl;
  final HttpGet _get;

  @override
  String get name => 'Nominatim (OSM)';

  @override
  bool get isOnline => true;

  @override
  Future<List<GeocodeResult>> search(String query) async {
    final String base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final String? body = await _get(
      '$base/search?q=${Uri.encodeComponent(query)}&format=jsonv2&limit=5',
    );
    if (body == null) return const <GeocodeResult>[];
    try {
      final List<Object?> rows = jsonDecode(body) as List<Object?>;
      final List<GeocodeResult> out = <GeocodeResult>[];
      for (final Object? r in rows) {
        if (r is! Map) continue;
        // jsonv2 returns lat/lon as strings; accept both spellings.
        final double? lat = r['lat'] is num
            ? (r['lat'] as num).toDouble()
            : double.tryParse(r['lat']?.toString() ?? '');
        final double? lon = r['lon'] is num
            ? (r['lon'] as num).toDouble()
            : double.tryParse(r['lon']?.toString() ?? '');
        if (lat == null || lon == null) continue;
        out.add(GeocodeResult(
          label: (r['display_name'] ?? '$lat, $lon').toString(),
          latitude: lat.toDouble(),
          longitude: lon.toDouble(),
        ),);
      }
      return out;
    } catch (_) {
      return const <GeocodeResult>[];
    }
  }
}

/// Factory: empty URLs fall back to the zero-key offline parser.
GeocodingProvider buildGeocodingProvider({
  required GeocodingProviderId provider,
  String photonUrl = '',
  String nominatimUrl = '',
}) {
  switch (provider) {
    case GeocodingProviderId.offlineCoordinate:
      return const OfflineCoordinateGeocoder();
    case GeocodingProviderId.photon:
      if (photonUrl.trim().isEmpty) {
        return const OfflineCoordinateGeocoder();
      }
      return PhotonGeocoder(baseUrl: photonUrl.trim());
    case GeocodingProviderId.nominatim:
      if (nominatimUrl.trim().isEmpty) {
        return const OfflineCoordinateGeocoder();
      }
      return NominatimGeocoder(baseUrl: nominatimUrl.trim());
  }
}