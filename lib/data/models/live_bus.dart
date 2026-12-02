import '../../core/constants/app_constants.dart';

/// Live telemetry state of an active bus (`buses` table + Redis `bus:live:{id}`
/// cache described in SRD Section 3.8.5 and Figure 13).
///
/// The backend ingest service already filters GPS outliers and computes the
/// 3-point rolling smoothed speed (`smoothedSpeedKmh`).
class LiveBus {
  const LiveBus({
    required this.id,
    required this.plateNumber,
    required this.routeId,
    required this.latitude,
    required this.longitude,
    required this.smoothedSpeedKmh,
    required this.timestamp,
  });

  final int id;
  final String plateNumber;
  final int routeId;
  final double latitude;
  final double longitude;

  /// Latest 3-point rolling smoothed speed in km/h, or null if missing.
  final double? smoothedSpeedKmh;

  /// Timestamp when this reading was recorded on the bus/ingest pipeline.
  final DateTime timestamp;

  /// Returns true when the latest telemetry is older than
  /// [AppConstants.telemetryStaleAfterSeconds].
  bool isStaleAt(DateTime now) {
    return now.difference(timestamp).inSeconds >
        AppConstants.telemetryStaleAfterSeconds;
  }

  factory LiveBus.fromJson(Map<String, dynamic> json) {
    return LiveBus(
      id: json['bus_id'] as int,
      plateNumber: json['plate_number'] as String? ?? 'BUS-${json['bus_id']}',
      routeId: json['route_id'] as int,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      smoothedSpeedKmh: (json['smoothed_speed_kmh'] as num?)?.toDouble(),
      timestamp: DateTime.parse(json['timestamp'] as String),
    );
  }
}
