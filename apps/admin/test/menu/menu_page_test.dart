import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'menu_fakes.dart';

Switch availabilitySwitch(WidgetTester tester, String productId) =>
    tester.widget<Switch>(inTile(productId, find.byKey(ValueKey('available-$productId'))));

Future<void> selectLocation(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const ValueKey('menu-location')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
}

Future<void> confirm(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(FilledButton, label));
  await tester.pumpAndSettle();
}

void main() {
  group('staff', () {
    testWidgets('sola lettura: solo i prodotti della sede e il solo interruttore', (tester) async {
      await pumpMenuPage(tester, profile: staffProfile);
      expect(find.text('Menu — Lequile'), findsOneWidget);
      expect(productTile('p-1'), findsOneWidget);
      expect(productTile('p-2'), findsOneWidget);
      expect(productTile('p-3'), findsNothing, reason: 'Speciale non è a Lequile');
      expect(find.byType(Switch), findsNWidgets(2));
      // nessun controllo di modifica nell'albero
      expect(find.byKey(const ValueKey('menu-location')), findsNothing);
      expect(find.text('Nuova categoria'), findsNothing);
      expect(find.text('Nuovo prodotto'), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(DropdownButton<String>), findsNothing);
      expect(find.text('Togli dalla sede'), findsNothing);
      expect(find.text('Aggiungi alla sede'), findsNothing);
      for (final k in ['edit-product-p-1', 'delete-product-p-1', 'price-override-p-1',
          'edit-category-cat-1', 'delete-category-cat-1']) {
        expect(find.byKey(ValueKey(k)), findsNothing, reason: k);
      }
    });

    testWidgets('prezzo effettivo della sede con "Prezzo base" se c\'è override', (tester) async {
      await pumpMenuPage(tester, profile: staffProfile);
      expect(inTile('p-2', find.text('€3,00')), findsOneWidget);
      expect(inTile('p-2', find.text('Prezzo base €2,50')), findsOneWidget);
      expect(inTile('p-1', find.text('€8,00')), findsOneWidget);
      expect(inTile('p-1', find.textContaining('Prezzo base')), findsNothing);
    });

    testWidgets('interruttore: chiama setAvailability con sede e prodotto giusti', (tester) async {
      final repo = await pumpMenuPage(tester, profile: staffProfile);
      expect(availabilitySwitch(tester, 'p-1').value, isTrue);
      expect(inTile('p-1', find.text('Disponibile')), findsOneWidget);
      await tester.tap(inTile('p-1', find.byType(Switch)));
      await tester.pumpAndSettle();
      expect(repo.availabilityCalls.single,
          (locationId: 'loc-1', productId: 'p-1', available: false));
      expect(availabilitySwitch(tester, 'p-1').value, isFalse);
      expect(inTile('p-1', find.text('Esaurito')), findsOneWidget);
    });

    testWidgets('interruttore ottimistico, disabilitato in corso, rollback sull\'errore',
        (tester) async {
      final repo = FakeMenuRepository()
        ..availabilityGate = Completer<void>()
        ..availabilityError = pgCode('forbidden');
      await pumpMenuPage(tester, profile: staffProfile, repo: repo);
      await tester.tap(inTile('p-1', find.byType(Switch)));
      await tester.pump();
      expect(availabilitySwitch(tester, 'p-1').value, isFalse, reason: 'ottimistico');
      expect(availabilitySwitch(tester, 'p-1').onChanged, isNull, reason: 'in corso');
      repo.availabilityGate!.complete();
      await tester.pumpAndSettle();
      expect(availabilitySwitch(tester, 'p-1').value, isTrue, reason: 'rollback');
      expect(availabilitySwitch(tester, 'p-1').onChanged, isNotNull);
      expect(find.text('Operazione non consentita'), findsOneWidget);
    });
  });

  group('admin', () {
    testWidgets('controlli di modifica presenti', (tester) async {
      await pumpMenuPage(tester, profile: adminProfile);
      expect(find.byKey(const ValueKey('menu-location')), findsOneWidget);
      expect(find.text('Nuova categoria'), findsOneWidget);
      expect(find.text('Nuovo prodotto'), findsOneWidget);
      for (final k in ['edit-product-p-1', 'delete-product-p-1', 'price-override-p-1',
          'edit-category-cat-1', 'delete-category-cat-1']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget, reason: k);
      }
      expect(inTile('p-3', find.text('Non in questa sede')), findsOneWidget);
      expect(inTile('p-3', find.byType(Switch)), findsNothing);
    });

    testWidgets('prezzo effettivo per la sede selezionata (anche per l\'admin)', (tester) async {
      await pumpMenuPage(tester, profile: adminProfile);
      expect(inTile('p-1', find.text('€8,00')), findsOneWidget);
      expect(inTile('p-1', find.textContaining('Prezzo base')), findsNothing);
      expect(inTile('p-2', find.text('€3,00')), findsOneWidget);
      expect(inTile('p-2', find.text('Prezzo base €2,50')), findsOneWidget);
      await selectLocation(tester, 'Lecce');
      expect(inTile('p-1', find.text('€9,00')), findsOneWidget);
      expect(inTile('p-1', find.text('Prezzo base €8,00')), findsOneWidget);
      expect(availabilitySwitch(tester, 'p-1').value, isFalse);
    });

    testWidgets('in corso per (sede, prodotto): lo stesso prodotto in un\'altra sede resta usabile',
        (tester) async {
      final repo = FakeMenuRepository()..availabilityGate = Completer<void>();
      await pumpMenuPage(tester, profile: adminProfile, repo: repo);
      await tester.tap(inTile('p-1', find.byType(Switch)));
      await tester.pump();
      expect(availabilitySwitch(tester, 'p-1').onChanged, isNull);
      await selectLocation(tester, 'Lecce');
      final s = availabilitySwitch(tester, 'p-1');
      expect(s.value, isFalse, reason: 'valore di Lecce, non quello ottimistico di Lequile');
      expect(s.onChanged, isNotNull, reason: 'nessuna chiamata in corso per Lecce');
      await tester.tap(inTile('p-1', find.byType(Switch)));
      await tester.pump();
      expect(repo.availabilityCalls, [
        (locationId: 'loc-1', productId: 'p-1', available: false),
        (locationId: 'loc-2', productId: 'p-1', available: true),
      ]);
      repo.availabilityGate!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('prezzo in sede: vuoto -> null, valore -> centesimi, non valido -> nessuna chiamata',
        (tester) async {
      final repo = await pumpMenuPage(tester, profile: adminProfile);
      final f = find.byKey(const ValueKey('price-override-p-2'));
      expect(tester.widget<TextField>(f).controller!.text, '3,00');
      await tester.enterText(f, 'abc');
      await tester.tap(find.byKey(const ValueKey('save-price-p-2')));
      await tester.pumpAndSettle();
      expect(repo.priceCalls, isEmpty);
      expect(inTile('p-2', find.text('Prezzo non valido')), findsOneWidget);

      await tester.enterText(f, '4,5');
      await tester.tap(find.byKey(const ValueKey('save-price-p-2')));
      await tester.pumpAndSettle();
      expect(repo.priceCalls.last, (locationId: 'loc-1', productId: 'p-2', cents: 450));
      expect(inTile('p-2', find.text('€4,50')), findsOneWidget);
      expect(tester.widget<TextField>(f).controller!.text, '4,50');

      await tester.enterText(f, '  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(repo.priceCalls.last, (locationId: 'loc-1', productId: 'p-2', cents: null));
      expect(inTile('p-2', find.text('€2,50')), findsOneWidget);
      expect(inTile('p-2', find.textContaining('Prezzo base')), findsNothing);
    });

    testWidgets('prezzo in sede: con un\'altra azione in corso Salva è disabilitato e il testo resta',
        (tester) async {
      final repo = FakeMenuRepository()..removeGate = Completer<void>();
      await pumpMenuPage(tester, profile: adminProfile, repo: repo);
      final f = find.byKey(const ValueKey('price-override-p-2'));
      await tester.enterText(f, '5');
      await tester.pump();
      IconButton save() =>
          tester.widget<IconButton>(find.byKey(const ValueKey('save-price-p-2')));
      expect(save().onPressed, isNotNull, reason: 'a riposo Salva è attivo');

      await tester.tap(find.byKey(const ValueKey('remove-from-location-p-1')));
      await tester.pumpAndSettle();
      await confirm(tester, 'Togli');
      await tester.pump();
      expect(repo.calls, contains('remove:loc-1:p-1'));

      expect(save().onPressed, isNull, reason: 'azione in corso: Salva disabilitato');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(repo.priceCalls, isEmpty, reason: 'invio da tastiera ignorato');
      expect(tester.widget<TextField>(f).controller!.text, '5', reason: 'il testo non viene azzerato');

      repo.removeGate!.complete();
      await tester.pumpAndSettle();
      expect(save().onPressed, isNotNull);
    });

    testWidgets('interruttore: etichetta di accessibilità con il nome del prodotto', (tester) async {
      await pumpMenuPage(tester, profile: adminProfile);
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('Classic: disponibile'), findsOneWidget);
      expect(find.bySemanticsLabel('Cola: disponibile'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('prezzo in sede: salvataggio fallito ripristina il valore salvato', (tester) async {
      final repo = FakeMenuRepository()..priceError = pgCode('forbidden');
      await pumpMenuPage(tester, profile: adminProfile, repo: repo);
      final f = find.byKey(const ValueKey('price-override-p-2'));
      await tester.enterText(f, '5');
      await tester.tap(find.byKey(const ValueKey('save-price-p-2')));
      await tester.pumpAndSettle();
      expect(repo.priceCalls.single.cents, 500);
      expect(find.text('Operazione non consentita'), findsOneWidget);
      expect(tester.widget<TextField>(f).controller!.text, '3,00');
      expect(inTile('p-2', find.text('€3,00')), findsOneWidget);
    });

    testWidgets('elimina categoria con prodotti: messaggio "La categoria contiene prodotti"',
        (tester) async {
      final repo = FakeMenuRepository()
        ..deleteCategoryError = pgCode('violates foreign key constraint', code: '23503');
      await pumpMenuPage(tester, profile: adminProfile, repo: repo);
      await tester.tap(find.byKey(const ValueKey('delete-category-cat-1')));
      await tester.pumpAndSettle();
      await confirm(tester, 'Elimina');
      expect(repo.calls, contains('deleteCategory:cat-1'));
      expect(find.text('La categoria contiene prodotti'), findsOneWidget);
      expect(find.textContaining('foreign key'), findsNothing);
    });

    testWidgets('elimina prodotto dopo conferma; Annulla non chiama nulla', (tester) async {
      final repo = await pumpMenuPage(tester, profile: adminProfile);
      await tester.tap(find.byKey(const ValueKey('delete-product-p-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(repo.calls, isNot(contains('deleteProduct:p-1')));
      await tester.tap(find.byKey(const ValueKey('delete-product-p-1')));
      await tester.pumpAndSettle();
      await confirm(tester, 'Elimina');
      expect(repo.calls, contains('deleteProduct:p-1'));
      expect(productTile('p-1'), findsNothing);
    });

    testWidgets('aggiungi alla sede e togli dalla sede', (tester) async {
      final repo = await pumpMenuPage(tester, profile: adminProfile);
      await tester.tap(inTile('p-3', find.text('Aggiungi alla sede')));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('assign:loc-1:p-3'));
      expect(inTile('p-3', find.byType(Switch)), findsOneWidget);
      await tester.tap(inTile('p-2', find.text('Togli dalla sede')));
      await tester.pumpAndSettle();
      await confirm(tester, 'Togli');
      expect(repo.calls, contains('remove:loc-1:p-2'));
      expect(inTile('p-2', find.text('Non in questa sede')), findsOneWidget);
    });

    testWidgets('nuova categoria e modifica categoria', (tester) async {
      final repo = await pumpMenuPage(tester, profile: adminProfile);
      await tester.tap(find.text('Nuova categoria'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Salva');
      expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'nome vuoto');
      await tester.enterText(find.byKey(const ValueKey('category-name')), ' Dolci ');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repo.savedCategories.single.name, 'Dolci');
      expect(repo.savedCategories.single.id, isNull);

      await tester.tap(find.byKey(const ValueKey('edit-category-cat-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('category-name')), 'Bibite');
      await tester.tap(find.widgetWithText(FilledButton, 'Salva'));
      await tester.pumpAndSettle();
      expect(repo.savedCategories.last.id, 'cat-2');
      expect(repo.savedCategories.last.name, 'Bibite');
      expect(repo.savedCategories.last.sortOrder, 2);
    });

    testWidgets('nuovo prodotto apre l\'editor e ricarica dopo il salvataggio', (tester) async {
      final repo = await pumpMenuPage(tester, profile: adminProfile);
      final loadsBefore = repo.loads;
      await tester.tap(find.text('Nuovo prodotto'));
      await tester.pumpAndSettle();
      expect(find.text('Nuovo prodotto'), findsWidgets);
      await tester.enterText(find.byKey(const ValueKey('product-name')), 'Nuovo');
      await tester.enterText(find.byKey(const ValueKey('product-price')), '5');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('save-product')));
      await tester.pumpAndSettle();
      expect(repo.savedProducts.single.name, 'Nuovo');
      expect(repo.loads, greaterThan(loadsBefore));
    });
  });

  testWidgets('errore di caricamento: messaggio e Riprova', (tester) async {
    final repo = FakeMenuRepository()..loadError = Exception('rete');
    await pumpMenuPage(tester, profile: staffProfile, repo: repo);
    expect(find.text('Impossibile caricare il menu'), findsOneWidget);
    expect(find.textContaining('rete'), findsNothing);
    repo.loadError = null;
    await tester.tap(find.text('Riprova'));
    await tester.pumpAndSettle();
    expect(productTile('p-1'), findsOneWidget);
  });
}
