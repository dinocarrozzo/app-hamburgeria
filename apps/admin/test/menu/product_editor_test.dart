import 'dart:async';
import 'dart:convert';

import 'package:admin/menu/menu_models.dart';
import 'package:admin/menu/menu_repository.dart';
import 'package:admin/menu/product_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'menu_fakes.dart';

class EditorHarness {
  EditorHarness({FakeMenuRepository? repo}) : repo = repo ?? FakeMenuRepository();

  final FakeMenuRepository repo;
  final List<String?> results = [];

  Future<void> open(WidgetTester tester, {Product? product}) async {
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [menuRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  final id = await Navigator.of(context).push<String>(MaterialPageRoute(
                    builder: (_) => ProductEditor(product: product, categories: [panini, bevande]),
                  ));
                  results.add(id);
                },
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }
}

Finder field(String key) => find.byKey(ValueKey(key));

Future<void> enter(WidgetTester tester, String key, String text) async {
  await tester.enterText(field(key), text);
  await tester.pump();
}

bool saveEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(const ValueKey('save-product'))).onPressed != null;

Future<void> fillValidNew(WidgetTester tester) async {
  await enter(tester, 'product-name', 'Bacon Burger');
  await enter(tester, 'product-price', '8,50');
}

void main() {
  testWidgets('nuovo prodotto: Salva disabilitato finché non è valido, poi JSON esatto e id restituito',
      (tester) async {
    final h = EditorHarness();
    await h.open(tester);
    expect(find.text('Nuovo prodotto'), findsOneWidget);
    expect(saveEnabled(tester), isFalse);
    await enter(tester, 'product-name', 'Bacon Burger');
    expect(saveEnabled(tester), isFalse, reason: 'prezzo mancante');
    await enter(tester, 'product-price', '8,50');
    expect(saveEnabled(tester), isTrue);

    await tester.tap(field('add-group'));
    await tester.pump();
    expect(saveEnabled(tester), isFalse, reason: 'gruppo senza nome');
    await enter(tester, 'group-0-name', 'Extra');
    await enter(tester, 'group-0-max', '2');
    await tester.tap(field('add-option-0'));
    await tester.pump();
    await enter(tester, 'option-0-0-name', 'bacon');
    await enter(tester, 'option-0-0-price', '1.5');
    await tester.tap(field('add-ingredient'));
    await tester.pump();
    await enter(tester, 'ingredient-0-name', 'cipolla');
    await tester.tap(field('add-ingredient'));
    await tester.pump();
    await enter(tester, 'ingredient-1-name', 'pane');
    await tester.tap(field('ingredient-1-removable'));
    await tester.pump();
    expect(saveEnabled(tester), isTrue);

    await tester.tap(field('save-product'));
    await tester.pumpAndSettle();
    expect(h.repo.savedProducts, hasLength(1));
    expect(jsonDecode(jsonEncode(h.repo.savedProducts.single.toJson())), {
      'category_id': 'cat-1',
      'name': 'Bacon Burger',
      'base_price': 8.5,
      'available': true,
      'groups': [
        {
          'name': 'Extra',
          'question': null,
          'min_select': 0,
          'max_select': 2,
          'options': [
            {'name': 'bacon', 'extra_price': 1.5, 'available': true},
          ],
        },
      ],
      'ingredients': [
        {'name': 'cipolla', 'removable': true},
        {'name': 'pane', 'removable': false},
      ],
    });
    expect(h.results, ['p-new']);
    expect(find.byType(ProductEditor), findsNothing);
  });

  group('validazione: ogni valore errato mostra l\'errore e disabilita Salva', () {
    final cases = <({String key, String value, String error, bool needsGroup, bool needsIngredient})>[
      (key: 'product-name', value: '   ', error: 'Obbligatorio', needsGroup: false, needsIngredient: false),
      (key: 'product-name', value: 'x' * 201, error: 'Massimo 200 caratteri', needsGroup: false, needsIngredient: false),
      (key: 'product-description', value: 'd' * 2001, error: 'Massimo 2000 caratteri', needsGroup: false, needsIngredient: false),
      (key: 'product-price', value: '', error: 'Prezzo non valido', needsGroup: false, needsIngredient: false),
      (key: 'product-price', value: '-1', error: 'Prezzo non valido', needsGroup: false, needsIngredient: false),
      (key: 'product-price', value: 'abc', error: 'Prezzo non valido', needsGroup: false, needsIngredient: false),
      (key: 'product-price', value: '8,555', error: 'Prezzo non valido', needsGroup: false, needsIngredient: false),
      (key: 'product-price', value: '1.234,50', error: 'Prezzo non valido', needsGroup: false, needsIngredient: false),
      (key: 'product-image', value: 'ftp://x.it/a.png', error: 'Indirizzo http(s) non valido', needsGroup: false, needsIngredient: false),
      (key: 'product-image', value: 'www.x.it', error: 'Indirizzo http(s) non valido', needsGroup: false, needsIngredient: false),
      (key: 'group-0-name', value: '', error: 'Obbligatorio', needsGroup: true, needsIngredient: false),
      (key: 'group-0-min', value: '3', error: 'Minimo oltre il massimo', needsGroup: true, needsIngredient: false),
      (key: 'group-0-min', value: '2', error: 'Minimo oltre il numero di opzioni', needsGroup: true, needsIngredient: false),
      (key: 'group-0-min', value: '-1', error: 'Numero intero ≥ 0', needsGroup: true, needsIngredient: false),
      (key: 'group-0-max', value: '1,5', error: 'Numero intero ≥ 0', needsGroup: true, needsIngredient: false),
      (key: 'option-0-0-name', value: ' ', error: 'Obbligatorio', needsGroup: true, needsIngredient: false),
      (key: 'option-0-0-price', value: '-0,50', error: 'Prezzo non valido', needsGroup: true, needsIngredient: false),
      (key: 'option-0-0-price', value: '0,001', error: 'Prezzo non valido', needsGroup: true, needsIngredient: false),
      (key: 'ingredient-0-name', value: '', error: 'Obbligatorio', needsGroup: false, needsIngredient: true),
    ];
    for (final c in cases) {
      testWidgets('${c.key} = "${c.value.length > 20 ? '${c.value.substring(0, 20)}…' : c.value}"',
          (tester) async {
        final h = EditorHarness();
        await h.open(tester);
        await fillValidNew(tester);
        if (c.needsGroup) {
          await tester.tap(field('add-group'));
          await tester.pump();
          await enter(tester, 'group-0-name', 'Extra');
          await enter(tester, 'group-0-max', '2');
          await tester.tap(field('add-option-0'));
          await tester.pump();
          await enter(tester, 'option-0-0-name', 'bacon');
        }
        if (c.needsIngredient) {
          await tester.tap(field('add-ingredient'));
          await tester.pump();
          await enter(tester, 'ingredient-0-name', 'cipolla');
        }
        expect(saveEnabled(tester), isTrue, reason: 'base valida');
        await enter(tester, c.key, c.value);
        expect(saveEnabled(tester), isFalse);
        expect(find.descendant(of: field(c.key), matching: find.text(c.error)), findsOneWidget);
        await tester.tap(field('save-product'));
        await tester.pump();
        expect(h.repo.savedProducts, isEmpty);
      });
    }
  });

  testWidgets('gruppo: minimo = numero di opzioni ok, massimo oltre le opzioni ok, minimo oltre no',
      (tester) async {
    final h = EditorHarness();
    await h.open(tester);
    await fillValidNew(tester);
    await tester.tap(field('add-group'));
    await tester.pump();
    await enter(tester, 'group-0-name', 'Extra');
    await enter(tester, 'group-0-max', '5');
    expect(saveEnabled(tester), isTrue, reason: 'max 5 con 0 opzioni e min 0: ammesso');
    await enter(tester, 'group-0-min', '1');
    expect(saveEnabled(tester), isFalse, reason: 'min 1 senza opzioni');
    expect(find.descendant(of: field('group-0-min'), matching: find.text('Minimo oltre il numero di opzioni')),
        findsOneWidget);
    await tester.tap(field('add-option-0'));
    await tester.pump();
    await enter(tester, 'option-0-0-name', 'bacon');
    expect(saveEnabled(tester), isTrue, reason: 'min 1 con 1 opzione');
    await enter(tester, 'group-0-min', '2');
    expect(saveEnabled(tester), isFalse, reason: 'min 2 con 1 opzione');
    await tester.tap(field('add-option-0'));
    await tester.pump();
    await enter(tester, 'option-0-1-name', 'uovo');
    expect(saveEnabled(tester), isTrue, reason: 'min 2 con 2 opzioni');
    await tester.tap(field('remove-option-0-1'));
    await tester.pump();
    expect(saveEnabled(tester), isFalse, reason: 'tolta un\'opzione: di nuovo min 2 con 1');
  });

  testWidgets('modifica: campi precompilati, aggiunte e rimozioni, id conservati nel JSON',
      (tester) async {
    final h = EditorHarness();
    await h.open(tester, product: classic);
    expect(find.text('Modifica prodotto'), findsOneWidget);
    expect(tester.widget<TextField>(field('product-name')).controller!.text, 'Classic');
    expect(tester.widget<TextField>(field('product-price')).controller!.text, '8,00');
    expect(tester.widget<TextField>(field('option-0-0-price')).controller!.text, '1,50');
    expect(saveEnabled(tester), isTrue);

    // togli "uovo", aggiungi "cheddar", aggiungi un gruppo, togli "pane", aggiungi "sale"
    await tester.tap(field('remove-option-0-1'));
    await tester.pump();
    await tester.tap(field('add-option-0'));
    await tester.pump();
    await enter(tester, 'option-0-1-name', 'cheddar');
    await enter(tester, 'option-0-1-price', '0,5');
    await tester.tap(field('option-0-1-available'));
    await tester.pump();
    await tester.tap(field('add-group'));
    await tester.pump();
    await enter(tester, 'group-1-name', 'Salse');
    await tester.tap(field('remove-ingredient-1'));
    await tester.pump();
    await tester.tap(field('add-ingredient'));
    await tester.pump();
    await enter(tester, 'ingredient-1-name', 'sale');
    await enter(tester, 'product-price', '9');
    await tester.tap(find.byKey(const ValueKey('product-category')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bevande').last);
    await tester.pumpAndSettle();

    await tester.tap(field('save-product'));
    await tester.pumpAndSettle();
    expect(jsonDecode(jsonEncode(h.repo.savedProducts.single.toJson())), {
      'id': 'p-1',
      'category_id': 'cat-2',
      'name': 'Classic',
      'description': 'Il nostro classico',
      'base_price': 9,
      'available': true,
      'groups': [
        {
          'id': 'g-1',
          'name': 'Extra',
          'question': null,
          'min_select': 0,
          'max_select': 2,
          'options': [
            {'id': 'o-1', 'name': 'bacon', 'extra_price': 1.5, 'available': true},
            {'name': 'cheddar', 'extra_price': 0.5, 'available': false},
          ],
        },
        {'name': 'Salse', 'question': null, 'min_select': 0, 'max_select': 1, 'options': []},
      ],
      'ingredients': [
        {'id': 'i-1', 'name': 'cipolla', 'removable': true},
        {'name': 'sale', 'removable': true},
      ],
    });
    expect(h.results, ['p-1']);
  });

  testWidgets('rimuovere un gruppo toglie anche le sue opzioni dal JSON', (tester) async {
    final h = EditorHarness();
    await h.open(tester, product: classic);
    await tester.tap(field('remove-group-0'));
    await tester.pump();
    expect(field('option-0-0-name'), findsNothing);
    await tester.tap(field('save-product'));
    await tester.pumpAndSettle();
    expect(h.repo.savedProducts.single.toJson()['groups'], isEmpty);
  });

  testWidgets('in corso: Salva disabilitato, doppio invio bloccato; errore del server -> SnackBar',
      (tester) async {
    final h = EditorHarness();
    h.repo.saveProductGate = Completer<void>();
    h.repo.saveProductError = pgCode('invalid_price');
    await h.open(tester);
    await fillValidNew(tester);
    await tester.tap(field('save-product'));
    await tester.pump();
    expect(saveEnabled(tester), isFalse);
    await tester.tap(field('save-product'), warnIfMissed: false);
    await tester.pump();
    expect(h.repo.savedProducts, hasLength(1));

    h.repo.saveProductGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Prezzo non valido'), findsOneWidget); // SnackBar, mai testo grezzo
    expect(find.byType(ProductEditor), findsOneWidget);
    expect(h.results, isEmpty);
    expect(saveEnabled(tester), isTrue);
  });

  testWidgets('doppia invocazione nello stesso frame: una sola chiamata (guardia _saving)',
      (tester) async {
    final h = EditorHarness();
    h.repo.saveProductGate = Completer<void>();
    await h.open(tester);
    await fillValidNew(tester);
    final onPressed = tester.widget<FilledButton>(field('save-product')).onPressed!;
    onPressed();
    onPressed(); // stesso callback, prima del rebuild
    await tester.pump();
    expect(h.repo.savedProducts, hasLength(1));
    h.repo.saveProductGate!.complete();
    await tester.pumpAndSettle();
    expect(h.results, ['p-new']);
  });

  testWidgets('errore sconosciuto -> messaggio generico', (tester) async {
    final h = EditorHarness();
    h.repo.saveProductError = Exception('boom: stack trace');
    await h.open(tester);
    await fillValidNew(tester);
    await tester.tap(field('save-product'));
    await tester.pumpAndSettle();
    expect(find.text('Operazione non riuscita. Riprova.'), findsOneWidget);
    expect(find.textContaining('boom'), findsNothing);
  });

  group('campo «Domanda» del gruppo (0027)', () {
    testWidgets('si compila e viene salvato ripulito; è facoltativo', (tester) async {
      final h = EditorHarness();
      await h.open(tester);
      await fillValidNew(tester);
      await tester.tap(field('add-group'));
      await tester.pump();
      await enter(tester, 'group-0-name', 'Salse');
      expect(find.descendant(of: field('group-0-question'), matching: find.text('Domanda (facoltativa)')), findsOneWidget);
      expect(saveEnabled(tester), isTrue, reason: 'la domanda è facoltativa');
      await enter(tester, 'group-0-question', '  Vuoi aggiungere salse?  ');
      await tester.tap(field('save-product'));
      await tester.pumpAndSettle();
      expect(h.repo.savedProducts.single.groups.single.toJson()['question'], 'Vuoi aggiungere salse?');
    });

    testWidgets('massimo 120 caratteri', (tester) async {
      final h = EditorHarness();
      await h.open(tester);
      await fillValidNew(tester);
      await tester.tap(field('add-group'));
      await tester.pump();
      await enter(tester, 'group-0-name', 'Salse');
      await enter(tester, 'group-0-question', 'x' * 120);
      expect(saveEnabled(tester), isTrue);
      await enter(tester, 'group-0-question', 'x' * 121);
      expect(saveEnabled(tester), isFalse);
      expect(find.descendant(of: field('group-0-question'), matching: find.text('Massimo 120 caratteri')), findsOneWidget);
    });

    testWidgets('in modifica la domanda esistente è precompilata e svuotarla invia null', (tester) async {
      final withQuestion = Product.fromJson({
        'id': 'p-9',
        'category_id': 'cat-1',
        'name': 'Big Egg',
        'base_price': 15,
        'available': true,
        'option_groups': [
          {
            'id': 'g-9',
            'name': 'Salse',
            'question': 'Vuoi aggiungere salse?',
            'min_select': 0,
            'max_select': 1,
            'options': [
              {'id': 'o-9', 'name': 'Burger', 'extra_price': 0, 'available': true},
            ],
          },
        ],
      });
      final h = EditorHarness();
      await h.open(tester, product: withQuestion);
      expect(tester.widget<TextField>(field('group-0-question')).controller!.text, 'Vuoi aggiungere salse?');
      await enter(tester, 'group-0-question', '');
      await tester.tap(field('save-product'));
      await tester.pumpAndSettle();
      final json = h.repo.savedProducts.single.groups.single.toJson();
      expect(json['id'], 'g-9');
      expect(json.containsKey('question'), isTrue);
      expect(json['question'], isNull);
    });
  });
}
