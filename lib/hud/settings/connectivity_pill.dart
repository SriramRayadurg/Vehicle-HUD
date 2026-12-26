import 'package:flutter/material.dart';

import '../../core/routing/connectivity_mode.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 1 — Connectivity Mode pill toggle (Auto / Offline /
/// Online). Shared by the Settings sheet and (Batch 2) the Destination Picker
/// header. Pure optics: day high-contrast, pure `#000000` night background,
/// amber/red night-vision tints and the colorblind-safe pair all reuse the
/// existing token palette passed in by the caller.
/// ---------------------------------------------------------------------------
class ConnectivityModePill extends StatelessWidget {
  const ConnectivityModePill({
    super.key,
    required this.mode,
    required this.onChanged,
    this.activeColor = const Color(0xFF4FC3F7),
    this.inactiveColor = const Color(0xFF78849A),
    this.background = const Color(0xFF000000),
    this.border = const Color(0xFF2A3140),
  });

  final ConnectivityMode mode;
  final ValueChanged<ConnectivityMode> onChanged;

  /// Night/NV/colorblind callers pass their own token colors; defaults match
  /// the demo-bar chrome.
  final Color activeColor;
  final Color inactiveColor;
  final Color background;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: border, width: 1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: ConnectivityMode.values.map((ConnectivityMode m) {
          final bool active = m == mode;
          return GestureDetector(
            onTap: () => onChanged(m),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: active ? activeColor.withOpacity(0.16) : Colors.transparent,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                switch (m) {
                  ConnectivityMode.auto => 'AUTO',
                  ConnectivityMode.offlineOnly => 'OFFLINE',
                  ConnectivityMode.online => 'ONLINE',
                },
                style: TextStyle(
                  color: active ? activeColor : inactiveColor,
                  fontSize: 10,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}