import 'dart:math' as math;

/// Source of a position/speed sample inside the smoothing pipeline.
enum FixSource { gnss, obd, deadReckoned }

/// A single filtered location/speed/heading sample. Only fixes that survived
/// native-side filtering (accuracy <= [AdaptiveGnssPolicy.maxAccuracyMeters],
/// distance filter, hysteresis) ever reach Dart — see
/// docs/ARCHITECTURE.md §6.5.
class GnssFix {
  const GnssFix({
    required this.latitude,
    required this.longitude,
    required this.speedKmh,
    required this.headingDeg,
    required this.accuracyMeters,
    required this.timestamp,
    this.source = FixSource.gnss,
  });

  factory GnssFix.fromMap(Map<Object?, Object?> map) {
    return GnssFix(
      latitude: (map['lat'] as num).toDouble(),
      longitude: (map['lon'] as num).toDouble(),
      speedKmh: (map['speedKmh'] as num?)?.toDouble() ?? 0,
      headingDeg: (map['headingDeg'] as num?)?.toDouble() ?? 0,
      accuracyMeters: (map['accuracyM'] as num?)?.toDouble() ?? 999,
      timestamp: DateTime.fromMillisecondsSinceEpoch(map['ts'] as int),
      source: _sourceFromName(map['source'] as String?),
    );
  }

  final double latitude;
  final double longitude;
  final double speedKmh;
  final double headingDeg;
  final double accuracyMeters;
  final DateTime timestamp;
  final FixSource source;

  Map<Object, Object?> toMap() => <Object, Object?>{
        'lat': latitude,
        'lon': longitude,
        'speedKmh': speedKmh,
        'headingDeg': headingDeg,
        'accuracyM': accuracyMeters,
        'ts': timestamp.millisecondsSinceEpoch,
        'source': source.name,
      };

  static FixSource _sourceFromName(String? name) {
    return FixSource.values.firstWhere(
      (s) => s.name == name,
      orElse: () => FixSource.gnss,
    );
  }
}

/// OS thermal state, normalized across Android `PowerManager.getThermalHeadroom`
/// / `OnThermalStatusChangedListener` and iOS `ProcessInfo.ThermalState`.
enum ThermalLevel { nominal, fair, serious, critical }

ThermalLevel thermalLevelFromName(String? name) {
  return ThermalLevel.values.firstWhere(
    (t) => t.name == name,
    orElse: () => ThermalLevel.nominal,
  );
}

/// Battery + charging state snapshot pushed from the platform layer.
class PowerState {
  const PowerState({required this.isCharging, required this.batteryPercent});

  factory PowerState.fromMap(Map<Object?, Object?> map) => PowerState(
        isCharging: map['charging'] == true,
        batteryPercent: (map['batteryPercent'] as num?)?.toDouble() ?? 100,
      );

  final bool isCharging;
  final double batteryPercent;
}

/// Great-circle distance between two fixes in meters (haversine). Used by the
/// GNSS distance filter and the dead-reckoning integrator.
double haversineMeters(
  double lat1,
  double lon1,
  double lat2,
  double lon2,
) {
  const double earthRadiusM = 6371008.8;
  final double dLat = _degToRad(lat2 - lat1);
  final double dLon = _degToRad(lon2 - lon1);
  final double a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_degToRad(lat1)) *
          math.cos(_degToRad(lat2)) *
          math.sin(dLon / 2) *
          math.sin(dLon / 2);
  final double c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusM * c;
}

double _degToRad(double deg) => deg * math.pi / 180.0;
