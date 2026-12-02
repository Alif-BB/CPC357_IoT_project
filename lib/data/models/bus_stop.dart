import '../../core/constants/app_constants.dart';

/// Represents a physical campus bus stop (`bus_stops` table in SRD Figure 13).
class BusStop {
  const BusStop({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    this.geofenceRadiusM = AppConstants.stopZoneRadiusM,
  });

  final int id;
  final String name;
  final double latitude;
  final double longitude;

  /// Geofence radius (metres) used for stop-zone dwell detection (default 25 m).
  final double geofenceRadiusM;

  factory BusStop.fromJson(Map<String, dynamic> json) {
    return BusStop(
      id: json['stop_id'] as int,
      name: json['stop_name'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      geofenceRadiusM:
          (json['geofence_radius_m'] as num?)?.toDouble() ??
              AppConstants.stopZoneRadiusM,
    );
  }
}
