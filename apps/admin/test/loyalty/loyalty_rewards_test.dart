import 'package:admin/loyalty/loyalty_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'loyalty_fakes.dart';

Finder inReward(String id, Finder f) =>
    find.descendant(of: key('reward-$id'), matching: f);

bool dialogSaveEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(key('save-reward')).onPressed != null;

Future<void> openNew(WidgetTester tester) async {
  await tester.tap(key('add-reward'));
  await settle(tester);
}

void main() {
  testWidgets('elenco: nome, punti e badge, anche per i premi non attivi', (tester) async {
    await pumpLoyalty(tester);
    expect(inReward('rw-1', find.text('Bibita gratis')), findsOneWidget);
    expect(inReward('rw-1', find.text('50 punti')), findsOneWidget);
    expect(inReward('rw-1', find.text('Attivo')), findsOneWidget);
    expect(inReward('rw-2', find.text('Panino gratis')), findsOneWidget);
    expect(inReward('rw-2', find.text('120 punti')), findsOneWidget);
    expect(inReward('rw-2', find.text('Non attivo')), findsOneWidget);
    expect(tester.widget<Switch>(key('reward-active-rw-1')).value, isTrue);
    expect(tester.widget<Switch>(key('reward-active-rw-2')).value, isFalse);
  });

  testWidgets('nessun premio: messaggio', (tester) async {
    await pumpLoyalty(tester, repo: FakeLoyaltyRepository(rule: activeRule, rewardList: []));
    expect(find.text('Nessun premio'), findsOneWidget);
  });

  group('nuovo premio: validazione', () {
    final cases = <({String name, String cost, bool ok, String why})>[
      (name: 'Caffè', cost: '30', ok: true, why: 'valido'),
      (name: 'Caffè', cost: '1', ok: true, why: 'costo minimo 1'),
      (name: 'Caffè', cost: '1000000', ok: true, why: 'costo massimo 1000000'),
      (name: 'Caffè', cost: '007', ok: true, why: 'zeri iniziali ammessi'),
      (name: 'a' * 100, cost: '10', ok: true, why: 'nome di 100 caratteri'),
      (name: '  Caffè  ', cost: '10', ok: true, why: 'nome con spazi: ripulito'),
      (name: 'Caffè', cost: '0', ok: false, why: 'costo 0'),
      (name: 'Caffè', cost: '1000001', ok: false, why: 'costo 1000001'),
      (name: 'Caffè', cost: '99999999999', ok: false, why: 'costo enorme'),
      (name: 'Caffè', cost: '1.5', ok: false, why: 'costo decimale'),
      (name: 'Caffè', cost: '1,5', ok: false, why: 'costo decimale con virgola'),
      (name: 'Caffè', cost: '-3', ok: false, why: 'costo negativo'),
      (name: 'Caffè', cost: '1e3', ok: false, why: 'costo in notazione scientifica'),
      (name: 'Caffè', cost: '', ok: false, why: 'costo vuoto'),
      (name: '', cost: '10', ok: false, why: 'nome vuoto'),
      (name: '   ', cost: '10', ok: false, why: 'nome di soli spazi'),
      (name: 'a' * 101, cost: '10', ok: false, why: 'nome di 101 caratteri'),
    ];
    for (final c in cases) {
      testWidgets(c.why, (tester) async {
        final repo = await pumpLoyalty(tester);
        await openNew(tester);
        await enterKey(tester, 'reward-name', c.name);
        await enterKey(tester, 'reward-cost', c.cost);
        expect(dialogSaveEnabled(tester), c.ok);
        await tester.tap(key('save-reward'), warnIfMissed: false);
        await settle(tester);
        if (c.ok) {
          expect(repo.savedRewards, hasLength(1));
          expect(repo.savedRewards.single.name, c.name.trim());
          expect(repo.savedRewards.single.pointsCost, int.parse(c.cost));
          expect(repo.savedRewards.single.id, isNull, reason: 'insert');
          expect(repo.savedRewards.single.active, isTrue);
        } else {
          expect(repo.savedRewards, isEmpty);
          expect(key('reward-name'), findsOneWidget, reason: 'la finestra resta aperta');
        }
      });
    }

    testWidgets('messaggi d\'errore sui campi', (tester) async {
      await pumpLoyalty(tester);
      await openNew(tester);
      await enterKey(tester, 'reward-name', 'a' * 101);
      await enterKey(tester, 'reward-cost', '0');
      expect(find.text('Massimo 100 caratteri'), findsOneWidget);
      expect(find.text('Intero da 1 a 1.000.000'), findsOneWidget);
    });
  });

  testWidgets('nuovo premio salvato: appare nell\'elenco ricaricato', (tester) async {
    final repo = await pumpLoyalty(tester);
    await openNew(tester);
    await enterKey(tester, 'reward-name', 'Caffè');
    await enterKey(tester, 'reward-cost', '30');
    await tester.tap(key('save-reward'));
    await settle(tester);
    expect(repo.calls, ['saveReward:null']);
    expect(inReward('rw-new', find.text('Caffè')), findsOneWidget);
    expect(inReward('rw-new', find.text('30 punti')), findsOneWidget);
  });

  testWidgets('modifica: campi precompilati, update con id e stato attivo conservati', (tester) async {
    final repo = await pumpLoyalty(tester);
    await tester.tap(key('edit-reward-rw-2'));
    await settle(tester);
    expect(tester.widget<TextField>(key('reward-name')).controller!.text, 'Panino gratis');
    expect(tester.widget<TextField>(key('reward-cost')).controller!.text, '120');
    await enterKey(tester, 'reward-cost', '150');
    await tester.tap(key('save-reward'));
    await settle(tester);
    final r = repo.savedRewards.single;
    expect((r.id, r.name, r.pointsCost, r.active), ('rw-2', 'Panino gratis', 150, false));
    expect(inReward('rw-2', find.text('150 punti')), findsOneWidget);
    expect(inReward('rw-2', find.text('Non attivo')), findsOneWidget);
  });

  testWidgets('Annulla nella finestra non salva', (tester) async {
    final repo = await pumpLoyalty(tester);
    await openNew(tester);
    await enterKey(tester, 'reward-name', 'Caffè');
    await tester.tap(find.text('Annulla'));
    await settle(tester);
    expect(repo.calls, isEmpty);
  });

  testWidgets('interruttore attivo: salva il premio con active invertito, il resto invariato', (tester) async {
    final repo = await pumpLoyalty(tester);
    await tester.tap(key('reward-active-rw-1'));
    await settle(tester);
    final r = repo.savedRewards.single;
    expect((r.id, r.name, r.pointsCost, r.active), ('rw-1', 'Bibita gratis', 50, false));
    expect(inReward('rw-1', find.text('Non attivo')), findsOneWidget);
    await tester.tap(key('reward-active-rw-2'));
    await settle(tester);
    expect(repo.savedRewards.last.active, isTrue);
    expect(inReward('rw-2', find.text('Attivo')), findsOneWidget);
  });

  testWidgets('elimina: serve la conferma, Annulla non cancella', (tester) async {
    final repo = await pumpLoyalty(tester);
    await tester.tap(key('delete-reward-rw-1'));
    await settle(tester);
    expect(find.text('Eliminare il premio "Bibita gratis"?'), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await settle(tester);
    expect(repo.calls, isEmpty);
    expect(key('reward-rw-1'), findsOneWidget);

    await tester.tap(key('delete-reward-rw-1'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Elimina'));
    await settle(tester);
    expect(repo.calls, ['deleteReward:rw-1']);
    expect(key('reward-rw-1'), findsNothing);
    expect(key('reward-rw-2'), findsOneWidget);
  });

  testWidgets('errore del server: messaggio italiano, elenco ricaricato, niente testo grezzo', (tester) async {
    final repo = FakeLoyaltyRepository(rule: activeRule)
      ..saveRewardError = pgErr('new row violates check constraint "rewards_points_cost_check"', code: '23514');
    await pumpLoyalty(tester, repo: repo);
    await openNew(tester);
    await enterKey(tester, 'reward-name', 'Caffè');
    await enterKey(tester, 'reward-cost', '30');
    await tester.tap(key('save-reward'));
    await settle(tester);
    expect(find.text('Valore fuori dai limiti consentiti'), findsOneWidget);
    expect(find.textContaining('check constraint'), findsNothing);

    repo.deleteRewardError = StateError('nessuna riga modificata');
    await tester.tap(key('delete-reward-rw-1'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Elimina'));
    await settle(tester);
    expect(find.text('Operazione non riuscita. Riprova.'), findsOneWidget);
  });

  group('le modifiche ai premi non cancellano le modifiche non salvate della regola', () {
    Future<FakeLoyaltyRepository> withUnsavedRule(WidgetTester tester) async {
      final repo = await pumpLoyalty(tester);
      await tester.tap(find.text('Punti per panino ordinato'));
      await tester.pump();
      await enterKey(tester, 'rule-points', '7');
      await tester.tap(key('cat-all'));
      await tester.pump();
      await tester.tap(key('cat-cat-2'));
      await tester.pump();
      await tester.tap(key('rule-active'));
      await tester.pump();
      return repo;
    }

    void expectRuleEditsKept(WidgetTester tester) {
      expect(tester.widget<TextField>(key('rule-points')).controller!.text, '7');
      expect(tester.widget<SegmentedButton<LoyaltyMode>>(key('rule-mode')).selected, {LoyaltyMode.perItem});
      expect(tester.widget<CheckboxListTile>(key('cat-all')).value, isFalse);
      expect(tester.widget<CheckboxListTile>(key('cat-cat-2')).value, isTrue);
      expect(tester.widget<SwitchListTile>(key('rule-active')).value, isFalse);
    }

    testWidgets('interruttore attivo di un premio', (tester) async {
      final repo = await withUnsavedRule(tester);
      final loadsBefore = repo.rewardLoads;
      await tester.tap(key('reward-active-rw-1'));
      await settle(tester);
      expect(repo.rewardLoads, greaterThan(loadsBefore), reason: 'i premi sono stati ricaricati');
      expectRuleEditsKept(tester);
      expect(repo.savedRules, isEmpty);
    });

    testWidgets('modifica di un premio', (tester) async {
      final repo = await withUnsavedRule(tester);
      await tester.tap(key('edit-reward-rw-1'));
      await settle(tester);
      await enterKey(tester, 'reward-cost', '60');
      await tester.tap(key('save-reward'));
      await settle(tester);
      expect(repo.savedRewards.single.pointsCost, 60);
      expectRuleEditsKept(tester);
    });

    testWidgets('nuovo premio ed eliminazione', (tester) async {
      await withUnsavedRule(tester);
      await openNew(tester);
      await enterKey(tester, 'reward-name', 'Caffè');
      await enterKey(tester, 'reward-cost', '30');
      await tester.tap(key('save-reward'));
      await settle(tester);
      expectRuleEditsKept(tester);
      await tester.tap(key('delete-reward-rw-2'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Elimina'));
      await settle(tester);
      expectRuleEditsKept(tester);
    });

    testWidgets('anche un premio fallito lascia intatta la regola', (tester) async {
      final repo = await withUnsavedRule(tester);
      repo.saveRewardError = pgErr('x', code: '23514');
      await tester.tap(key('reward-active-rw-1'));
      await settle(tester);
      expectRuleEditsKept(tester);
    });

    testWidgets('salvando la regola, i valori inseriti restano e il premio non cambia', (tester) async {
      final repo = await withUnsavedRule(tester);
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.savedRules.single.categoryIds, ['cat-2']);
      expectRuleEditsKept(tester);
    });
  });
}
