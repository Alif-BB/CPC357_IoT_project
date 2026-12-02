/// Lightweight pure-Dart coordinate pair used in route geometry without
/// importing Flutter UI packages.
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude);

  final double latitude;
  final double longitude;

  factory GeoPoint.fromJson(Map<String, dynamic> json) {
    return GeoPoint(
      (json['latitude'] as num).toDouble(),
      (json['longitude'] as num).toDouble(),
    );
  }
}

/// Directed road segment between two consecutive stops along a bus route
/// (`route_segments` table in SRD Figure 13).
class RouteSegment {
  const RouteSegment({
    required this.id,
    required this.routeId,
    required this.fromStopId,
    required this.toStopId,
    required this.sequenceOrder,
    required this.distanceM,
    this.waypoints = const [],
  });

  final int id;
  final int routeId;
  final int fromStopId;
  final int toStopId;
  final int sequenceOrder;
  final double distanceM;

  /// Optional ordered coordinates tracing the road between `fromStopId` and
  /// `toStopId` (includes start and end points when provided).
  final List<GeoPoint> waypoints;

  factory RouteSegment.fromJson(Map<String, dynamic> json) {
    final rawPoints = json['waypoints'] as List<dynamic>? ?? const [];
    return RouteSegment(
      id: json['segment_id'] as int,
      routeId: json['route_id'] as int,
      fromStopId: json['from_stop_id'] as int,
      toStopId: json['to_stop_id'] as int,
      sequenceOrder: json['sequence_order'] as int,
      distanceM: (json['distance_m'] as num).toDouble(),
      waypoints: rawPoints
          .map((point) => GeoPoint.fromJson(point as Map<String, dynamic>))
          .toList(),
    );
  }
}
