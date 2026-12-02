import 'dart:math' as math;

/// Pure-Dart geographic calculations (no Flutter imports so logic stays
/// completely unit-testable).
abstract final class GeoUtils {
  static const double _earthRadiusM = 6371000.0;

  /// Computes the great-circle distance in metres between two WGS-84
  /// coordinates using the Haversine formula.
  static double haversineDistanceMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final rLat1 = _degToRad(lat1);
    final rLat2 = _degToRad(lat2);

    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rLat1) *
            math.cos(rLat2) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return _earthRadiusM * c;
  }

  /// Linearly interpolates a coordinate along a polyline of `(lat, lng)` pairs
  /// at normalized fraction `t` in `[0.0, 1.0]`.
  static ({double latitude, double longitude}) interpolateAlongPath(
    List<({double latitude, double longitude})> points,
    double t,
  ) {
    if (points.isEmpty) {
      throw ArgumentError('Path must contain at least one point');
    }
    if (points.length == 1 || t <= 0.0) {
      return points.first;
    }
    if (t >= 1.0) {
      return points.last;
    }

    final segmentLengths = <double>[];
    var totalLength = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      final d = haversineDistanceMeters(
        points[i].latitude,
        points[i].longitude,
        points[i + 1].latitude,
        points[i + 1].longitude,
      );
      segmentLengths.add(d);
      totalLength += d;
    }

    if (totalLength <= 0.0) {
      return points.first;
    }

    final targetDistance = t * totalLength;
    var walked = 0.0;
    for (var i = 0; i < segmentLengths.length; i++) {
      final segLen = segmentLengths[i];
      if (walked + segLen >= targetDistance && segLen > 0) {
        final localT = (targetDistance - walked) / segLen;
        final p0 = points[i];
        final p1 = points[i + 1];
        return (
          latitude: p0.latitude + (p1.latitude - p0.latitude) * localT,
          longitude: p0.longitude + (p1.longitude - p0.longitude) * localT,
        );
      }
      walked += segLen;
    }

    return points.last;
  }

  static double _degToRad(double degrees) => degrees * (math.pi / 180.0);
}
