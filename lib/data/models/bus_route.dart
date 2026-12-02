import 'route_segment.dart';

/// Represents a USM campus bus route (`routes` table in SRD Figure 13),
/// including its ordered directed segments.
class BusRoute {
  const BusRoute({
    required this.id,
    required this.code,
    required this.name,
    required this.isActive,
    required this.colorValue,
    required this.segments,
  });

  final int id;
  final String code;
  final String name;
  final bool isActive;

  /// ARGB color integer used to draw this route's polyline and badges.
  final int colorValue;

  /// Ordered segments forming the route (sorted by `sequenceOrder`).
  final List<RouteSegment> segments;

  /// Ordered stop IDs visited along this route.
  List<int> get orderedStopIds =>
      segments.map((segment) => segment.fromStopId).toList();

  /// Returns true if this route visits [stopId].
  bool servesStop(int stopId) =>
      segments.any((s) => s.fromStopId == stopId || s.toStopId == stopId);

  factory BusRoute.fromJson(Map<String, dynamic> json) {
    final rawSegments = json['segments'] as List<dynamic>? ?? const [];
    final segments = rawSegments
        .map((seg) => RouteSegment.fromJson(seg as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => a.sequenceOrder.compareTo(b.sequenceOrder));

    return BusRoute(
      id: json['route_id'] as int,
      code: json['route_code'] as String,
      name: json['route_name'] as String,
      isActive: json['is_active'] as bool? ?? true,
      colorValue: json['color_value'] as int? ?? 0xFF5B21B6,
      segments: segments,
    );
  }
}
