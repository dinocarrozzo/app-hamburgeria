import 'dart:ui' show Tristate;

import 'package:customer/cart/cart_controller.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

/// Special Burger con le domande standard di decisions §42 (stesso ordine di sort_order).
const specialId = 'aaaaaaaa-0000-4000-8000-000000000001';
const special = MenuProduct(
  id: specialId,
  categoryId: 'special',
  name: 'Big Egg',
  priceCents: 1500,
  groups: [
    OptionGroup(
      id: 'g-salse',
      name: 'Salse',
      question: 'Vuoi aggiungere salse?',
      sortOrder: 10,
      minSelect: 0,
      maxSelect: 2,
      options: [
        MenuOption(id: 'o-burger', name: 'Burger'),
        MenuOption(id: 'o-chipotle', name: 'Chipotle'),
        MenuOption(id: 'o-smoky', name: 'Smoky'),
      ],
    ),
    OptionGroup(
      id: 'g-formaggio',
      name: 'Formaggio fuso',
      question: 'Vuoi aggiungere formaggio fuso?',
      sortOrder: 20,
      minSelect: 0,
      maxSelect: 3,
      options: [
        MenuOption(id: 'o-scamorza', name: 'Scamorza', extraPriceCents: 100),
        MenuOption(id: 'o-emmental', name: 'Emmental', extraPriceCents: 100),
      ],
    ),
    OptionGroup(
      id: 'g-formato',
      name: 'Formato',
      question: 'Hai fame esagerata? (doppia carne)',
      sortOrder: 30,
      minSelect: 1,
      maxSelect: 1,
      options: [
        MenuOption(id: 'o-normale', name: 'Normale'),
        MenuOption(id: 'o-doppia', name: 'Doppia carne', extraPriceCents: 400),
      ],
    ),
    OptionGroup(
      id: 'g-altri',
      name: 'Condimenti a pagamento',
      question: 'Vuoi aggiungere altri ingredienti?',
      sortOrder: 50,
      minSelect: 0,
      maxSelect: 20,
      options: [
        MenuOption(id: 'o-funghi', name: 'Funghi', extraPriceCents: 50),
        MenuOption(id: 'o-uovo', name: 'Uovo occhio di bue', extraPriceCents: 100),
      ],
    ),
    OptionGroup(
      id: 'g-pane',
      name: 'Pane',
      question: 'Vuoi il pane senza glutine?',
      sortOrder: 60,
      minSelect: 0,
      maxSelect: 1,
      options: [MenuOption(id: 'o-glutine', name: 'Pane senza glutine', extraPriceCents: 300)],
    ),
  ],
);

/// Gruppo obbligatorio a scelta multipla (min 2, max 3) e uno a tre formati.
const twoMin = MenuProduct(
  id: 'aaaaaaaa-0000-4000-8000-000000000002',
  categoryId: 'special',
  name: 'Doppia scelta',
  priceCents: 1000,
  groups: [
    OptionGroup(
      id: 'g-due',
      name: 'Gusti',
      minSelect: 2,
      maxSelect: 3,
      options: [
        MenuOption(id: 'a', name: 'Alfa'),
        MenuOption(id: 'b', name: 'Beta'),
        MenuOption(id: 'c', name: 'Gamma'),
        MenuOption(id: 'd', name: 'Delta'),
      ],
    ),
    OptionGroup(
      id: 'g-tre',
      name: 'Formato',
      question: 'Hai fame esagerata? (doppia carne)',
      minSelect: 1,
      maxSelect: 1,
      options: [
        MenuOption(id: 'f1', name: 'Single'),
        MenuOption(id: 'f2', name: 'Doppio', extraPriceCents: 300),
        MenuOption(id: 'f3', name: 'Triplo', extraPriceCents: 500),
      ],
    ),
  ],
);

/// Un gruppo obbligatorio vero (Gusto, senza default) accanto al Formato che parte da «Normale».
const gustoId = 'aaaaaaaa-0000-4000-8000-000000000003';
const gustoProduct = MenuProduct(
  id: gustoId,
  categoryId: 'special',
  name: 'Con gusto',
  priceCents: 1000,
  groups: [
    OptionGroup(id: 'g-gusto', name: 'Gusto', minSelect: 1, maxSelect: 1, options: [
      MenuOption(id: 'gu1', name: 'Classico'),
      MenuOption(id: 'gu2', name: 'Piccante'),
    ]),
    OptionGroup(id: 'g-fmt', name: 'Formato', question: 'Hai fame esagerata? (doppia carne)', minSelect: 1, maxSelect: 1, options: [
      MenuOption(id: 'fm1', name: 'Single burger'),
      MenuOption(id: 'fm2', name: 'Doppio burger', extraPriceCents: 400),
    ]),
  ],
);

FakeMenuRepository menuWith(List<MenuProduct> products) => FakeMenuRepository(
  menus: {
    lequileId: Menu(
      locationId: lequileId,
      categories: [MenuCategory(id: 'special', name: 'Special Burgers', products: products)],
    ),
  },
);

FilledButton addButton(WidgetTester t) => t.widget<FilledButton>(
  find.ancestor(of: find.text('Aggiungi al carrello'), matching: find.byWidgetPredicate((w) => w is FilledButton)),
);

String linePrice(WidgetTester t) =>
    t.widget<Text>(find.descendant(of: find.byKey(const Key('line-price')), matching: find.byType(Text))).data!;

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(800, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Finder header(String groupId) => find.byKey(Key('group-header-$groupId'));
Finder summary(String groupId) => find.byKey(Key('group-summary-$groupId'));
String summaryText(WidgetTester t, String groupId) => t.widget<Text>(summary(groupId)).data!;

void main() {
  testWidgets('tutte le domande nella stessa schermata, una sotto l\'altra, senza passi', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    final titles = [
      'Vuoi aggiungere salse?',
      'Vuoi aggiungere formaggio fuso?',
      'Hai fame esagerata? (doppia carne)',
      'Vuoi aggiungere altri ingredienti?',
      'Vuoi il pane senza glutine?',
    ];
    var lastY = -1.0;
    for (final title in titles) {
      expect(find.text(title), findsOneWidget, reason: title);
      final y = t.getTopLeft(find.text(title)).dy;
      expect(y, greaterThan(lastY), reason: 'ordine: $title');
      lastY = y;
    }
    // niente guida a passi
    expect(find.text('No, grazie'), findsNothing);
    expect(find.text('Indietro'), findsNothing);
    expect(find.textContaining(RegExp(r'\d di \d')), findsNothing);
    expect(find.text('Avanti'), findsNothing);
    // il nome tecnico del gruppo non si vede quando c'è la domanda
    expect(find.text('Salse'), findsNothing);
    // barra in fondo
    expect(find.text('Aggiungi al carrello'), findsOneWidget);
  });

  testWidgets('obbligatorie aperte con badge, facoltative chiuse; tocco apre e chiude', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    // il Formato parte aperto, senza badge «obbligatorio» (Normale è già scelto)
    expect(find.text('Normale'), findsWidgets);
    expect(find.text('obbligatorio'), findsNothing);
    // facoltative: chiuse, niente badge, opzioni non visibili
    expect(find.text('Burger'), findsNothing);
    expect(find.text('Scamorza'), findsNothing);
    await t.tap(header('g-salse'));
    await t.pumpAndSettle();
    expect(find.text('Burger'), findsOneWidget);
    expect(find.text('Chipotle'), findsOneWidget);
    await t.tap(header('g-salse'));
    await t.pumpAndSettle();
    expect(find.text('Burger'), findsNothing);
  });

  testWidgets('riga chiusa con riepilogo e prezzo; prezzo totale aggiornato', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    expect(summaryText(t, 'g-salse'), 'Nessuna scelta');
    expect(summaryText(t, 'g-formato'), 'Normale');
    expect(linePrice(t), 'Totale indicativo 15 €');
    // formaggio fuso: due scelte a +1,00 € ciascuna
    await t.tap(header('g-formaggio'));
    await t.pumpAndSettle();
    await t.tap(find.text('Scamorza'));
    await t.tap(find.text('Emmental'));
    await t.pumpAndSettle();
    expect(summaryText(t, 'g-formaggio'), '2 scelte, +2 €');
    await t.tap(header('g-formaggio')); // chiude: il riepilogo resta
    await t.pumpAndSettle();
    expect(find.text('Scamorza'), findsNothing);
    expect(summaryText(t, 'g-formaggio'), '2 scelte, +2 €');
    expect(linePrice(t), 'Totale indicativo 17 €');
    // una scelta sola: nome e prezzo
    await t.tap(header('g-pane'));
    await t.pumpAndSettle();
    await t.tap(find.text('Pane senza glutine'));
    await t.pumpAndSettle();
    expect(summaryText(t, 'g-pane'), 'Pane senza glutine, +3 €');
    expect(linePrice(t), 'Totale indicativo 20 €');
    // salse gratis: nessun prezzo nel riepilogo
    await t.tap(header('g-salse'));
    await t.pumpAndSettle();
    await t.tap(find.text('Burger'));
    await t.pumpAndSettle();
    expect(summaryText(t, 'g-salse'), 'Burger');
  });

  testWidgets('«Hai fame esagerata?»: Normale già scelto, due grandi pulsanti, mai obbligatorio', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    expect(find.byKey(const Key('option-o-normale')), findsOneWidget);
    expect(find.text('Doppia carne +4 €'), findsOneWidget);
    for (final key in ['option-o-normale', 'option-o-doppia']) {
      expect(t.getSize(find.byKey(Key(key))).height, greaterThanOrEqualTo(56));
    }
    // niente obbligo: nessun badge, nessuna regola, nessun «Da scegliere», nessun bordo d'errore
    expect(find.text('obbligatorio'), findsNothing);
    expect(find.byKey(const Key('group-rule-g-formato')), findsNothing);
    expect(find.textContaining('Da scegliere'), findsNothing);
    expect(summaryText(t, 'g-formato'), 'Normale');
    // «Aggiungi» è attivo subito, al prezzo base
    expect(addButton(t).onPressed, isNotNull);
    expect(linePrice(t), 'Totale indicativo 15 €');
    // Normale è selezionato di default (letto dai lettori di schermo)
    Tristate selected(String key) =>
        t.getSemantics(find.byKey(Key(key))).getSemanticsData().flagsCollection.isSelected;
    expect(selected('option-o-normale'), Tristate.isTrue);
    expect(selected('option-o-doppia'), Tristate.isFalse);
    await t.tap(find.text('Doppia carne +4 €'));
    await t.pumpAndSettle();
    expect(linePrice(t), 'Totale indicativo 19 €');
    expect(summaryText(t, 'g-formato'), 'Doppia carne, +4 €');
    expect(selected('option-o-doppia'), Tristate.isTrue);
    // si può tornare a Normale ma non deselezionare: un secondo tocco lascia la scelta
    await t.tap(find.byKey(const Key('option-o-normale')));
    await t.pumpAndSettle();
    expect(linePrice(t), 'Totale indicativo 15 €');
    await t.tap(find.byKey(const Key('option-o-normale')));
    await t.pumpAndSettle();
    expect(selected('option-o-normale'), Tristate.isTrue);
    expect(addButton(t).onPressed, isNotNull);
  });

  testWidgets('aggiungi subito: il carrello riceve l\'opzione di default (min 1 soddisfatto)', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    await t.tap(find.text('Aggiungi al carrello'));
    await t.pumpAndSettle();
    final line = app.container.read(cartProvider).lines.single;
    expect(line.eachCents, 1500);
    expect(line.options.map((o) => o.id), ['o-normale']);
  });

  testWidgets('gli altri gruppi obbligatori (Gusto) restano obbligatori, senza default', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([gustoProduct]));
    await app.go('/product/$gustoId?location=$lequileId');
    expect(find.descendant(of: header('g-gusto'), matching: find.text('obbligatorio')), findsOneWidget);
    expect(find.descendant(of: header('g-fmt'), matching: find.text('obbligatorio')), findsNothing);
    expect(summaryText(t, 'g-gusto'), 'Da scegliere');
    expect(summaryText(t, 'g-fmt'), 'Single burger');
    expect(addButton(t).onPressed, isNull);
    expect(find.text('Da scegliere: Gusto'), findsOneWidget);
    await t.tap(find.text('Piccante'));
    await t.pumpAndSettle();
    expect(addButton(t).onPressed, isNotNull);
    expect(find.textContaining('Da scegliere'), findsNothing);
  });

  testWidgets('con tre formati resta l\'elenco a scelta singola (nessun pulsante doppio)', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([twoMin]));
    await app.go('/product/${twoMin.id}?location=$lequileId');
    expect(find.text('Doppio'), findsOneWidget);
    expect(find.byType(RadioListTile<String>), findsNWidgets(3));
    // la prima a prezzo 0 (Single) è già scelta e non si toglie
    RadioListTile<String> radio(String id) => t.widget<RadioListTile<String>>(find.byKey(Key('option-$id')));
    expect(find.text('Obbligatorio · scegli 1'), findsNothing);
    expect(summaryText(t, 'g-tre'), 'Single');
    await t.tap(find.text('Doppio'));
    await t.pumpAndSettle();
    expect(summaryText(t, 'g-tre'), 'Doppio, +3 €');
    expect(radio('f2'), isNotNull);
  });

  testWidgets('min/max in italiano: messaggi chiari, caselle spente al massimo', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special, twoMin]));
    await app.go('/product/${twoMin.id}?location=$lequileId');
    // «Gusti» richiede almeno 2 (max 3)
    expect(find.text('Obbligatorio · da 2 a 3'), findsOneWidget);
    expect(find.text('Da scegliere: Gusti'), findsOneWidget);
    await t.tap(find.text('Alfa'));
    await t.pumpAndSettle();
    expect(find.text('Scegline ancora 1 (minimo 2)'), findsOneWidget);
    expect(addButton(t).onPressed, isNull);
    await t.tap(find.text('Beta'));
    await t.tap(find.text('Gamma'));
    await t.pumpAndSettle();
    expect(find.text('Hai raggiunto il massimo: 3 scelte'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(find.byKey(const Key('option-d'))).onChanged, isNull);
    // minimo raggiunto e Formato già su «Single»: si può aggiungere subito
    expect(addButton(t).onPressed, isNotNull);
    expect(linePrice(t), 'Totale indicativo 10 €');
    await t.tap(find.text('Doppio'));
    await t.pumpAndSettle();
    expect(linePrice(t), 'Totale indicativo 13 €');
  });

  testWidgets('massimo di un gruppo facoltativo: salse (max 2)', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    await t.tap(header('g-salse'));
    await t.pumpAndSettle();
    expect(find.text('Facoltativo · fino a 2'), findsOneWidget);
    await t.tap(find.text('Burger'));
    await t.tap(find.text('Chipotle'));
    await t.pumpAndSettle();
    expect(find.text('Hai raggiunto il massimo: 2 scelte'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(find.byKey(const Key('option-o-smoky'))).onChanged, isNull);
    expect(summaryText(t, 'g-salse'), '2 scelte');
    await t.tap(find.text('Burger')); // si toglie e si libera un posto
    await t.pumpAndSettle();
    expect(find.text('Hai raggiunto il massimo: 2 scelte'), findsNothing);
    expect(t.widget<CheckboxListTile>(find.byKey(const Key('option-o-smoky'))).onChanged, isNotNull);
  });

  testWidgets('accessibilità: riga ≥ 48 dp con stato aperto/chiuso annunciato', (t) async {
    tall(t);
    final handle = t.ensureSemantics();
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    for (final id in ['g-salse', 'g-formaggio', 'g-formato', 'g-altri', 'g-pane']) {
      expect(t.getSize(header(id)).height, greaterThanOrEqualTo(48), reason: id);
    }
    Tristate expanded(String id) => t.getSemantics(header(id)).getSemanticsData().flagsCollection.isExpanded;
    expect(expanded('g-salse'), Tristate.isFalse);
    expect(expanded('g-formato'), Tristate.isTrue);
    await t.tap(header('g-salse'));
    await t.pumpAndSettle();
    expect(expanded('g-salse'), Tristate.isTrue);
    // l'etichetta letta contiene domanda, «obbligatorio» e riepilogo
    final label = t.getSemantics(header('g-formato')).label;
    expect(label, contains('Hai fame esagerata? (doppia carne)'));
    expect(label, isNot(contains('obbligatorio'))); // Normale è già scelto
    expect(label, contains('Normale'));
    handle.dispose();
  });

  testWidgets('aggiungi al carrello: le scelte di ogni domanda finiscono nel carrello', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    await t.tap(find.text('Doppia carne +4 €'));
    await t.tap(header('g-formaggio'));
    await t.pumpAndSettle();
    await t.tap(find.text('Scamorza'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aggiungi al carrello'));
    await t.pumpAndSettle();
    final line = app.container.read(cartProvider).lines.single;
    expect(line.eachCents, 1500 + 400 + 100);
    expect(line.options.map((o) => o.id).toSet(), {'o-doppia', 'o-scamorza'});
  });

  testWidgets('gruppo senza domanda: si usa il nome (retrocompatibile) e la stessa tendina', (t) async {
    tall(t);
    final app = await pumpCustomerApp(t);
    await app.go('/product/$paninoId?location=$lequileId');
    expect(find.text('Condimenti a pagamento'), findsOneWidget);
    expect(find.text('Pane'), findsOneWidget);
    await t.tap(find.text('Condimenti a pagamento'));
    await t.pumpAndSettle();
    expect(find.text('Funghi'), findsOneWidget);
  });

  testWidgets('sede di sola consultazione: titoli e prezzi senza controlli', (t) async {
    tall(t);
    final menu = FakeMenuRepository(
      menus: {
        lecceId: Menu(
          locationId: lecceId,
          categories: [
            MenuCategory(id: 'special', name: 'Special Burgers', products: [special]),
          ],
        ),
      },
    );
    final app = await pumpCustomerApp(t, menu: menu);
    await app.go('/product/$specialId?location=$lecceId');
    expect(find.text('Vuoi aggiungere salse?'), findsOneWidget);
    expect(find.text('Scamorza'), findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    expect(find.byKey(const Key('add-to-cart')), findsNothing);
  });
}
