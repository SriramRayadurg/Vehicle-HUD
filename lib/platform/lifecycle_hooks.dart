import 'package:flutter/widgets.dart';

import '../core/trip/trip_computer.dart';

/// ---------------------------------------------------------------------------
/// Batch 4 — Crash-safe trip resume hooks.
///
/// The trip computer is RAM-only by design; these lifecycle hooks guarantee
/// the single snapshot write happens exactly where the spec requires:
///  * app paused (incoming phone call, notification shade)
///  * app hidden (home button / app switcher)
///  * app detached (OS restart / process teardown best-effort)
/// Resume happens once at launch via TripComputer.resume() (Batch 3).
/// ---------------------------------------------------------------------------
class TripLifecycleGuard {
  TripLifecycleGuard(this._trip);

  final TripComputer _trip;
  AppLifecycleListener? _listener;

  /// Install on the app shell. Idempotent-ish: call once.
  void install() {
    _listener ??= AppLifecycleListener(
      onPause: _save,
      onHide: _save,
      onDetach: _save,
    );
  }

  void uninstall() {
    _listener?.dispose();
    _listener = null;
  }

  void _save() {
    // Fire-and-forget: a failed snapshot must never disturb the OS transition.
    // ignore: unawaited_futures
    _trip.saveSnapshot();
  }
}
