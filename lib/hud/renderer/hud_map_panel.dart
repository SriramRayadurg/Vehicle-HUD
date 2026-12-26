import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../core/maps/hud_map_style.dart';
import '../../core/maps/pmtiles_pack.dart';

/// ---------------------------------------------------------------------------
/// Patch Batch 1 — MapLibre map strip for Full density.
///
/// Replaces the painted Eco vector strip ONLY when an installed PMTiles pack
/// covers the current position; otherwise [hudMapShouldRender] returns false
/// and [HudPainter] keeps drawing its zero-cost vector strip (spec: missing
/// pack = Eco fallback). Flat 2D only, no gestures, no 3D, pure-#000000
/// backgrounds in night optics; camera follows the fused/dead-reckoned
/// position+heading the rest of the HUD already uses, so the strip stays in
/// lockstep at 1–60 FPS policy cadence.
/// ---------------------------------------------------------------------------

/// Pure gating rule (unit-tested): map renders only at Full density, with a
/// covering pack, a known position, and while the guard has NOT forced eco.
bool hudMapShouldRender({
  required bool fullDensity,
  required PmtilesPackInfo? pack,
  required double? latitude,
  required bool ecoLockActive,
}) =>
    fullDensity &&
    pack != null &&
    latitude != null &&
    !ecoLockActive;

class HudMapPanel extends StatefulWidget {
  const HudMapPanel({
    super.key,
    required this.pack,
    required this.registry,
    required this.variant,
    required this.latitude,
    required this.longitude,
    required this.bearingDeg,
  });

  final PmtilesPackInfo pack;
  final PmtilesPackRegistry registry;
  final HudMapStyleVariant variant;
  final double latitude;
  final double longitude;
  final double bearingDeg;

  @override
  State<HudMapPanel> createState() => _HudMapPanelState();
}

class _HudMapPanelState extends State<HudMapPanel> {
  MapLibreMapController? _controller;
  double _lastLat = double.nan;
  double _lastLon = double.nan;
  double _lastBearing = double.nan;

  static const double _mapZoom = 14.0;

  @override
  void didUpdateWidget(covariant HudMapPanel old) {
    super.didUpdateWidget(old);
    _followCamera();
  }

  void _followCamera() {
    final MapLibreMapController? c = _controller;
    if (c == null) return;
    final double dLat = widget.latitude - _lastLat;
    final double dLon = widget.longitude - _lastLon;
    final bool moved = (dLat * dLat + dLon * dLon) > 1e-10; // ~cm-level
    _lastLat = widget.latitude;
    _lastLon = widget.longitude;
    if (!moved && widget.bearingDeg == _lastBearing) return;
    _lastBearing = widget.bearingDeg;
    // Short eased move: cheap on GPU, never fights the FPS pacer (the map
    // renders on the platform surface; Dart only nudges the camera).
    c.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(
          target: LatLng(widget.latitude, widget.longitude),
          zoom: _mapZoom,
          bearing: widget.bearingDeg,
          tilt: 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String style = jsonEncode(
      buildHudMapStyle(
        variant: widget.variant,
        sourceUrl: widget.registry.sourceUrlFor(widget.pack),
        bounds: widget.pack.bounds,
        minZoom: widget.pack.minZoom,
        maxZoom: widget.pack.maxZoom,
      ),
    );
    _lastLat = widget.latitude;
    _lastLon = widget.longitude;
    _lastBearing = widget.bearingDeg;
    return ColoredBox(
      color: const Color(0xFF000000),
      child: ClipRect(
        child: MapLibreMap(
          styleString: style,
          initialCameraPosition: CameraPosition(
            target: LatLng(widget.latitude, widget.longitude),
            zoom: _mapZoom,
            bearing: widget.bearingDeg,
            tilt: 0, // flat 2D always
          ),
          onMapCreated: (MapLibreMapController c) => _controller = c,
          // HUD strip: display-only. No user gestures anywhere.
          dragEnabled: false,
          zoomGesturesEnabled: false,
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          scrollGesturesEnabled: false,
          compassEnabled: false,
          // ODbL: keep the attribution control visible in-app.
          attributionButtonPosition: AttributionButtonPosition.bottomRight,
          // No annotations => skip annotation manager overhead (perf).
          annotationOrder: const <AnnotationType>[],
        ),
      ),
    );
  }
}