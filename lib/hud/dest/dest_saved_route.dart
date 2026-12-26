import 'dart:convert';

import '../../core/routing/routing_adapter.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 2 — Saved Route (GPX/JSON) loader. Zero-key path: users
/// paste or import a route file saved anywhere; no server, no account.
/// Accepted shapes:
///  * JSON: {"name": "...", "points": [[lat, lon], ...]} or with optional
///    third element = maxspeed km/h.
///  * GPX: <rte>/<trk> with <rtept lat=".." lon=".."> (and optional <name>).
/// ---------------------------------------------------------------------------

class SavedRoute {
  const SavedRoute({required this.name, required this.points});

  final String name;
  final List<CorridorSample> points;
}

class SavedRouteParser {
  const SavedRouteParser._();

  static SavedRoute? parse(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('{')) return _parseJson(text);
    if (text.contains('<gpx')) return _parseGpx(text);
    return null;
  }

  static SavedRoute? _parseJson(String text) {
    try {
      final Map<String, Object?> json = jsonDecode(text) as Map<String, Object?>;
      final List<Object?> points =
          json['points'] as List<Object?>? ?? const <Object?>[];
      final List<CorridorSample> out = <CorridorSample>[];
      for (final Object? p in points) {
        if (p is List && p.length >= 2) {
          final Object? lat = p[0];
          final Object? lon = p[1];
          if (lat is num && lon is num) {
            out.add(CorridorSample(
              latitude: lat.toDouble(),
              longitude: lon.toDouble(),
              speedLimitKmh: p.length >= 3 && p[2] is num
                  ? (p[2] as num).toDouble()
                  : null,
            ),);
          }
        } else if (p is Map) {
          final Object? lat = p['lat'];
          final Object? lon = p['lon'];
          if (lat is num && lon is num) {
            out.add(CorridorSample(
              latitude: lat.toDouble(),
              longitude: lon.toDouble(),
              speedLimitKmh: p['maxspeed'] is num
                  ? (p['maxspeed'] as num).toDouble()
                  : null,
            ),);
          }
        }
      }
      if (out.isEmpty) return null;
      return SavedRoute(
        name: (json['name'] ?? 'Saved route').toString(),
        points: out,
      );
    } catch (_) {
      return null;
    }
  }

  static SavedRoute? _parseGpx(String text) {
    final RegExp rtept = RegExp(r'<rtept\b[^>]*/?>');
    final List<CorridorSample> out = <CorridorSample>[];
    for (final RegExpMatch m in rtept.allMatches(text)) {
      final String tag = m.group(0)!;
      final RegExpMatch? lat = RegExp(r'lat="(-?\d+(?:\.\d+)?)"').firstMatch(tag);
      final RegExpMatch? lon = RegExp(r'lon="(-?\d+(?:\.\d+)?)"').firstMatch(tag);
      if (lat == null || lon == null) continue;
      out.add(CorridorSample(
        latitude: double.parse(lat.group(1)!),
        longitude: double.parse(lon.group(1)!),
      ),);
    }
    if (out.isEmpty) return null;
    final RegExpMatch? name =
        RegExp(r'<name>([^<]+)</name>').firstMatch(text);
    return SavedRoute(
      name: name?.group(1)?.trim() ?? 'GPX route',
      points: out,
    );
  }
}