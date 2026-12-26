import 'dart:async';

/// Pluggable OBD-II hook interface (spec item 1). The app runs fully without
/// it; when a BLE dongle (ELM327-class) or CarService feed is available, an
/// implementation provides vehicle speed that survives GNSS loss better than
/// dead reckoning alone (tunnel mode, Batch 3).
///
/// Batch 3 ships the BLE transport behind this interface; nothing here
/// depends on a specific dongle protocol.
abstract class ObdSpeedProvider {
  /// Human-readable name for the Settings > Sensors screen.
  String get name;

  bool get connected;

  /// Establishes the link. Returns false on failure without throwing, so the
  /// HUD never blocks on a missing dongle.
  Future<bool> connect();

  Future<void> disconnect();

  /// Vehicle speed in km/h. Implementations must emit at >= 1 Hz while
  /// connected and must NOT poll the vehicle faster than that.
  Stream<double> get speedKmh;

  /// Optional wheel-speed-aware refinement (some dongles expose per-wheel
  /// speed; useful for drift compensation in tunnel mode). May be unimplemented.
  Stream<double>? get wheelSpeedKmh;
}

/// Default provider when no OBD hardware is present: emits nothing, so the
/// fusion layer simply ignores it.
class NullObdProvider implements ObdSpeedProvider {
  const NullObdProvider();

  @override
  String get name => 'No OBD adapter';

  @override
  bool get connected => false;

  @override
  Future<bool> connect() async => false;

  @override
  Future<void> disconnect() async {}

  @override
  Stream<double> get speedKmh => const Stream<double>.empty();

  @override
  Stream<double>? get wheelSpeedKmh => null;
}

/// Small aggregator that prefers OBD speed when connected and falls back to
/// GNSS speed otherwise. Hysteresis-free by design: the switch only happens
/// on connect/disconnect events, not per-sample.
class SpeedSourceAggregator {
  SpeedSourceAggregator({required this.obd});

  final ObdSpeedProvider obd;
  StreamController<double>? _controller;
  StreamSubscription<double>? _obdSub;

  /// Single subscription point for the fusion layer.
  Stream<double> speedKmh() {
    final StreamController<double> controller =
        _controller ??= StreamController<double>.broadcast();
    _obdSub ??= obd.speedKmh.listen(controller.add);
    return controller.stream;
  }

  /// Fusion layer pushes GNSS-derived speed here when OBD is unavailable.
  void pushGnssSpeed(double kmh) {
    if (!obd.connected) {
      _controller?.add(kmh);
    }
  }

  Future<void> dispose() async {
    await _obdSub?.cancel();
    await _controller?.close();
    _obdSub = null;
    _controller = null;
  }
}
