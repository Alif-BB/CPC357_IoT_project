import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/providers/transit_providers.dart';

/// Tab 2: Search Location / Route Search (M1 foundation placeholder, full route
/// search built in M4).
class RouteSearchScreen extends ConsumerWidget {
  const RouteSearchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocksAsync = ref.watch(campusBlocksProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.alt_route_rounded, color: AppTheme.primaryPurple),
            SizedBox(width: 8),
            Text('Search Location'),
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
                  'Route Search (M1 Foundation)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 12),
                blocksAsync.when(
                  data: (blocks) => Text(
                    'Destination USM blocks loaded: ${blocks.length}',
                  ),
                  loading: () => const Text('Loading campus blocks...'),
                  error: (err, _) => Text('Error loading blocks: $err'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
