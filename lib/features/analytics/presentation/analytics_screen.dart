import 'dart:convert';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class AnalyticsScreen extends StatefulWidget {
  final String apiBaseUrl;
  final int busId;

  const AnalyticsScreen({
    super.key,
    this.apiBaseUrl = 'http://10.207.154.243:8000',
    this.busId = 1,
  });

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _points = [];

  @override
  void initState() {
    super.initState();
    _fetchAnalytics();
  }

  Future<void> _fetchAnalytics() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final uri = Uri.parse(
        '${widget.apiBaseUrl}/api/v1/analytics/telemetry?bus_id=${widget.busId}&limit=500',
      );
      final res = await http.get(uri);
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      setState(() {
        _summary = Map<String, dynamic>.from(data['summary'] ?? {});
        _points = List<Map<String, dynamic>>.from(data['points'] ?? []);
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _error = 'Failed to load analytics: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.grey.shade50,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Route A Telemetry Analytics',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  GestureDetector(
                    onTap: _fetchAnalytics,
                    child: const Icon(Icons.refresh, color: Colors.deepPurple),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
                      : _points.isEmpty
                          ? const Center(child: Text('No telemetry recorded for this bus yet.'))
                          : SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildKpiRow(),
                                  const SizedBox(height: 16),
                                  _buildSpeedChartCard(),
                                  const SizedBox(height: 16),
                                  _buildTrailMapCard(),
                                ],
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }


  Widget _buildKpiRow() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _kpiCard('GPS Points', '${_summary['total_points'] ?? 0}', Icons.pin_drop),
        _kpiCard('Avg Smoothed', '${_summary['avg_smoothed_kmh'] ?? '--'} km/h', Icons.speed),
        _kpiCard('Avg Raw', '${_summary['avg_raw_kmh'] ?? '--'} km/h', Icons.show_chart),
        _kpiCard('Max Speed', '${_summary['max_speed_kmh'] ?? '--'} km/h', Icons.bolt),
      ],
    );
  }

  Widget _kpiCard(String label, String value, IconData icon) {
    return SizedBox(
      width: 165,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: Colors.deepPurple),
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
              const SizedBox(height: 6),
              Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSpeedChartCard() {
    final rawSpots = <FlSpot>[];
    final smoothSpots = <FlSpot>[];
    for (var i = 0; i < _points.length; i++) {
      rawSpots.add(FlSpot(i.toDouble(), (_points[i]['raw_speed_kmh'] as num).toDouble()));
      smoothSpots.add(FlSpot(i.toDouble(), (_points[i]['smoothed_speed_kmh'] as num).toDouble()));
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Raw GPS Speed vs. 3-Point Smoothed Speed (km/h)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 4),
            const Text(
              'Grey = Raw GPS  •  Purple = V_smooth (Ingest Pipeline)',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 220,
              child: LineChart(
                LineChartData(
                  gridData: const FlGridData(show: true),
                  titlesData: const FlTitlesData(
                    topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  borderData: FlBorderData(show: true),
                  lineBarsData: [
                    LineChartBarData(
                      spots: rawSpots,
                      isCurved: false,
                      color: Colors.grey,
                      barWidth: 1.5,
                      dotData: const FlDotData(show: false),
                    ),
                    LineChartBarData(
                      spots: smoothSpots,
                      isCurved: true,
                      color: Colors.deepPurple,
                      barWidth: 2.5,
                      dotData: const FlDotData(show: false),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrailMapCard() {
    final trail = _points
        .map((p) => LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()))
        .toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Recorded Route A Field-Test Trail',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 260,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter: trail.first,
                  initialZoom: 15.5,
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'my.usm.bustracker',
                  ),
                  PolylineLayer(
                    polylines: [
                      Polyline(points: trail, color: Colors.orange, strokeWidth: 4),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
