import 'package:admin/orders/order_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'orders_fakes.dart';
import 'page_harness.dart';

bool highlighted(WidgetTester tester, String id) =>
    tester.widget<OrderCard>(card(id)).highlighted;

void main() {
  testWidgets('openOrder su un ordine nuovo: evidenziato e dialogo di accettazione',
      (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: staffProfile);
    await h.emit(tester, [
      for (var i = 0; i < 12; i++)
        buildOrder(id: 'f$i', status: 'accettato', requested: DateTime(2026, 12, 8, 12, i)),
      buildOrder(id: 'n', requested: DateTime(2026, 12, 8, 14, 0)),
    ]);
    expect(highlighted(tester, 'n'), isFalse);
    h.router.openOrder('n');
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsOneWidget);
    expect(highlighted(tester, 'n'), isTrue);
    expect(highlighted(tester, 'f0'), isFalse);
    // Accettazione dal dialogo aperto dalla notifica.
    await tester.tap(find.widgetWithText(FilledButton, 'Accetta').last);
    await tester.pumpAndSettle();
    expect(h.repo.accepted.single, (id: 'n', time: null));
  });

  testWidgets('openOrder su un ordine non nuovo: nessun dialogo; portato in vista', (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: staffProfile, size: const Size(900, 700));
    await h.emit(tester, [
      for (var i = 0; i < 12; i++)
        buildOrder(id: 'f$i', status: 'accettato', requested: DateTime(2026, 12, 8, 12, i)),
      buildOrder(id: 'late', status: 'pronto', requested: DateTime(2026, 12, 8, 15, 0)),
    ]);
    expect(tester.getTopLeft(card('late')).dy, greaterThan(700));
    h.router.openOrder('late');
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsNothing);
    expect(highlighted(tester, 'late'), isTrue);
    final top = tester.getTopLeft(card('late')).dy;
    expect(top, lessThan(700));
    expect(top, greaterThanOrEqualTo(0));
  });

  testWidgets('filtri azzerati se nascondono l\'ordine (chip e sede)', (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: adminProfile);
    await h.emit(tester, [
      buildOrder(id: 'done', status: 'completato'),
      buildOrder(id: 'm', locationId: 'loc-3'),
    ]);
    await tester.tap(find.text('Tutte le sedi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Maglie').last);
    await tester.pumpAndSettle();
    expect(card('done'), findsNothing);
    h.router.openOrder('done');
    await tester.pumpAndSettle();
    expect(card('done'), findsOneWidget);
    expect(find.text('Tutte le sedi'), findsOneWidget);
    expect(tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Chiusi')).selected, isTrue);
    expect(highlighted(tester, 'done'), isTrue);
  });

  testWidgets('ordine non ancora in elenco: refetch, poi si apre quando arriva', (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: staffProfile);
    await h.emit(tester, [buildOrder(id: 'a', status: 'accettato')]);
    h.router.openOrder('nuovo-1');
    await tester.pump();
    expect(h.repo.refreshCount, 1);
    expect(find.text('Accetta ordine'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await h.emit(tester, [buildOrder(id: 'a', status: 'accettato'), buildOrder(id: 'nuovo-1')]);
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsOneWidget);
    expect(highlighted(tester, 'nuovo-1'), isTrue);
  });

  testWidgets('richiesta prima del primo caricamento: attende l\'elenco', (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: staffProfile);
    h.router.openOrder('n');
    await tester.pump();
    await h.emit(tester, [buildOrder(id: 'n')]);
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsOneWidget);
  });

  testWidgets('tap ad app chiusa (prima che la pagina esista): aperto dopo l\'accesso',
      (tester) async {
    final h = PageHarness();
    h.router.openOrder('n'); // nessuno ascolta ancora: resta in attesa nel router
    await h.pump(tester, profile: staffProfile);
    await h.emit(tester, [buildOrder(id: 'n')]);
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsOneWidget);
    expect(highlighted(tester, 'n'), isTrue);
  });

  testWidgets('id sconosciuto: "Ordine non trovato" dopo un\'attesa limitata, poi nulla',
      (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: staffProfile);
    await h.emit(tester, [buildOrder(id: 'a', status: 'accettato')]);
    h.router.openOrder('ghost');
    await tester.pump();
    await h.emit(tester, [buildOrder(id: 'a', status: 'accettato')]);
    expect(find.text('Ordine non trovato'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(find.text('Ordine non trovato'), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    // Arrivo tardivo: nessun dialogo inatteso (nessuna attesa rimasta appesa).
    await h.emit(tester, [buildOrder(id: 'ghost')]);
    await tester.pumpAndSettle();
    expect(find.text('Accetta ordine'), findsNothing);
  });
}
