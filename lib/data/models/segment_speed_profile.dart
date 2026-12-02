/// Historical average speed for a specific route segment
/// (`segment_speed_profiles` table in SRD Figure 13).
class SegmentSpeedProfile {
  const SegmentSpeedProfile({
    required this.id,
    required this.segmentId,
    required this.timePeriod,
    required this.avgSpeedKmh,
    required this.sampleCount,
    required this.lastUpdated,
  });

  final int id;
  final int segmentId;
  final String timePeriod;
  final double avgSpeedKmh;
  final int sampleCount;
  final DateTime lastUpdated;

  factory SegmentSpeedProfile.fromJson(Map<String, dynamic> json) {
    return SegmentSpeedProfile(
      id: json['profile_id'] as int,
      segmentId: json['segment_id'] as int,
      timePeriod: json['time_period'] as String,
      avgSpeedKmh: (json['avg_speed_kmh'] as num).toDouble(),
      sampleCount: json['sample_count'] as int? ?? 0,
      lastUpdated: DateTime.parse(json['last_updated'] as String),
    );
  }
}
