import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/maps/hud_map_style.dart';
import '../../core/maps/pmtiles_pack.dart';
import '../../core/routing/connectivity_mode.dart';
import '../../core/routing/routing_adapter.dart';
import '../../core/trip/corridor_loader.dart';
import '../../hud/settings/settings_model.dart';
import '../../hud/themes/hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 2 — flat 2D Route Preview & Confirm card.
///
/// * With an offline pack covering the corridor: MapLibre PMTiles strip with
///   the route polyline drawn on top (strictly flat 2D, tilt 0, gestures off).
/// * Without tiles: Eco summary card — the corridor drawn as a solid casing +
///   fill polyline on pure black, same discipline as the HUD strip.
/// * Shows distance (km↔mi), duration/ETA (12h↔24h), connectivity-mode badge,
///   routing-provider label and pack-coverage status; one primary START HUD.
/// ---------------------------------------------------------------------------

/// MapLibre is instantiated ONLY when a local pack exists (widget tests and
/// keyless installs never touch a platform view).
bool previewUsesMapLibre({required PmtilesPackInfo? pack}) => pack != null;

/// Human duration for the preview ('2h 14m'); the ETA clock honors 12h/24h
/// separately via [HudSettings.clockLabel].
String formatTripDuration(double seconds) {
  final int total = seconds.round();
  final int h = total ~/ 3600;
  final int m = (total % 3600) ~/ 60;
  if (h == 0) return '${m}m';
  return '${h}h ${m}m';
}

/// Normalized corridor coordinates for the Eco painter (unit-tested).
List<Offset> normalizeCorridor(
  List<CorridorSample> corridor,
  Size size, {
  double padding = 18,
}) {
  if (corridor.isEmpty) return const <Offset>[];
  double minLat = corridor.first.latitude;
  double maxLat = minLat;
  double minLon = corridor.first.longitude;
  double maxLon = minLon;
  for (final CorridorSample s in corridor) {
    if (s.latitude < minLat) minLat = s.latitude;
    if (s.latitude > maxLat) maxLat = s.latitude;
    if (s.longitude < minLon) minLon = s.longitude;
    if (s.longitude > maxLon) maxLon = s.longitude;
  }
  final double latSpan = (maxLat - minLat).abs() < 1e-9 ? 1e-9 : maxLat - minLat;
  final double lonSpan = (maxLon - minLon).abs() < 1e-9 ? 1e-9 : maxLon - minLon;
  final double w = size.width - padding * 2;
  final double h = size.height - padding * 2;
  return <Offset>[
    for (final CorridorSample s in corridor)
      Offset(
        padding + (s.longitude - minLon) / lonSpan * w,
        size.height - padding - (s.latitude - minLat) / latSpan * h,
      ),
  ];
}

class RoutePreviewCard extends StatelessWidget {
  const RoutePreviewCard({
    super.key,
    required this.bundle,
    required this.tokens,
    required this.settings,
    required this.onStart,
    required this.onBack,
    this.pack,
    this.failure,
    this.onRetry,
  });

  final LoadedTripBundle? bundle;
  final HudTokens tokens;
  final HudSettings settings;
  final VoidCallback onStart;
  final VoidCallback onBack;
  final PmtilesPackInfo? pack;

  /// Actionable loader failure (offline with no pack / server unreachable).
  final CorridorLoadFailure? failure;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final HudTokens t = tokens;
    if (failure != null) {
      return Material(
        color: t.background,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    'ROUTE NOT LOADED',
                    style: TextStyle(
                      color: t.alertWarning,
                      fontSize: 13,
                      letterSpacing: 1.6,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    failure!.message,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: t.labelText, fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (failure!.retryable && onRetry != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: FilledButton(
                            onPressed: onRetry,
                            child: const Text('RETRY'),
                          ),
                        ),
                      OutlinedButton(
                        onPressed: onBack,
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: t.panelEdge),
                        ),
                        child: Text(
                          'BACK',
                          style: TextStyle(color: t.labelText),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final LoadedTripBundle b = bundle!;
    return Material(
      color: t.background,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'ROUTE PREVIEW — ${b.destination.label}',
                      style: TextStyle(
                        color: t.speedValue,
                        fontSize: 14,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  _Badge(
                    text: switch (b.decision.mapSource) {
                      CorridorSource.offlinePack => 'OFFLINE PACK',
                      CorridorSource.onlineCorridor => 'ONLINE CORRIDOR',
                      CorridorSource.ecoStrip => 'ECO STRIP',
                    },
                    color: b.source == CorridorSource.onlineCorridor
                        ? t.turnArrow
                        : t.alertInfo,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: previewUsesMapLibre(pack: pack)
                    ? _MapLibreRoutePreview(
                        corridor: b.corridor,
                        pack: pack!,
                        tokens: t,
                      )
                    : ClipRect(
                        child: CustomPaint(
                          painter: _EcoRoutePainter(
                            corridor: b.corridor,
                            tokens: t,
                          ),
                          size: Size.infinite,
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Wrap(
                spacing: 14,
                runSpacing: 4,
                children: <Widget>[
                  _Info(label: 'DISTANCE', value: settings.distanceLabel(b.summary.distanceMeters / 1000)),
                  _Info(label: 'DURATION', value: formatTripDuration(b.summary.durationSeconds)),
                  _Info(
                    label: 'ETA',
                    value: settings.clockLabel(
                      DateTime.now().add(
                        Duration(seconds: b.summary.durationSeconds.round()),
                      ),
                    ),
                  ),
                  _Info(label: 'ROUTING', value: b.providerLabel),
                  _Info(
                    label: 'MODE',
                    value: b.decision.requestedMode.name.toUpperCase(),
                  ),
                  _Info(
                    label: 'PACK',
                    value: pack == null
                        ? 'NONE — ECO'
                        : 'COVERS ${b.destination.label}',
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: <Widget>[
                  OutlinedButton(
                    onPressed: onBack,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: t.panelEdge),
                    ),
                    child: Text('BACK', style: TextStyle(color: t.labelText)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: onStart,
                      child: const Text('START HUD'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 9,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _Info extends StatelessWidget {
  const _Info({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF5B6577),
            fontSize: 9,
            letterSpacing: 1.1,
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            color: Color(0xFFE8ECF2),
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// Eco fallback: solid casing + fill polyline on pure black (no raster, no
/// 3D, no shaders) — same discipline as the painted HUD strip.
class _EcoRoutePainter extends CustomPainter {
  _EcoRoutePainter({required this.corridor, required this.tokens});

  final List<CorridorSample> corridor;
  final HudTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = tokens.background);
    final List<Offset> pts = normalizeCorridor(corridor, size);
    if (pts.length < 2) {
      if (pts.length == 1) {
        canvas.drawCircle(pts.first, 5, Paint()..color = tokens.turnArrow);
      }
      return;
    }
    final Path path = Path()
      ..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 1; i < pts.length; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = tokens.mapRoadCasing
        ..strokeWidth = 9
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = tokens.mapRoad
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );
    canvas.drawCircle(
      pts.first, 5, Paint()..color = tokens.turnArrow,
    );
    canvas.drawCircle(
      pts.last, 5, Paint()..color = tokens.alertInfo,
    );
  }

  @override
  bool shouldRepaint(_EcoRoutePainter old) =>
      old.corridor != corridor || old.tokens != tokens;
}

/// Flat 2D MapLibre preview with the route line on the local pack.
class _MapLibreRoutePreview extends StatefulWidget {
  const _MapLibreRoutePreview({
    required this.corridor,
    required this.pack,
    required this.tokens,
  });

  final List<CorridorSample> corridor;
  final PmtilesPackInfo pack;
  final HudTokens tokens;

  @override
  State<_MapLibreRoutePreview> createState() => _MapLibreRoutePreviewState();
}

class _MapLibreRoutePreviewState extends State<_MapLibreRoutePreview> {
  String get _style {
    final Map<String, Object?> style = buildHudMapStyle(
      variant: HudMapStyleVariant.dayHighContrast,
      sourceUrl: 'pmtiles://${widget.pack.path}',
      bounds: widget.pack.bounds,
      minZoom: widget.pack.minZoom,
      maxZoom: widget.pack.maxZoom,
    );
    return jsonEncode(style);
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: MapLibreMap(
        styleString: _style,
        initialCameraPosition: CameraPosition(
          target: LatLng(
            widget.corridor.isEmpty
                ? 0
                : widget.corridor.first.latitude,
            widget.corridor.isEmpty
                ? 0
                : widget.corridor.first.longitude,
          ),
          zoom: 10,
          tilt: 0,
        ),
        onMapCreated: _onCreated,
        dragEnabled: false,
        zoomGesturesEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        scrollGesturesEnabled: false,
        compassEnabled: false,
        attributionButtonPosition: AttributionButtonPosition.bottomRight,
        annotationOrder: const <AnnotationType>[],
      ),
    );
  }

  Future<void> _onCreated(MapLibreMapController c) async {
    if (widget.corridor.length < 2) return;
    final List<List<double>> coords = widget.corridor
        .map((CorridorSample s) => <double>[s.longitude, s.latitude])
        .toList();
    await c.addSource(
      'dest-route',
      GeojsonSourceProperties(
        data: <String, Object>{
          'type': 'FeatureCollection',
          'features': <Object>[
            <String, Object>{
              'type': 'Feature',
              'properties': <String, Object>{},
              'geometry': <String, Object>{
                'type': 'LineString',
                'coordinates': coords,
              },
            },
          ],
        },
      ),
    );
    await c.addLayer(
      'dest-route',
      'dest-route-line',
      LineLayerProperties(
        lineColor: _argb(widget.tokens.turnArrow),
        lineWidth: 4.0,
      ),
    );
  }
}

/// 0xAARRGGBB for MapLibre layer colors (Flutter 3.24 has no toARGB32).
int _argb(Color c) => (c.alpha << 24) | (c.red << 16) | (c.green << 8) | c.blue;