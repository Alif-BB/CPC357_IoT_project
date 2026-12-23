import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_vector_tiles/flutter_map_vector_tiles.dart' as vt;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/bus_route.dart';
import '../../../data/models/bus_stop.dart';
import '../../../data/models/live_bus.dart';
import '../../../data/providers/transit_providers.dart';

/// Tab 1: Live Bus Map (SRD UC-01 "View Live Bus Map" and UC-02 "View Bus
/// Route & Speed").
///
/// What this screen does:
///  * draws the OpenStreetMap map centred on USM
///  * draws each bus route as a coloured line
///  * draws every bus stop (white dot) and every live bus (coloured circle)
///  * tap a bus  -> info card with route name and speed (UC-02)
///  * tap a stop -> bottom sheet listing the routes that serve it (UC-03 shell;
///    the real ETAs are added in milestone M3)
class LiveMapScreen extends ConsumerStatefulWidget {
  const LiveMapScreen({super.key});

  @override
  ConsumerState<LiveMapScreen> createState() => _LiveMapScreenState();
}

class _LiveMapScreenState extends ConsumerState<LiveMapScreen> {
  /// The bus the user tapped (UC-02). We store only its ID, not the bus
  /// object, so the info card keeps updating as new telemetry arrives.
  int? _selectedBusId;

  @override
  Widget build(BuildContext context) {
    // `ref.watch` rebuilds this widget whenever one of these providers changes.
    final stopsAsync = ref.watch(stopsProvider);
    final routesAsync = ref.watch(routesProvider);
    final busesAsync = ref.watch(liveBusesProvider);
    final mapStyleAsync = ref.watch(mapStyleProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.directions_bus_rounded, color: AppTheme.primaryPurple),
            SizedBox(width: 8),
            Text('USM Bus Tracker'),
          ],
        ),
      ),
      body: _buildBody(stopsAsync, routesAsync, busesAsync, mapStyleAsync),
    );
  }

  // ---------------------------------------------------------------------------
  // Body: decides between error / loading / map
  // ---------------------------------------------------------------------------

  Widget _buildBody(
    AsyncValue<List<BusStop>> stopsAsync,
    AsyncValue<List<BusRoute>> routesAsync,
    AsyncValue<List<LiveBus>> busesAsync,
    AsyncValue<vt.Style> mapStyleAsync,
  ) {
    // The static data (stops and routes) failed to load: nothing to draw.
    if (stopsAsync.hasError || routesAsync.hasError) {
      return const _CenteredMessage(
        icon: Icons.error_outline_rounded,
        message: 'Could not load bus stops and routes.',
      );
    }

    final stops = stopsAsync.value;
    final routes = routesAsync.value;
    if (stops == null || routes == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // If the live stream reports an error, Riverpod keeps the previous value,
    // so `.value` still holds the last known buses. This is the behaviour
    // required by UC-01 (connection problems must not wipe the map).
    final buses = busesAsync.value ?? const <LiveBus>[];
    final hasConnectionError = busesAsync.hasError;
    final initialLoading = busesAsync.isLoading && !busesAsync.hasValue;

    final routeById = {for (final route in routes) route.id: route};
    final selectedBus = buses
        .where((bus) => bus.id == _selectedBusId)
        .firstOrNull;
    final now = DateTime.now();

    return Stack(
      fit: StackFit.expand,
      children: [
        _buildMap(stops, routes, routeById, buses, mapStyleAsync, now),

        // Status banners at the top of the map.
        Positioned(
          top: 8,
          left: 8,
          right: 8,
          child: Column(
            children: [
              if (hasConnectionError)
                _StatusBanner(
                  icon: Icons.wifi_off_rounded,
                  color: AppTheme.errorRed,
                  text: buses.isEmpty
                      ? 'Connection problem. No live bus data.'
                      : 'Connection problem. Showing last known positions.',
                )
              else if (initialLoading)
                const _StatusBanner(
                  icon: Icons.sync_rounded,
                  color: AppTheme.primaryPurple,
                  text: 'Loading live buses...',
                )
              else if (buses.isEmpty)
                const _StatusBanner(
                  icon: Icons.info_outline_rounded,
                  color: AppTheme.warningAmber,
                  text: 'No active buses',
                ),
            ],
          ),
        ),

        // Info card for the tapped bus (UC-02).
        if (selectedBus != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: _BusInfoCard(
              bus: selectedBus,
              route: routeById[selectedBus.routeId],
              isStale: selectedBus.isStaleAt(now),
              onClose: () => setState(() => _selectedBusId = null),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Map and markers
  // ---------------------------------------------------------------------------

  Widget _buildMap(
    List<BusStop> stops,
    List<BusRoute> routes,
    Map<int, BusRoute> routeById,
    List<LiveBus> buses,
    AsyncValue<vt.Style> mapStyleAsync,
    DateTime now,
  ) {
    final vectorStyle = mapStyleAsync.value;
    final attributionText = vectorStyle != null
        ? (vectorStyle.attributions.isNotEmpty
            ? vectorStyle.attributions.map((a) => a.text).join(' · ')
            : 'OpenFreeMap · OpenMapTiles · OpenStreetMap contributors')
        : 'OpenStreetMap contributors';

    return FlutterMap(
      options: MapOptions(
        initialCenter: const LatLng(
          AppConstants.usmCampusCenterLat,
          AppConstants.usmCampusCenterLng,
        ),
        initialZoom: AppConstants.defaultMapZoom,
        maxZoom: 21,
        backgroundColor: const Color(0xFFF1F5F9),
        // Tapping an empty part of the map closes the bus card.
        onTap: (_, _) => setState(() => _selectedBusId = null),
      ),
      children: [
        // Layer 1: OpenFreeMap vector tiles (no API key). Falls back to OSM
        // raster tiles if loading the vector style fails.
        if (vectorStyle != null)
          vt.VectorTileLayer(
            theme: vectorStyle.theme,
            tileProviders: vectorStyle.providers,
            rasterSources: vectorStyle.rasterSources,
            sprites: vectorStyle.sprites,
            glyphs: vectorStyle.glyphs,
          )
        else if (mapStyleAsync.hasError)
          TileLayer(
            urlTemplate: AppConstants.osmTileUrlTemplate,
            userAgentPackageName: AppConstants.userAgentPackageName,
          ),

        // Layer 2: one coloured line per route.
        PolylineLayer(
          polylines: [
            for (final route in routes)
              Polyline(
                points: _routePoints(route),
                strokeWidth: 4,
                color: Color(route.colorValue),
              ),
          ],
        ),

        // Layer 3: bus stops (drawn under the buses).
        MarkerLayer(
          markers: [for (final stop in stops) _stopMarker(stop, routes)],
        ),

        // Layer 4: live buses (drawn on top).
        MarkerLayer(
          markers: [
            for (final bus in buses)
              _busMarker(bus, routeById[bus.routeId], now),
          ],
        ),

        // Attribution required by OpenFreeMap / OpenStreetMap.
        SimpleAttributionWidget(
          source: Text(attributionText),
        ),
      ],
    );
  }

  /// Joins the waypoints of every segment into one line for the whole route.
  List<LatLng> _routePoints(BusRoute route) {
    return [
      for (final segment in route.segments)
        for (final point in segment.waypoints)
          LatLng(point.latitude, point.longitude),
    ];
  }

  /// A bus stop: white dot with a purple outline. Tap opens the stop sheet.
  Marker _stopMarker(BusStop stop, List<BusRoute> routes) {
    return Marker(
      point: LatLng(stop.latitude, stop.longitude),
      width: 26,
      height: 26,
      child: GestureDetector(
        onTap: () => _showStopSheet(stop, routes),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: AppTheme.primaryPurple, width: 3),
          ),
        ),
      ),
    );
  }

  /// A live bus: circle in the route's colour with a bus icon. Grey if its
  /// telemetry is stale. The selected bus gets a thick amber outline.
  Marker _busMarker(LiveBus bus, BusRoute? route, DateTime now) {
    final isStale = bus.isStaleAt(now);
    final isSelected = bus.id == _selectedBusId;
    final routeColor = route != null
        ? Color(route.colorValue)
        : AppTheme.primaryPurple;

    return Marker(
      point: LatLng(bus.latitude, bus.longitude),
      width: 40,
      height: 40,
      child: GestureDetector(
        onTap: () => setState(() => _selectedBusId = bus.id),
        child: Container(
          decoration: BoxDecoration(
            color: isStale ? Colors.grey : routeColor,
            shape: BoxShape.circle,
            border: Border.all(
              color: isSelected ? Colors.amber : Colors.white,
              width: isSelected ? 4 : 2,
            ),
            boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black38)],
          ),
          child: const Icon(
            Icons.directions_bus_rounded,
            size: 20,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Stop bottom sheet (UC-03 shell)
  // ---------------------------------------------------------------------------

  void _showStopSheet(BusStop stop, List<BusRoute> routes) {
    final servingRoutes = routes
        .where((route) => route.servesStop(stop.id))
        .toList();

    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                stop.name,
                style: Theme.of(sheetContext).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              const Text('Routes serving this stop'),
              const SizedBox(height: 8),
              for (final route in servingRoutes)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: Color(route.colorValue),
                    child: Text(
                      route.code,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  title: Text(route.name),
                  // TODO(M3): replace with the adaptive ETA (UC-03, UC-07).
                  trailing: const Text('ETA: coming in M3'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Small helper widgets
// =============================================================================

/// Info card shown when the user taps a bus (UC-02).
class _BusInfoCard extends StatelessWidget {
  const _BusInfoCard({
    required this.bus,
    required this.route,
    required this.isStale,
    required this.onClose,
  });

  final LiveBus bus;
  final BusRoute? route;
  final bool isStale;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final speed = bus.smoothedSpeedKmh;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    bus.plateNumber,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: onClose,
                ),
              ],
            ),
            Text(route?.name ?? 'Unknown route'),
            const SizedBox(height: 8),
            Text(
              speed == null
                  ? 'Speed: not available'
                  : 'Speed: ${speed.toStringAsFixed(1)} km/h',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            // UC-02 extension 2a: stale telemetry shows the last known speed
            // together with the time of that reading.
            Text(
              isStale
                  ? 'Last update ${_formatTime(bus.timestamp)} (signal is old)'
                  : 'Updated ${_formatTime(bus.timestamp)}',
              style: TextStyle(
                color: isStale ? AppTheme.warningAmber : Colors.black54,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Coloured pill shown at the top of the map (loading / error / no buses).
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: Colors.white),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

/// Full-screen centred icon and message (used when static data fails to load).
class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: AppTheme.errorRed),
          const SizedBox(height: 12),
          Text(message),
        ],
      ),
    );
  }
}

/// Formats a time as HH:MM:SS (no extra package needed).
String _formatTime(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}
