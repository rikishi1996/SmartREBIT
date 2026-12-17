import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/smartrebit_update_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [200.0, 280.0]) {
    testWidgets('update remains actionable in a $width pixel panel',
        (tester) async {
      var installRequests = 0;
      var dismissRequests = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: SmartRebitUpdateCard(
                version: '1.5.5.6',
                onUpdate: () => installRequests++,
                onDismiss: () => dismissRequests++,
              ),
            ),
          ),
        ),
      ));

      final update = find.ancestor(
        of: find.text('Aggiorna'),
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      ).hitTestable();
      expect(update, findsOneWidget);
      await tester.tap(update);
      expect(installRequests, 1);

      await tester.tap(find.text('Smart REBIT 1.5.5.6 è disponibile.'));
      expect(installRequests, 2);

      await tester.tap(find.byTooltip('Chiudi avviso'));
      expect(dismissRequests, 1);
      expect(installRequests, 2);
      expect(tester.takeException(), isNull);
    });
  }
}
