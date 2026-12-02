import '../models/bus_route.dart';
import '../models/bus_stop.dart';
import '../models/campus_block.dart';
import '../models/live_bus.dart';
import '../models/segment_speed_profile.dart';

/// Abstraction over data sources for the USM Bus Tracker app.
///
/// The UI and domain logic depend only on this interface, allowing seamless
/// switching between `StubRepository` (local simulated data) and
/// `ApiRepository` (FastAPI backend) via `--dart-define=USE_STUBS`.
abstract interface class TransitRepository {
  /// Fetches all campus bus stops (`bus_stops`).
  Future<List<BusStop>> getStops();

  /// Fetches all active bus routes with ordered stops and segments (`routes`,
  /// `route_segments`).
  Future<List<BusRoute>> getRoutes();

  /// Fetches all searchable destination campus blocks and their nearby stops
  /// (`campus_blocks`, `block_nearby_stops`).
  Future<List<CampusBlock>> getCampusBlocks();

  /// Fetches historical average speeds for route segments
  /// (`segment_speed_profiles`).
  Future<List<SegmentSpeedProfile>> getHistoricalSegmentSpeeds();

  /// Streams live bus positions and smoothed speeds, polled every 3 seconds
  /// (SRD Table 2, Section 4.1).
  Stream<List<LiveBus>> watchLiveBuses();

  /// Releases timers or HTTP resources held by this repository.
  void dispose();
}
