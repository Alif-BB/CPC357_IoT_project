import 'package:flutter_map_vector_tiles/flutter_map_vector_tiles.dart' as vt;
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

/// Loaded MapLibre vector tile style (OpenFreeMap by default, no API key).
///
/// Kept at the root scope so switching tabs never re-downloads the style or
/// flashes blank. Disposes HTTP clients, sprites, and glyphs on teardown.
final mapStyleProvider = FutureProvider<vt.Style>((ref) async {
  var isDisposed = false;
  ref.onDispose(() => isDisposed = true);

  final style = await vt.StyleReader(
    uri: AppConfig.mapStyleUrl,
    logger: const vt.Logger.console(),
  ).read();

  if (isDisposed) {
    style.dispose();
    throw StateError('mapStyleProvider was disposed before style finished loading.');
  }

  ref.onDispose(style.dispose);
  return style;
});
