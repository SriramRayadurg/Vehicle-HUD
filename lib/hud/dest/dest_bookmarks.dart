import 'package:flutter/foundation.dart';

import '../../core/trip/corridor_loader.dart';

/// ---------------------------------------------------------------------------
/// Dest-First Batch 2 — Recents & Favorites (zero-key quick access).
/// In-memory with JSON export/import so the settings snapshot can persist it;
/// the picker works fully without any persistence.
/// ---------------------------------------------------------------------------

@immutable
class DestBookmark {
  const DestBookmark({
    required this.label,
    required this.latitude,
    required this.longitude,
  });

  final String label;
  final double latitude;
  final double longitude;

  Destination toDestination() => Destination(
        latitude: latitude,
        longitude: longitude,
        label: label,
      );
}

class DestBookmarks {
  DestBookmarks({
    List<DestBookmark>? favorites,
    List<DestBookmark>? recents,
    this.maxRecents = 8,
  })  : _favorites = <DestBookmark>[...?favorites],
        _recents = <DestBookmark>[...?recents];

  final List<DestBookmark> _favorites;
  final List<DestBookmark> _recents;
  final int maxRecents;

  List<DestBookmark> get favorites => List<DestBookmark>.unmodifiable(_favorites);
  List<DestBookmark> get recents => List<DestBookmark>.unmodifiable(_recents);

  /// Most recent first, deduped by rounded coordinates.
  void addRecent(Destination d) {
    _recents.removeWhere((DestBookmark b) => _same(b, d));
    _recents.insert(
      0,
      DestBookmark(label: d.label, latitude: d.latitude, longitude: d.longitude),
    );
    if (_recents.length > maxRecents) {
      _recents.removeRange(maxRecents, _recents.length);
    }
  }

  void toggleFavorite(Destination d) {
    final int idx = _favorites.indexWhere((DestBookmark b) => _same(b, d));
    if (idx >= 0) {
      _favorites.removeAt(idx);
    } else {
      _favorites.insert(
        0,
        DestBookmark(label: d.label, latitude: d.latitude, longitude: d.longitude),
      );
    }
  }

  bool isFavorite(Destination d) =>
      _favorites.any((DestBookmark b) => _same(b, d));

  static bool _same(DestBookmark b, Destination d) =>
      b.latitude.toStringAsFixed(5) == d.latitude.toStringAsFixed(5) &&
      b.longitude.toStringAsFixed(5) == d.longitude.toStringAsFixed(5);
}