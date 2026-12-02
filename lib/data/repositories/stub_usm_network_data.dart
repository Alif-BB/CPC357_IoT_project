import '../../core/constants/app_constants.dart';
import '../../core/utils/geo_utils.dart';
import '../models/bus_route.dart';
import '../models/bus_stop.dart';
import '../models/campus_block.dart';
import '../models/route_segment.dart';
import '../models/segment_speed_profile.dart';

/// Placeholder USM Main Campus transit network used by `StubRepository`.
///
/// PLACEHOLDER DATA: Coordinates and distances below are realistic
/// approximations around USM Main Campus (5.3560, 100.3030). Replace with
/// verified USM/BHEPA survey data before field deployment.
abstract final class StubUsmNetworkData {
  // 12 placeholder campus bus stops (some shared across routes)
  static const List<BusStop> stops = [
    BusStop(
      id: 1,
      name: 'DTSP (Main Hall)', // PLACEHOLDER
      latitude: 5.3562,
      longitude: 100.3022,
    ),
    BusStop(
      id: 2,
      name: 'Library (Hamzah Sendut)', // PLACEHOLDER
      latitude: 5.3550,
      longitude: 100.3016,
    ),
    BusStop(
      id: 3,
      name: 'Dewan Kuliah', // PLACEHOLDER
      latitude: 5.3544,
      longitude: 100.3032,
    ),
    BusStop(
      id: 4,
      name: 'School of Computer Sciences', // PLACEHOLDER
      latitude: 5.3547,
      longitude: 100.3050,
    ),
    BusStop(
      id: 5,
      name: 'Muzium & Galeri', // PLACEHOLDER
      latitude: 5.3575,
      longitude: 100.3052,
    ),
    BusStop(
      id: 6,
      name: 'Padang Kawad', // PLACEHOLDER
      latitude: 5.3586,
      longitude: 100.3036,
    ),
    BusStop(
      id: 7,
      name: 'KOMCA', // PLACEHOLDER
      latitude: 5.3578,
      longitude: 100.3008,
    ),
    BusStop(
      id: 8,
      name: 'Desasiswa Tekun', // PLACEHOLDER
      latitude: 5.3572,
      longitude: 100.2986,
    ),
    BusStop(
      id: 9,
      name: 'Desasiswa Restu / Saujana', // PLACEHOLDER
      latitude: 5.3552,
      longitude: 100.2982,
    ),
    BusStop(
      id: 10,
      name: 'Desasiswa Aman Damai', // PLACEHOLDER
      latitude: 5.3536,
      longitude: 100.2995,
    ),
    BusStop(
      id: 11,
      name: 'Engineering Annex', // PLACEHOLDER
      latitude: 5.3532,
      longitude: 100.3046,
    ),
    BusStop(
      id: 12,
      name: 'BHEPA Student Centre', // PLACEHOLDER
      latitude: 5.3565,
      longitude: 100.3010,
    ),
  ];

  static final Map<int, BusStop> stopById = {
    for (final stop in stops) stop.id: stop,
  };

  static RouteSegment _buildSegment({
    required int segmentId,
    required int routeId,
    required int fromStopId,
    required int toStopId,
    required int sequenceOrder,
  }) {
    final from = stopById[fromStopId]!;
    final to = stopById[toStopId]!;
    final straightM = GeoUtils.haversineDistanceMeters(
      from.latitude,
      from.longitude,
      to.latitude,
      to.longitude,
    );
    // Approximate road curvature slightly longer than straight-line distance.
    final distanceM = double.parse((straightM * 1.15).toStringAsFixed(1));
    final midLat = (from.latitude + to.latitude) / 2;
    final midLng = (from.longitude + to.longitude) / 2;

    return RouteSegment(
      id: segmentId,
      routeId: routeId,
      fromStopId: fromStopId,
      toStopId: toStopId,
      sequenceOrder: sequenceOrder,
      distanceM: distanceM,
      waypoints: [
        GeoPoint(from.latitude, from.longitude),
        GeoPoint(midLat, midLng),
        GeoPoint(to.latitude, to.longitude),
      ],
    );
  }

  static List<RouteSegment> _buildLoopSegments({
    required int startingSegmentId,
    required int routeId,
    required List<int> loopStopIds,
  }) {
    final segments = <RouteSegment>[];
    for (var i = 0; i < loopStopIds.length; i++) {
      final fromId = loopStopIds[i];
      final toId = loopStopIds[(i + 1) % loopStopIds.length];
      segments.add(
        _buildSegment(
          segmentId: startingSegmentId + i,
          routeId: routeId,
          fromStopId: fromId,
          toStopId: toId,
          sequenceOrder: i + 1,
        ),
      );
    }
    return segments;
  }

  // 3 loop routes serving USM Main Campus
  static final List<BusRoute> routes = [
    BusRoute(
      id: 1,
      code: 'A',
      name: 'Route A • Outer Campus Loop', // PLACEHOLDER
      isActive: true,
      colorValue: 0xFF5B21B6, // Deep purple
      segments: _buildLoopSegments(
        startingSegmentId: 101,
        routeId: 1,
        loopStopIds: [1, 2, 10, 7, 6, 5, 4],
      ),
    ),
    BusRoute(
      id: 2,
      code: 'B',
      name: 'Route B • Hostel & Academic Loop', // PLACEHOLDER
      isActive: true,
      colorValue: 0xFF0284C7, // Ocean blue
      segments: _buildLoopSegments(
        startingSegmentId: 201,
        routeId: 2,
        loopStopIds: [1, 12, 8, 9, 2, 3, 4],
      ),
    ),
    BusRoute(
      id: 3,
      code: 'C',
      name: 'Route C • Central Express Loop', // PLACEHOLDER
      isActive: true,
      colorValue: 0xFF059669, // Emerald green
      segments: _buildLoopSegments(
        startingSegmentId: 301,
        routeId: 3,
        loopStopIds: [1, 3, 11, 6, 7, 12],
      ),
    ),
  ];

  static BlockNearbyStop _nearbyLink({
    required int blockId,
    required int stopId,
    required double blockLat,
    required double blockLng,
  }) {
    final stop = stopById[stopId]!;
    final rawDistance = GeoUtils.haversineDistanceMeters(
      blockLat,
      blockLng,
      stop.latitude,
      stop.longitude,
    );
    final walkDistanceM = double.parse(
      (rawDistance * AppConstants.walkingDetourFactor).toStringAsFixed(1),
    );
    final estWalkTimeS = (walkDistanceM / AppConstants.walkingSpeedMs).round();
    return BlockNearbyStop(
      blockId: blockId,
      stopId: stopId,
      walkDistanceM: walkDistanceM,
      estWalkTimeS: estWalkTimeS,
    );
  }

  // 8 placeholder campus destination blocks, each linked to 2–3 nearby stops
  static final List<CampusBlock> campusBlocks = [
    _makeBlock(
      id: 1,
      name: 'School of Computer Sciences', // PLACEHOLDER
      lat: 5.3545,
      lng: 100.3054,
      nearbyStopIds: [4, 3],
    ),
    _makeBlock(
      id: 2,
      name: 'Perpustakaan Hamzah Sendut (Library)', // PLACEHOLDER
      lat: 5.3548,
      lng: 100.3013,
      nearbyStopIds: [2, 1],
    ),
    _makeBlock(
      id: 3,
      name: 'Dewan Tuanku Syed Putra (DTSP)', // PLACEHOLDER
      lat: 5.3563,
      lng: 100.3025,
      nearbyStopIds: [1, 12],
    ),
    _makeBlock(
      id: 4,
      name: 'Dewan Kuliah (DK A–F)', // PLACEHOLDER
      lat: 5.3541,
      lng: 100.3034,
      nearbyStopIds: [3, 2, 11],
    ),
    _makeBlock(
      id: 5,
      name: 'Desasiswa Tekun', // PLACEHOLDER
      lat: 5.3575,
      lng: 100.2981,
      nearbyStopIds: [8, 9],
    ),
    _makeBlock(
      id: 6,
      name: 'Desasiswa Restu & Saujana', // PLACEHOLDER
      lat: 5.3549,
      lng: 100.2977,
      nearbyStopIds: [9, 8, 10],
    ),
    _makeBlock(
      id: 7,
      name: 'Kompleks Cahaya Siswa (KOMCA)', // PLACEHOLDER
      lat: 5.3579,
      lng: 100.3004,
      nearbyStopIds: [7, 12],
    ),
    _makeBlock(
      id: 8,
      name: 'Muzium & Galeri Tuanku Fauziah', // PLACEHOLDER
      lat: 5.3578,
      lng: 100.3055,
      nearbyStopIds: [5, 6],
    ),
  ];

  static CampusBlock _makeBlock({
    required int id,
    required String name,
    required double lat,
    required double lng,
    required List<int> nearbyStopIds,
  }) {
    return CampusBlock(
      id: id,
      name: name,
      latitude: lat,
      longitude: lng,
      nearbyStops: nearbyStopIds
          .map(
            (stopId) => _nearbyLink(
              blockId: id,
              stopId: stopId,
              blockLat: lat,
              blockLng: lng,
            ),
          )
          .toList(),
    );
  }

  // Historical speed profiles for every route segment (V_history).
  static final List<SegmentSpeedProfile> historicalSegmentSpeeds = [
    for (final route in routes)
      for (final seg in route.segments)
        SegmentSpeedProfile(
          id: seg.id * 10,
          segmentId: seg.id,
          timePeriod: 'default',
          avgSpeedKmh: _stubHistoricalSpeed(seg.id),
          sampleCount: 120,
          lastUpdated: DateTime(2026, 12, 1, 8, 0),
        ),
  ];

  static double _stubHistoricalSpeed(int segmentId) {
    // Vary baseline segment speeds realistically across campus roads (20–28 km/h).
    const speeds = [22.0, 25.0, 24.0, 27.0, 26.0, 23.0, 28.0];
    return speeds[segmentId % speeds.length];
  }
}
