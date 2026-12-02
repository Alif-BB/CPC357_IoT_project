import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/providers/transit_providers.dart';

/// Tab 1: Live Bus Map (M1 foundation placeholder, full map built in M2).
class LiveMapScreen extends ConsumerWidget {
  const LiveMapScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stopsAsync = ref.watch(stopsProvider);
    final routesAsync = ref.watch(routesProvider);
    final busesAsync = ref.watch(liveBusesProvider);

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
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Live Bus Map (M1 Foundation)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Stops loaded: ${stopsAsync.value?.length ?? 0}',
                ),
                Text(
                  'Routes loaded: ${routesAsync.value?.length ?? 0}',
                ),
                busesAsync.when(
                  data: (buses) => Text(
                    'Active simulated buses: ${buses.length} (updating every 3s)',
                  ),
                  loading: () => const Text('Loading live buses...'),
                  error: (err, _) => Text('Error loading buses: $err'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
