import 'package:customer/loyalty/loyalty_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 2000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  testWidgets('ospite: regola, premi senza avanzamento, invito a registrarsi', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await app.go('/loyalty');
    expect(find.text('Ogni 1 € speso = 1 punto'), findsOneWidget);
    expect(find.text('Valido su tutti i prodotti'), findsOneWidget);
    expect(find.text('Bibita omaggio'), findsOneWidget);
    expect(find.text('30 punti'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Registrati per accumulare punti con i tuoi ordini a Lequile'), findsOneWidget);
    expect(find.text('Movimenti recenti'), findsNothing);
    expect(app.loyalty.balanceCalls, isEmpty);
    await t.tap(find.text('Accedi'));
    await t.pumpAndSettle();
    expect(app.location, '/login?next=%2Floyalty');
  });

  testWidgets('registrato: saldo, premi a soglia e storico', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, userId: 'u-1');
    await app.go('/loyalty');
    expect(find.text('42 punti'), findsOneWidget);
    expect(find.text('Ti mancano 58 punti per «Panino omaggio»'), findsOneWidget);
    expect(find.text('Raggiunto: puoi usarlo nel prossimo ordine'), findsOneWidget);
    expect(find.text('Ti mancano 58 punti'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    expect(find.text("Punti dall'ordine del 12/12"), findsOneWidget);
    expect(find.text('Premio riscattato'), findsOneWidget);
    expect(find.text('+12'), findsOneWidget);
    expect(find.text('-30'), findsOneWidget);
    expect(app.loyalty.balanceCalls, contains('u-1'));
  });

  testWidgets('senza regola attiva: programma in pausa', (t) async {
    tall(t);
    final loyalty = FakeLoyaltyRepository(programValue: const LoyaltyProgram());
    final app = await pumpCustomerApp(t, loyalty: loyalty);
    await app.go('/loyalty');
    expect(find.textContaining('Il programma punti è in pausa'), findsOneWidget);
    expect(find.text('Nessun premio disponibile al momento'), findsOneWidget);
  });

  testWidgets('errore del programma: messaggio italiano e Riprova', (t) async {
    final loyalty = FakeLoyaltyRepository()..programError = ClientException();
    final app = await pumpCustomerApp(t, loyalty: loyalty);
    await app.go('/loyalty');
    expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
    loyalty.programError = null;
    await t.tap(find.text('Riprova'));
    await t.pumpAndSettle();
    expect(find.text('Ogni 1 € speso = 1 punto'), findsOneWidget);
  });

  testWidgets('registrato senza movimenti', (t) async {
    tall(t);
    final loyalty = FakeLoyaltyRepository()..movementList = [];
    final app = await pumpCustomerApp(t, userId: 'u-1', loyalty: loyalty);
    await app.go('/loyalty');
    expect(find.textContaining('Ancora nessun movimento'), findsOneWidget);
  });
}
