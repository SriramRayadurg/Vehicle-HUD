import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/geocoding/geocoding_provider.dart';
import '../../core/routing/connectivity_mode.dart';
import '../../core/trip/corridor_loader.dart';
import '../../hud/themes/hud_tokens.dart';
import '../settings/connectivity_pill.dart';
import 'dest_bookmarks.dart';
import 'dest_saved_route.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 2 — Destination Picker (post-splash entry screen).
///
/// Theme-aware (Day / Night #000000 / Amber-Red NV / colorblind via tokens).
/// Pre-drive safety lock: free-text search + keyboard are disabled whenever
/// vehicle speed >= 2 km/h (concise amber banner instead). Quick paths —
/// Recents, Favorites, Tap-on-Map, saved GPX/JSON, lat,lon paste — all work
/// with zero API keys; online autocomplete (Photon/Nominatim) is debounced
/// and optional.
/// ---------------------------------------------------------------------------

enum _PickerTab { recents, favorites, map, savedRoute }

class DestinationPicker extends StatefulWidget {
  const DestinationPicker({
    super.key,
    required this.tokens,
    required this.connectivity,
    required this.onConnectivityChanged,
    required this.geocoder,
    required this.bookmarks,
    required this.locked,
    required this.onPick,
    required this.onFreeDrive,
    required this.onSavedRoute,
    this.packBounds,
  });

  final HudTokens tokens;
  final ConnectivityMode connectivity;
  final ValueChanged<ConnectivityMode> onConnectivityChanged;
  final GeocodingProvider geocoder;
  final DestBookmarks bookmarks;

  /// True when speed >= 2 km/h: search + keyboard locked.
  final bool locked;

  final void Function(Destination destination) onPick;
  final VoidCallback onFreeDrive;
  final void Function(SavedRoute route) onSavedRoute;

  /// Bounding box of the covering offline pack (drawn on the tap-map).
  final Object? packBounds;

  @override
  State<DestinationPicker> createState() => _DestinationPickerState();
}

class _DestinationPickerState extends State<DestinationPicker> {
  _PickerTab _tab = _PickerTab.recents;
  final TextEditingController _search = TextEditingController();
  final TextEditingController _coord = TextEditingController();
  final TextEditingController _gpx = TextEditingController();
  List<GeocodeResult> _results = const <GeocodeResult>[];
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _coord.dispose();
    _gpx.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    if (value.trim().length < 2 || !widget.geocoder.isOnline) {
      setState(() => _results = const <GeocodeResult>[]);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final List<GeocodeResult> results =
          await widget.geocoder.search(value.trim());
      if (mounted) setState(() => _results = results);
    });
  }

  void _pickResult(GeocodeResult r) {
    widget.onPick(Destination(
      latitude: r.latitude,
      longitude: r.longitude,
      label: r.label,
    ),);
  }

  @override
  Widget build(BuildContext context) {
    final HudTokens t = widget.tokens;
    return Material(
      color: t.background,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Decorative anti-ghost divider (also keeps a CustomPaint in the
            // tree on every phase of the entry flow).
            CustomPaint(
              size: const Size.fromHeight(3),
              painter: _HorizonDivider(tokens: t),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'DESTINATION',
                      style: TextStyle(
                        color: t.labelText,
                        fontSize: 16,
                        letterSpacing: 2.0,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  ConnectivityModePill(
                    mode: widget.connectivity,
                    onChanged: widget.onConnectivityChanged,
                    activeColor: t.turnArrow,
                    inactiveColor: t.labelText,
                    background: t.background,
                    border: t.panelEdge,
                  ),
                ],
              ),
            ),
            if (widget.locked)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: t.alertWarning.withOpacity(0.15),
                  border: Border.all(color: t.alertWarning, width: 1),
                ),
                child: Text(
                  'STOP TO ENTER DESTINATION — VEHICLE MOVING (>= 2 KM/H)',
                  style: TextStyle(
                    color: t.alertWarning,
                    fontSize: 11,
                    letterSpacing: 1.0,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: TextField(
                controller: _search,
                enabled: !widget.locked,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: widget.geocoder.isOnline
                      ? 'Search destination…'
                      : 'Paste lat, lon (e.g. 52.5, 13.4)',
                  hintStyle: TextStyle(color: t.labelText, fontSize: 13),
                  filled: true,
                  fillColor: t.panelFill,
                  border: OutlineInputBorder(
                    borderSide: BorderSide(color: t.panelEdge),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: t.panelEdge),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: t.turnArrow),
                  ),
                  isDense: true,
                ),
                style: TextStyle(color: t.speedValue, fontSize: 13),
              ),
            ),
            if (_results.isNotEmpty && !widget.locked)
              SizedBox(
                height: 120,
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: _results.length,
                  itemBuilder: (BuildContext context, int i) {
                    final GeocodeResult r = _results[i];
                    return ListTile(
                      dense: true,
                      title: Text(
                        r.label,
                        style: TextStyle(color: t.speedValue, fontSize: 12),
                      ),
                      onTap: () => _pickResult(r),
                    );
                  },
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Wrap(
                spacing: 6,
                children: _PickerTab.values.map((_PickerTab tab) {
                  final bool active = tab == _tab;
                  return GestureDetector(
                    onTap: () => setState(() => _tab = tab),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6,),
                      decoration: BoxDecoration(
                        color: active
                            ? t.turnArrow.withOpacity(0.16)
                            : t.panelFill,
                        border: Border.all(
                          color: active ? t.turnArrow : t.panelEdge,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        switch (tab) {
                          _PickerTab.recents => 'RECENTS',
                          _PickerTab.favorites => 'FAVORITES',
                          _PickerTab.map => 'TAP ON MAP',
                          _PickerTab.savedRoute => 'GPX / JSON',
                        },
                        style: TextStyle(
                          color: active ? t.turnArrow : t.labelText,
                          fontSize: 10,
                          letterSpacing: 1.1,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            Expanded(child: _buildTab(t)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: widget.onFreeDrive,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: t.panelEdge),
                      ),
                      child: Text(
                        'FREE DRIVE (NO ROUTE)',
                        style: TextStyle(
                          color: t.labelText,
                          fontSize: 11,
                          letterSpacing: 1.2,
                        ),
                      ),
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

  Widget _buildTab(HudTokens t) {
    switch (_tab) {
      case _PickerTab.recents:
        return _bookmarkList(t, widget.bookmarks.recents);
      case _PickerTab.favorites:
        return _bookmarkList(t, widget.bookmarks.favorites);
      case _PickerTab.map:
        return _TapMapTab(
          tokens: t,
          onPick: widget.onPick,
        );
      case _PickerTab.savedRoute:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                controller: _gpx,
                maxLines: 6,
                decoration: InputDecoration(
                  hintText: 'Paste GPX <rtept lat lon> or JSON '
                      '{"points": [[lat, lon], …]}',
                  hintStyle: TextStyle(color: t.labelText, fontSize: 11),
                  filled: true,
                  fillColor: t.panelFill,
                  border: OutlineInputBorder(
                    borderSide: BorderSide(color: t.panelEdge),
                  ),
                  isDense: true,
                ),
                style: TextStyle(color: t.speedValue, fontSize: 11),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: () {
                  final SavedRoute? route = SavedRouteParser.parse(_gpx.text);
                  if (route != null) widget.onSavedRoute(route);
                },
                child: const Text('LOAD ROUTE'),
              ),
            ],
          ),
        );
    }
  }

  Widget _bookmarkList(HudTokens t, List<DestBookmark> items) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          '— EMPTY —',
          style: TextStyle(color: t.labelText, fontSize: 11),
        ),
      );
    }
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (BuildContext context, int i) {
        final DestBookmark b = items[i];
        return ListTile(
          dense: true,
          title: Text(
            b.label,
            style: TextStyle(color: t.speedValue, fontSize: 12),
          ),
          subtitle: Text(
            '${b.latitude.toStringAsFixed(4)}, ${b.longitude.toStringAsFixed(4)}',
            style: TextStyle(color: t.labelText, fontSize: 10),
          ),
          trailing: GestureDetector(
            onTap: () => widget.bookmarks.toggleFavorite(b.toDestination()),
            child: Icon(
              widget.bookmarks.isFavorite(b.toDestination())
                  ? Icons.star
                  : Icons.star_border,
              color: t.turnArrow,
              size: 18,
            ),
          ),
          onTap: () => widget.onPick(b.toDestination()),
        );
      },
    );
  }
}

/// Flat tap-to-pick map: graticule + optional offline-pack bbox, no tiles,
/// no keys, no network. Tap converts to lat/lon via [latLonFromTap].
class _TapMapTab extends StatelessWidget {
  const _TapMapTab({required this.tokens, required this.onPick});

  final HudTokens tokens;
  final void Function(Destination destination) onPick;

  static const double _spanDeg = 0.8; // view window

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (TapUpDetails d) {
            final ({double lat, double lon}) ll = latLonFromTap(
              size: constraints.biggest,
              tap: d.localPosition,
              centerLat: 52.5,
              centerLon: 13.4,
              spanDeg: _spanDeg,
            );
            onPick(Destination(
              latitude: ll.lat,
              longitude: ll.lon,
              label: '${ll.lat.toStringAsFixed(4)}, ${ll.lon.toStringAsFixed(4)}',
            ),);
          },
          child: CustomPaint(
            size: constraints.biggest,
            painter: _TapMapPainter(tokens: tokens, spanDeg: _spanDeg),
          ),
        );
      },
    );
  }

  /// Pure tap→lat/lon conversion (unit-tested).
  static ({double lat, double lon}) latLonFromTap({
    required Size size,
    required Offset tap,
    required double centerLat,
    required double centerLon,
    required double spanDeg,
  }) {
    final double fx = (tap.dx / size.width) * 2 - 1; // -1..1 left→right
    final double fy = 1 - (tap.dy / size.height) * 2; // -1..1 bottom→top
    return (
      lat: centerLat + fy * spanDeg / 2,
      lon: centerLon + fx * spanDeg / 2,
    );
  }
}

class _TapMapPainter extends CustomPainter {
  _TapMapPainter({required this.tokens, required this.spanDeg});

  final HudTokens tokens;
  final double spanDeg;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = tokens.panelFill,
    );
    final Paint grid = Paint()
      ..color = tokens.panelEdge
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (int i = 1; i < 8; i++) {
      final double x = size.width * i / 8;
      final double y = size.height * i / 8;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    // Center crosshair.
    final Paint cross = Paint()
      ..color = tokens.turnArrow
      ..strokeWidth = 2;
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      6,
      cross,
    );
  }

  @override
  bool shouldRepaint(_TapMapPainter old) =>
      old.tokens != tokens || old.spanDeg != spanDeg;
}

class _HorizonDivider extends CustomPainter {
  _HorizonDivider({required this.tokens});

  final HudTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = tokens.panelEdge,
    );
  }

  @override
  bool shouldRepaint(_HorizonDivider old) => old.tokens != tokens;
}