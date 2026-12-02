/// Walking link between a campus destination block and one of its nearby
/// bus stops (`block_nearby_stops` table in SRD Figure 13).
class BlockNearbyStop {
  const BlockNearbyStop({
    required this.blockId,
    required this.stopId,
    required this.walkDistanceM,
    required this.estWalkTimeS,
  });

  final int blockId;
  final int stopId;
  final double walkDistanceM;
  final int estWalkTimeS;

  factory BlockNearbyStop.fromJson(Map<String, dynamic> json) {
    return BlockNearbyStop(
      blockId: json['block_id'] as int,
      stopId: json['stop_id'] as int,
      walkDistanceM: (json['walk_distance_m'] as num).toDouble(),
      estWalkTimeS: json['est_walk_time_s'] as int,
    );
  }
}

/// Represents a searchable USM campus destination block (`campus_blocks` table
/// in SRD Figure 13).
class CampusBlock {
  const CampusBlock({
    required this.id,
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.nearbyStops,
  });

  final int id;
  final String name;
  final double latitude;
  final double longitude;
  final List<BlockNearbyStop> nearbyStops;

  factory CampusBlock.fromJson(Map<String, dynamic> json) {
    final rawNearby = json['nearby_stops'] as List<dynamic>? ?? const [];
    return CampusBlock(
      id: json['block_id'] as int,
      name: json['block_name'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      nearbyStops: rawNearby
          .map((item) => BlockNearbyStop.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }
}
