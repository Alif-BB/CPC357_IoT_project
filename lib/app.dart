import 'package:material_ui/material_ui.dart';

import 'core/theme/app_theme.dart';
import 'features/live_map/presentation/live_map_screen.dart';
import 'features/route_search/presentation/route_search_screen.dart';

/// Root Material 3 application widget for the USM Bus Tracker.
class UsmBusTrackerApp extends StatelessWidget {
  const UsmBusTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'USM Bus Tracker',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const MainShellScreen(),
    );
  }
}

/// Two-tab navigation shell hosting Live Map (tab 1) and Search Location (tab 2).
class MainShellScreen extends StatefulWidget {
  const MainShellScreen({super.key});

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  int _selectedIndex = 0;

  static const List<Widget> _tabs = [
    LiveMapScreen(),
    RouteSearchScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: _tabs,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map_rounded),
            label: 'Live Map',
          ),
          NavigationDestination(
            icon: Icon(Icons.alt_route_outlined),
            selectedIcon: Icon(Icons.alt_route_rounded),
            label: 'Search Location',
          ),
        ],
      ),
    );
  }
}
