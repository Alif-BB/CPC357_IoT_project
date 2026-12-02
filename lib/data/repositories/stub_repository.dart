import 'dart:async';
import 'dart:math' as math;

import '../../core/constants/app_constants.dart';
import '../../core/utils/geo_utils.dart';
import '../models/bus_route.dart';
import '../models/bus_stop.dart';
import '../models/campus_block.dart';
import '../models/live_bus.dart';
import '../models/segment_speed_profile.dart';
import 'stub_usm_network_data.dart';
import 'transit_repository.dart';

/// Internal simulation state for a single moving stub bus.
class _SimulatedBusState {
  _SimulatedBusState({
    required this.busId,
    required this.plateNumber,
    required this.route,
    required this.segmentIndex,
    required this.distanceOnSegmentM,
    required this.dwellRemainingS,
    required this.phaseOffset,
  });

  final int busId;
  final String plateNumber;
  final BusRoute route;
  int segmentIndex;
  double distanceOnSegmentM;
  int dwellRemainingS;
  final double phaseOffset;
}

/// Default local repository backed by simulated USM campus bus data.
///
/// Simulates 6 buses moving across 3 loop routes, updating every 3 seconds,
/// slowing below 5 km/h to dwell for 25 s inside 25 m stop zones, and
/// experiencing periodic congestion so adaptive ETA logic is visibly exercised.
class StubRepository implements TransitRepository {
  StubRepository() {
    _initBuses();
  }

  /// Segment ID where simulated traffic congestion occurs (Route B: Dewan
  /// Kuliah -> Computer Sciences), causing `V_smooth < 0.60 * V_history`.
  static const int _congestedSegmentId = 206;

  final List<_SimulatedBusState> _busStates = [];
  StreamController<List<LiveBus>>? _busController;
  Timer? _tickTimer;
  int _tickCount = 0;

  void _initBuses() {
    final routes = StubUsmNetworkData.routes;
    final routeA = routes[0];
    final routeB = routes[1];
    final routeC = routes[2];

    _busStates.addAll([
      _SimulatedBusState(
        busId: 1,
        plateNumber: 'Bus A1',
        route: routeA,
        segmentIndex: 0,
        distanceOnSegmentM: 40,
        dwellRemainingS: 0,
        phaseOffset: 0.0,
      ),
      _SimulatedBusState(
        busId: 2,
        plateNumber: 'Bus A2',
        route: routeA,
        segmentIndex: 3,
        distanceOnSegmentM: 80,
        dwellRemainingS: 0,
        phaseOffset: 1.4,
      ),
      _SimulatedBusState(
        busId: 3,
        plateNumber: 'Bus B1',
        route: routeB,
        segmentIndex: 1,
        distanceOnSegmentM: 50,
        dwellRemainingS: 0,
        phaseOffset: 0.7,
      ),
      _SimulatedBusState(
        busId: 4,
        plateNumber: 'Bus B2',
        route: routeB,
        segmentIndex: 5, // Approaches congested segment 206 early in demo
        distanceOnSegmentM: 10,
        dwellRemainingS: 0,
        phaseOffset: 2.1,
      ),
      _SimulatedBusState(
        busId: 5,
        plateNumber: 'Bus C1',
        route: routeC,
        segmentIndex: 0,
        distanceOnSegmentM: 60,
        dwellRemainingS: 0,
        phaseOffset: 1.1,
      ),
      _SimulatedBusState(
        busId: 6,
        plateNumber: 'Bus C2',
        route: routeC,
        segmentIndex: 3,
        distanceOnSegmentM: 30,
        dwellRemainingS: 0,
        phaseOffset: 2.8,
      ),
    ]);
  }

  @override
  Future<List<BusStop>> getStops() async => StubUsmNetworkData.stops;

  @override
  Future<List<BusRoute>> getRoutes() async => StubUsmNetworkData.routes;

  @override
  Future<List<CampusBlock>> getCampusBlocks() async =>
      StubUsmNetworkData.campusBlocks;

  @override
  Future<List<SegmentSpeedProfile>> getHistoricalSegmentSpeeds() async =>
      StubUsmNetworkData.historicalSegmentSpeeds;

  @override
  Stream<List<LiveBus>> watchLiveBuses() {
    _busController ??= StreamController<List<LiveBus>>.broadcast(
      onListen: _startSimulation,
      onCancel: _stopSimulationIfNoListeners,
    );

    // Emit current snapshot immediately on new subscriptions as well as ticking.
    return Stream<List<LiveBus>>.multi((multiController) {
      multiController.add(_snapshotBuses());
      final sub = _busController!.stream.listen(
        multiController.add,
        onError: multiController.addError,
      );
      multiController.onCancel = sub.cancel;
    });
  }

  void _startSimulation() {
    _tickTimer ??= Timer.periodic(
      const Duration(seconds: AppConstants.pollingIntervalSeconds),
      (_) {
        _tickCount++;
        _advanceBuses(AppConstants.pollingIntervalSeconds);
        if (_busController != null && !_busController!.isClosed) {
          _busController!.add(_snapshotBuses());
        }
      },
    );
  }

  void _stopSimulationIfNoListeners() {
    if (_busController != null && !_busController!.hasListener) {
      _tickTimer?.cancel();
      _tickTimer = null;
    }
  }

  void _advanceBuses(int elapsedSeconds) {
    for (final bus in _busStates) {
      final segments = bus.route.segments;
      var currentSeg = segments[bus.segmentIndex];

      // If dwelling inside the stop zone, count down the 25 s dwell timer.
      if (bus.dwellRemainingS > 0) {
        bus.dwellRemainingS = math.max(0, bus.dwellRemainingS - elapsedSeconds);
        continue;
      }

      final speedKmh = _computeSpeedKmh(bus, currentSeg.id);
      final speedMs = speedKmh / 3.6;
      var newDistance = bus.distanceOnSegmentM + speedMs * elapsedSeconds;

      // Arrived at or crossed the next stop on the loop.
      if (newDistance >= currentSeg.distanceM) {
        bus.segmentIndex = (bus.segmentIndex + 1) % segments.length;
        bus.distanceOnSegmentM = 0;
        // Start dwelling at the stop zone (25 s, < 5 km/h).
        bus.dwellRemainingS = AppConstants.dwellTimeSeconds;
      } else {
        bus.distanceOnSegmentM = newDistance;
      }
    }
  }

  double _computeSpeedKmh(_SimulatedBusState bus, int segmentId) {
    if (bus.dwellRemainingS > 0) {
      return 2.5; // Dwelling inside 25 m stop zone (< 5 km/h threshold)
    }

    // Slow down smoothly when within the 25 m stop zone at segment ends.
    final currentSeg = bus.route.segments[bus.segmentIndex];
    final nearStart = bus.distanceOnSegmentM <= AppConstants.stopZoneRadiusM;
    final nearEnd = (currentSeg.distanceM - bus.distanceOnSegmentM) <=
        AppConstants.stopZoneRadiusM;
    if (nearStart || nearEnd) {
      return 12.0;
    }

    // Simulate congestion on segment 206 or during periodic congestion window.
    final periodicCongestionWave = (_tickCount % 24) >= 12 && bus.busId == 1;
    if (segmentId == _congestedSegmentId || periodicCongestionWave) {
      return 9.5; // Below 60% of ~25 km/h historical speed -> triggers A = 0.85
    }

    // Gentle speed variation across ticks (approx. 21 to 30 km/h).
    final wave = math.sin((_tickCount * 0.45) + bus.phaseOffset);
    return double.parse((25.5 + wave * 4.5).toStringAsFixed(1));
  }

  List<LiveBus> _snapshotBuses() {
    final now = DateTime.now();
    return _busStates.map((bus) {
      final seg = bus.route.segments[bus.segmentIndex];
      final t = (seg.distanceM <= 0)
          ? 0.0
          : (bus.distanceOnSegmentM / seg.distanceM).clamp(0.0, 1.0);

      final pathPoints = seg.waypoints
          .map((p) => (latitude: p.latitude, longitude: p.longitude))
          .toList();
      final pos = GeoUtils.interpolateAlongPath(pathPoints, t);

      return LiveBus(
        id: bus.busId,
        plateNumber: bus.plateNumber,
        routeId: bus.route.id,
        latitude: pos.latitude,
        longitude: pos.longitude,
        smoothedSpeedKmh: _computeSpeedKmh(bus, seg.id),
        timestamp: now,
      );
    }).toList();
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _busController?.close();
    _busController = null;
  }
}
