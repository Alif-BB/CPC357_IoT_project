import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_app_source_code/app.dart';

void main() {
  testWidgets('Two-tab shell renders Live Map and Search Location tabs',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: UsmBusTrackerApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Live Map'), findsOneWidget);
    expect(find.text('Search Location'), findsOneWidget);
    expect(find.text('Live Bus Map (M1 Foundation)'), findsOneWidget);

    await tester.tap(find.text('Search Location'));
    await tester.pumpAndSettle();

    expect(find.text('Route Search (M1 Foundation)'), findsOneWidget);
  });
}
