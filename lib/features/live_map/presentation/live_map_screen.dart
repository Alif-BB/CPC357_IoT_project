import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/bus_route.dart';
import '../../../data/providers/transit_providers.dart';

/// Remembers which route is picked in the dropdown. `null` means all routes.
class SelectedRouteId extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int? routeId) => state = routeId;
}

final selectedRouteIdProvider = NotifierProvider<SelectedRouteId, int?>(
  SelectedRouteId.new,
);

/// Tab 1: Live Bus Map with a route filter.
class LiveMapScreen extends ConsumerWidget {
  const LiveMapScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routes = ref.watch(routesProvider).value ?? [];
    final stops = ref.watch(stopsProvider).value ?? [];
    final buses = ref.watch(liveBusesProvider).value ?? [];
    final selectedId = ref.watch(selectedRouteIdProvider);

    // Keep only what belongs to the picked route.
    final shownRoutes = routes
        .where((r) => selectedId == null || r.id == selectedId)
        .toList();
    final shownStops = stops
        .where((s) => shownRoutes.any((r) => r.servesStop(s.id)))
        .toList();
    final shownBuses = buses
        .where((b) => selectedId == null || b.routeId == selectedId)
        .toList();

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
      body: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              options: const MapOptions(
                // Wide enough to include all the stops on routes A to E.
                initialCenter: LatLng(5.3560, 100.2983),
                initialZoom: 14.7,
              ),
              children: [
                TileLayer(
                  urlTemplate: AppConstants.osmTileUrlTemplate,
                  userAgentPackageName: AppConstants.userAgentPackageName,
                ),
                PolylineLayer(
                  polylines: [
                    for (final route in shownRoutes)
                      for (final segment in route.segments)
                        if (segment.waypoints.length > 1)
                          Polyline(
                            points: [
                              for (final p in segment.waypoints)
                                LatLng(p.latitude, p.longitude),
                            ],
                            color: Color(route.colorValue),
                            strokeWidth: 4,
                          ),
                  ],
                ),
                MarkerLayer(
                  markers: [
                    for (final stop in shownStops)
                      Marker(
                        point: LatLng(stop.latitude, stop.longitude),
                        child: const Icon(Icons.circle, size: 12),
                      ),
                    for (final bus in shownBuses)
                      Marker(
                        point: LatLng(bus.latitude, bus.longitude),
                        width: 40,
                        height: 40,
                        child: _BusIcon(_routeColor(routes, bus.routeId)),
                      ),
                  ],
                ),
                const SimpleAttributionWidget(
                  source: Text('OpenStreetMap contributors'),
                ),
              ],
            ),
          ),
          // Small route dropdown in the top-right corner of the map.
          Positioned(
            top: 12,
            right: 12,
            child: Material(
              color: _routeColor(routes, selectedId),
              elevation: 3,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int?>(
                    isDense: true,
                    value: routes.any((r) => r.id == selectedId)
                        ? selectedId
                        : null,
                    // Closed button: white text on the route colour.
                    iconEnabledColor: Colors.white,
                    selectedItemBuilder: (context) => [
                      _label('All routes', Colors.white),
                      for (final r in routes)
                        _label('${r.code} - ${r.name}', Colors.white),
                    ],
                    // Open list: each name in its own route colour.
                    items: [
                      DropdownMenuItem<int?>(
                        value: null,
                        child: _label('All routes', _allColor),
                      ),
                      for (final r in routes)
                        DropdownMenuItem<int?>(
                          value: r.id,
                          child: _label(
                            '${r.code} - ${r.name}',
                            Color(r.colorValue),
                          ),
                        ),
                    ],
                    onChanged: (id) =>
                        ref.read(selectedRouteIdProvider.notifier).select(id),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

const _allColor = Color(0xFF334155);

Color _routeColor(List<BusRoute> routes, int? id) {
  for (final r in routes) {
    if (r.id == id) return Color(r.colorValue);
  }
  return _allColor;
}

Widget _label(String text, Color color) => Center(
  child: Text(
    text,
    style: TextStyle(color: color, fontWeight: FontWeight.w600),
  ),
);

/// A bus badge: white rim, route-colour circle, white bus in the middle.
class _BusIcon extends StatelessWidget {
  const _BusIcon(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 3),
        // A soft shadow lifts the bus above the map.
        boxShadow: const [
          BoxShadow(color: Colors.black45, blurRadius: 5, offset: Offset(0, 2)),
        ],
      ),
      child: const Icon(
        Icons.directions_bus_rounded,
        color: Colors.white,
        size: 22,
      ),
    );
  }
}
