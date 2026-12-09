import 'dart:async';

import 'package:admin/loyalty/loyalty_models.dart';
import 'package:admin/loyalty/loyalty_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'loyalty_fakes.dart';

void main() {
  group('accesso', () {
    for (final p in [staffProfile, customerProfile]) {
      testWidgets('profilo ${p.role.name}: "Non autorizzato", nessun controllo, nessuna lettura',
          (tester) async {
        final repo = await pumpLoyalty(tester, profile: p, repo: FakeLoyaltyRepository(rule: activeRule));
        expect(find.text('Non autorizzato'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(Switch), findsNothing);
        expect(repo.ruleLoads, 0);
        expect(repo.rewardLoads, 0);
      });
    }

    testWidgets('admin: i controlli ci sono', (tester) async {
      await pumpLoyalty(tester);
      expect(find.text('Non autorizzato'), findsNothing);
      expect(key('save-rule'), findsOneWidget);
      expect(key('add-reward'), findsOneWidget);
    });
  });

  group('regola: validazione', () {
    for (final bad in ['0', '-1', '1000,01', '1001', '', '1e3', '1.005', 'abc', '0,00']) {
      testWidgets('"$bad" -> Salva disabilitato e nessuna chiamata', (tester) async {
        final repo = await pumpLoyalty(tester);
        expect(enabled(tester, 'save-rule'), isTrue, reason: 'regola iniziale valida');
        await enterKey(tester, 'rule-points', bad);
        expect(enabled(tester, 'save-rule'), isFalse);
        expect(key('rule-preview'), findsNothing);
        await tester.tap(key('save-rule'), warnIfMissed: false);
        await tester.pump();
        expect(repo.savedRules, isEmpty);
      });
    }

    testWidgets('testo d\'errore sul campo non valido', (tester) async {
      await pumpLoyalty(tester);
      await enterKey(tester, 'rule-points', '0');
      expect(find.text('Da 0,01 a 1000 (al massimo 2 decimali)'), findsOneWidget);
      await enterKey(tester, 'rule-points', '');
      expect(find.text('Obbligatorio'), findsOneWidget);
    });
  });

  group('regola: salvataggio esatto', () {
    testWidgets('esistente: update sul posto con modo, valore e categorie (null = tutte)', (tester) async {
      final repo = await pumpLoyalty(tester);
      await tester.tap(find.text('Punti per panino ordinato'));
      await tester.pump();
      await enterKey(tester, 'rule-points', '5');
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.savedRules, hasLength(1));
      final s = repo.savedRules.single;
      expect(s.id, 'rule-1', reason: 'modifica sul posto: stesso id');
      expect(s.mode, LoyaltyMode.perItem);
      expect(s.pointsPerUnit, 5.0);
      expect(s.categoryIds, isNull, reason: '"Tutte le categorie" = null, mai lista vuota');
      expect(s.active, isTrue);
      expect(find.text('Regola salvata'), findsOneWidget);
    });

    testWidgets('nessuna regola: insert (id null), messaggio e valori iniziali', (tester) async {
      final repo = await pumpLoyalty(tester, repo: FakeLoyaltyRepository(rule: null));
      expect(find.text('Nessuna regola attiva — i clienti non accumulano punti'), findsOneWidget);
      expect(tester.widget<TextField>(key('rule-points')).controller!.text, '1');
      await enterKey(tester, 'rule-points', '2,5');
      await tester.tap(key('save-rule'));
      await settle(tester);
      final s = repo.savedRules.single;
      expect(s.id, isNull, reason: 'insert');
      expect((s.mode, s.pointsPerUnit, s.categoryIds, s.active), (LoyaltyMode.perEuro, 2.5, null, true));
      // dopo l'insert la regola è attiva: il messaggio sparisce e un secondo salvataggio è un update
      expect(find.text('Nessuna regola attiva — i clienti non accumulano punti'), findsNothing);
      await enterKey(tester, 'rule-points', '3');
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.calls, ['saveRule:null', 'saveRule:rule-new']);
    });

    testWidgets('ricarica fallita dopo un insert: il secondo salvataggio è un update, mai un secondo insert', (tester) async {
      final repo = await pumpLoyalty(tester, repo: FakeLoyaltyRepository(rule: null));
      repo.reloadError = pgErr('rete giù');
      await enterKey(tester, 'rule-points', '2');
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(find.text('Impossibile aggiornare la regola. Riprova.'), findsOneWidget);
      await enterKey(tester, 'rule-points', '3');
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.calls, ['saveRule:null', 'saveRule:rule-new'], reason: 'un solo insert');
      expect(repo.savedRules.last.pointsPerUnit, 3);
    });

    testWidgets('categorie scelte: solo gli id spuntati, nell\'ordine delle categorie', (tester) async {
      final repo = await pumpLoyalty(tester);
      await tester.tap(key('cat-all'));
      await tester.pump();
      expect(enabled(tester, 'save-rule'), isFalse, reason: 'nessuna categoria selezionata');
      expect(find.text('Seleziona almeno una categoria'), findsOneWidget);
      await tester.tap(key('cat-cat-2'));
      await tester.pump();
      await tester.tap(key('cat-cat-1'));
      await tester.pump();
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.savedRules.single.categoryIds, ['cat-1', 'cat-2']);
    });

    testWidgets('tornare a "Tutte" invia null anche con categorie ancora spuntate', (tester) async {
      final repo = await pumpLoyalty(tester,
          repo: FakeLoyaltyRepository(
              rule: const LoyaltyRule(
                  id: 'rule-1', mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: ['cat-1'], active: true)));
      expect(tester.widget<CheckboxListTile>(key('cat-cat-1')).value, isTrue);
      await tester.tap(key('cat-all'));
      await tester.pump();
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.savedRules.single.categoryIds, isNull);
    });

    testWidgets('disattiva = salva con active=false sulla stessa riga', (tester) async {
      final repo = await pumpLoyalty(tester);
      await tester.tap(key('rule-active'));
      await tester.pump();
      await tester.tap(key('save-rule'));
      await settle(tester);
      final s = repo.savedRules.single;
      expect((s.id, s.active), ('rule-1', false));
      expect(find.text('Nessuna regola attiva — i clienti non accumulano punti'), findsOneWidget);
    });

    testWidgets('regola inattiva esistente: messaggio, e riattivarla la modifica sul posto', (tester) async {
      final repo = await pumpLoyalty(tester,
          repo: FakeLoyaltyRepository(
              rule: const LoyaltyRule(
                  id: 'rule-9', mode: LoyaltyMode.perItem, pointsPerUnit: 2, categoryIds: null, active: false)));
      expect(find.text('Nessuna regola attiva — i clienti non accumulano punti'), findsOneWidget);
      expect(tester.widget<TextField>(key('rule-points')).controller!.text, '2');
      expect(tester.widget<SwitchListTile>(key('rule-active')).value, isFalse);
      await tester.tap(key('rule-active'));
      await tester.pump();
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect((repo.savedRules.single.id, repo.savedRules.single.active), ('rule-9', true));
      expect(find.text('Nessuna regola attiva — i clienti non accumulano punti'), findsNothing);
    });
  });

  group('guardia della lista di categorie vuota', () {
    testWidgets('categorie salvate non più esistenti: errore di validazione, mai una lista vuota',
        (tester) async {
      final repo = await pumpLoyalty(tester,
          repo: FakeLoyaltyRepository(
              rule: const LoyaltyRule(
                  id: 'rule-1', mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: ['cancellata'], active: true)));
      expect(tester.widget<CheckboxListTile>(key('cat-all')).value, isFalse);
      expect(tester.widget<CheckboxListTile>(key('cat-cat-1')).value, isFalse);
      expect(find.text('Seleziona almeno una categoria'), findsOneWidget);
      expect(enabled(tester, 'save-rule'), isFalse);
      await tester.tap(key('save-rule'), warnIfMissed: false);
      await tester.pump();
      expect(repo.savedRules, isEmpty);

      // spuntare una categoria esistente sblocca; l'id cancellato non viene inviato
      await tester.tap(key('cat-cat-1'));
      await tester.pump();
      expect(enabled(tester, 'save-rule'), isTrue);
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(repo.savedRules.single.categoryIds, ['cat-1']);
    });

    testWidgets('elenco categorie vuoto e "Tutte" tolto: bloccato', (tester) async {
      final repo = await pumpLoyalty(tester,
          repo: FakeLoyaltyRepository(rule: activeRule, categoryList: const []));
      await tester.tap(key('cat-all'));
      await tester.pump();
      expect(enabled(tester, 'save-rule'), isFalse);
      expect(repo.savedRules, isEmpty);
    });
  });

  group('anteprima', () {
    testWidgets('si aggiorna con modo e valore', (tester) async {
      await pumpLoyalty(tester);
      String preview() => tester.widget<Text>(key('rule-preview')).data!;
      expect(preview(), 'Ogni 1 € speso = 1 punto');
      await tester.tap(find.text('Punti per panino ordinato'));
      await tester.pump();
      await enterKey(tester, 'rule-points', '5');
      expect(preview(), 'Ogni panino ordinato = 5 punti');
      await enterKey(tester, 'rule-points', '1,5');
      expect(preview(), 'Ogni panino ordinato = 1,5 punti');
    });
  });

  group('errori', () {
    testWidgets('23505 -> "Esiste già una regola attiva", modifiche conservate, nessun testo grezzo',
        (tester) async {
      final repo = FakeLoyaltyRepository(rule: null)
        ..saveRuleError = pgErr('duplicate key value violates unique constraint "loyalty_rules_one_active"',
            code: '23505');
      await pumpLoyalty(tester, repo: repo);
      await enterKey(tester, 'rule-points', '7');
      await tester.tap(key('save-rule'));
      await settle(tester);
      expect(find.text('Esiste già una regola attiva'), findsOneWidget);
      expect(find.textContaining('duplicate key'), findsNothing);
      expect(tester.widget<TextField>(key('rule-points')).controller!.text, '7');
      expect(enabled(tester, 'save-rule'), isTrue, reason: 'si può riprovare');
    });

    testWidgets('doppio invio bloccato mentre il salvataggio è in corso', (tester) async {
      final repo = FakeLoyaltyRepository(rule: activeRule)..ruleGate = Completer<void>();
      await pumpLoyalty(tester, repo: repo);
      await tester.tap(key('save-rule'));
      await tester.pump();
      expect(enabled(tester, 'save-rule'), isFalse);
      await tester.tap(key('save-rule'), warnIfMissed: false);
      await tester.pump();
      expect(repo.savedRules, hasLength(1));
      repo.ruleGate!.complete();
      await settle(tester);
      expect(repo.savedRules, hasLength(1));
    });

    testWidgets('errore di caricamento: messaggio e Riprova', (tester) async {
      final repo = FakeLoyaltyRepository(rule: activeRule)..loadError = StateError('x');
      await pumpLoyalty(tester, repo: repo);
      expect(find.text('Impossibile caricare la fedeltà'), findsOneWidget);
      repo.loadError = null;
      await tester.tap(find.text('Riprova'));
      await settle(tester);
      expect(key('save-rule'), findsOneWidget);
    });
  });

  group('describeLoyaltyError', () {
    const generic = 'Operazione non riuscita. Riprova.';
    test('codici noti', () {
      expect(describeLoyaltyError(pgErr('x', code: '23514')), 'Valore fuori dai limiti consentiti');
      expect(describeLoyaltyError(pgErr('x', code: '23505')), 'Esiste già una regola attiva');
      expect(describeLoyaltyError(pgErr('x', code: '42501')), 'Operazione non consentita');
      expect(describeLoyaltyError(pgErr(' forbidden ')), 'Operazione non consentita');
    });
    test('FK, sconosciuti e non-Postgrest -> generico, mai testo grezzo', () {
      for (final e in [
        pgErr('violates foreign key constraint "x"', code: '23503'),
        pgErr('boom'),
        StateError('nessuna riga modificata'),
        Exception('SocketException'),
        '23505',
      ]) {
        expect(describeLoyaltyError(e), generic, reason: '$e');
      }
    });
  });
}
