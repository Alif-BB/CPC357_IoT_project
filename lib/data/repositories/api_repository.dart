import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/constants/app_constants.dart';
import '../models/bus_route.dart';
import '../models/bus_stop.dart';
import '../models/campus_block.dart';
import '../models/live_bus.dart';
import '../models/segment_speed_profile.dart';
import 'transit_repository.dart';

/// Skeleton repository for the future FastAPI backend (SRD Section 4.1).
///
/// Activated by running Flutter with:
/// `flutter run --dart-define=USE_STUBS=false --dart-define=API_BASE_URL=http://<host>:8000`
class ApiRepository implements TransitRepository {
  ApiRepository({
    required this.baseUrl,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  static const Duration _requestTimeout = Duration(seconds: 6);

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  @override
  Future<List<BusStop>> getStops() async {
    // TODO(backend): Align endpoint path/response schema with FastAPI /stops.
    final response =
        await _client.get(_uri('/api/v1/stops')).timeout(_requestTimeout);
    _ensureSuccess(response);
    final decoded = jsonDecode(response.body) as List<dynamic>;
    return decoded
        .map((item) => BusStop.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<BusRoute>> getRoutes() async {
    // TODO(backend): Align endpoint path/response schema with FastAPI /routes.
    final response =
        await _client.get(_uri('/api/v1/routes')).timeout(_requestTimeout);
    _ensureSuccess(response);
    final decoded = jsonDecode(response.body) as List<dynamic>;
    return decoded
        .map((item) => BusRoute.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<CampusBlock>> getCampusBlocks() async {
    // TODO(backend): Align endpoint path/response schema with FastAPI /blocks.
    final response
        = await _client.get(_uri('/api/v1/blocks')).timeout(_requestTimeout);
    _ensureSuccess(response);
    final decoded = jsonDecode(response.body) as List<dynamic>;
    return decoded
        .map((item) => CampusBlock.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<SegmentSpeedProfile>> getHistoricalSegmentSpeeds() async {
    // TODO(backend): Align endpoint path/response schema with FastAPI /segment-speeds.
    final response = await _client
        .get(_uri('/api/v1/segment-speeds'))
        .timeout(_requestTimeout);
    _ensureSuccess(response);
    final decoded = jsonDecode(response.body) as List<dynamic>;
    return decoded
        .map((item) =>
            SegmentSpeedProfile.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Stream<List<LiveBus>> watchLiveBuses() async* {
    // TODO(backend): Align endpoint path/response schema with FastAPI /buses/live
    // backed by Redis hot cache (`bus:live:{bus_id}`).
    while (true) {
      final response = await _client
          .get(_uri('/api/v1/buses/live'))
          .timeout(_requestTimeout);
      _ensureSuccess(response);
      final decoded = jsonDecode(response.body) as List<dynamic>;
      yield decoded
          .map((item) => LiveBus.fromJson(item as Map<String, dynamic>))
          .toList();

      await Future<void>.delayed(
        const Duration(seconds: AppConstants.pollingIntervalSeconds),
      );
    }
  }

  void _ensureSuccess(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Server returned HTTP ${response.statusCode}',
        response.request?.url,
      );
    }
  }

  @override
  void dispose() {
    _client.close();
  }
}
