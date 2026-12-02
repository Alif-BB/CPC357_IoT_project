import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_constants.dart';
import '../models/bus_route.dart';
import '../models/bus_stop.dart';
import '../models/campus_block.dart';
import '../models/live_bus.dart';
import '../models/segment_speed_profile.dart';
import '../repositories/api_repository.dart';
import '../repositories/stub_repository.dart';
import '../repositories/transit_repository.dart';

/// Provides the active [TransitRepository] implementation.
///
/// Defaults to [StubRepository] (`USE_STUBS=true`). Pass
/// `--dart-define=USE_STUBS=false --dart-define=API_BASE_URL=...` to switch
/// to [ApiRepository] without touching any UI or calculation code.
final transitRepositoryProvider = Provider<TransitRepository>((ref) {
  final repository = AppConfig.useStubs
      ? StubRepository()
      : ApiRepository(baseUrl: AppConfig.apiBaseUrl);

  ref.onDispose(repository.dispose);
  return repository;
});

/// All campus bus stops (`bus_stops`).
final stopsProvider = FutureProvider<List<BusStop>>((ref) {
  return ref.watch(transitRepositoryProvider).getStops();
});

/// All active bus routes with ordered stops and segments.
final routesProvider = FutureProvider<List<BusRoute>>((ref) {
  return ref.watch(transitRepositoryProvider).getRoutes();
});

/// All searchable USM destination blocks and their nearby stops.
final campusBlocksProvider = FutureProvider<List<CampusBlock>>((ref) {
  return ref.watch(transitRepositoryProvider).getCampusBlocks();
});

/// Historical average speeds for each route segment (`V_history`).
final historicalSpeedsProvider =
    FutureProvider<List<SegmentSpeedProfile>>((ref) {
  return ref.watch(transitRepositoryProvider).getHistoricalSegmentSpeeds();
});

/// Live stream of active bus positions and smoothed speeds, refreshed every 3 s.
final liveBusesProvider = StreamProvider<List<LiveBus>>((ref) {
  return ref.watch(transitRepositoryProvider).watchLiveBuses();
});
