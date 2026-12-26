import 'package:flutter/material.dart';

import '../../core/routing/connectivity_mode.dart';
import '../../hud/themes/hud_tokens.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 2 — Corridor loading progress state. Shown only between
/// destination confirmation and the Route Preview; displays the ACTIVE mode
/// (Offline Pack vs Online Corridor) and the pipeline steps. Pure optics.
/// ---------------------------------------------------------------------------
class CorridorLoadingView extends StatelessWidget {
  const CorridorLoadingView({
    super.key,
    required this.tokens,
    required this.mode,
    required this.source,
  });

  final HudTokens tokens;
  final ConnectivityMode mode;
  final CorridorSource source;

  @override
  Widget build(BuildContext context) {
    final HudTokens t = tokens;
    return ColoredBox(
      color: t.background,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: t.turnArrow,
                backgroundColor: t.panelEdge,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'LOADING CORRIDOR',
              style: TextStyle(
                color: t.speedValue,
                fontSize: 12,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              switch (source) {
                CorridorSource.offlinePack => 'MODE: ${mode.name.toUpperCase()} · OFFLINE PACK',
                CorridorSource.onlineCorridor =>
                  'MODE: ${mode.name.toUpperCase()} · ONLINE CORRIDOR (ONE-SHOT)',
                CorridorSource.ecoStrip =>
                  'MODE: ${mode.name.toUpperCase()} · ECO STRIP',
              },
              style: TextStyle(color: t.labelText, fontSize: 10),
            ),
            const SizedBox(height: 4),
            Text(
              'route · map · maxspeed · hazards · POIs',
              style: TextStyle(color: t.labelText, fontSize: 9),
            ),
          ],
        ),
      ),
    );
  }
}