import 'dart:async';

import 'package:admin/news/news_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'news_fakes.dart';

Finder inNews(String id, Finder f) => find.descendant(of: key('news-$id'), matching: f);

Future<void> openNew(WidgetTester tester) async {
  await tester.tap(key('add-news'));
  await tester.pumpAndSettle();
}

Future<void> openEdit(WidgetTester tester, String id) async {
  await tester.tap(key('edit-news-$id'));
  await tester.pumpAndSettle();
}

Future<void> save(WidgetTester tester) async {
  await tester.tap(key('save-news'));
  await tester.pumpAndSettle();
}

void main() {
  group('accesso', () {
    for (final p in [staffProfile, customerProfile]) {
      testWidgets('profilo ${p.role.name}: "Non autorizzato", nessun controllo, nessuna lettura',
          (tester) async {
        final repo = await pumpNews(tester, profile: p, repo: FakeNewsRepository(items: [news('n1')]));
        expect(find.text('Non autorizzato'), findsOneWidget);
        expect(key('add-news'), findsNothing);
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Titolo'), findsNothing);
        expect(repo.listCalls, 0);
      });
    }
  });

  group('elenco', () {
    testWidgets('tutte le novità, la più recente per prima, anche programmate', (tester) async {
      final repo = FakeNewsRepository(items: [
        news('vecchia', title: 'Vecchia', at: fixedNow.subtract(const Duration(days: 30))),
        news('futura', title: 'Futura', at: fixedNow.add(const Duration(days: 3))),
        news('ieri', title: 'Ieri'),
      ]);
      await pumpNews(tester, repo: repo);
      final order = ['Futura', 'Ieri', 'Vecchia'];
      final tops = [for (final t in order) tester.getTopLeft(find.text(t)).dy];
      expect(tops, [...tops]..sort(), reason: 'ordine: $order');
      expect(tops.toSet(), hasLength(3));
    });

    testWidgets('badge solo per le novità future (orologio iniettato)', (tester) async {
      final repo = FakeNewsRepository(items: [
        news('futura', at: fixedNow.add(const Duration(minutes: 1))),
        news('adesso', at: fixedNow),
        news('passata', at: fixedNow.subtract(const Duration(minutes: 1))),
      ]);
      await pumpNews(tester, repo: repo);
      expect(inNews('futura', find.text('Bozza/Programmata')), findsOneWidget);
      expect(inNews('adesso', find.text('Bozza/Programmata')), findsNothing);
      expect(inNews('passata', find.text('Bozza/Programmata')), findsNothing);
    });

    testWidgets('etichetta sede: tutte, nome, sconosciuta', (tester) async {
      final repo = FakeNewsRepository(items: [
        news('a', location: null),
        news('b', location: 'loc-2'),
        news('c', location: 'sede-cancellata'),
      ]);
      await pumpNews(tester, repo: repo);
      expect(inNews('a', find.text('Tutte le sedi')), findsOneWidget);
      expect(inNews('b', find.text('Lecce')), findsOneWidget);
      expect(inNews('c', find.text('Sede sconosciuta')), findsOneWidget);
    });

    testWidgets('vuoto: messaggio', (tester) async {
      await pumpNews(tester);
      expect(find.text('Nessuna novità'), findsOneWidget);
    });

    testWidgets('errore di caricamento con Riprova', (tester) async {
      final repo = FakeNewsRepository(items: [news('n1')])..loadError = StateError('x');
      await pumpNews(tester, repo: repo);
      expect(find.text('Impossibile caricare le novità'), findsOneWidget);
      repo.loadError = null;
      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();
      expect(find.text('Titolo'), findsOneWidget);
    });
  });

  group('nuova novità: validazione', () {
    final cases = <({String title, String body, String image, bool ok, String why})>[
      (title: 'T', body: 'B', image: '', ok: true, why: 'minimo valido'),
      (title: 'a' * 200, body: 'b' * 5000, image: 'https://x.it/a.png', ok: true, why: 'limiti esatti e https'),
      (title: 'T', body: 'B', image: 'http://x.it/a.png', ok: true, why: 'immagine http'),
      (title: '', body: 'B', image: '', ok: false, why: 'titolo vuoto'),
      (title: '  \t', body: 'B', image: '', ok: false, why: 'titolo di soli spazi'),
      (title: 'a' * 201, body: 'B', image: '', ok: false, why: 'titolo di 201 caratteri'),
      (title: 'T', body: '', ok: false, image: '', why: 'testo vuoto'),
      (title: 'T', body: '   ', ok: false, image: '', why: 'testo di soli spazi'),
      (title: 'T', body: 'b' * 5001, image: '', ok: false, why: 'testo di 5001 caratteri'),
      (title: 'T', body: 'B', image: 'ftp://x.it/a.png', ok: false, why: 'immagine ftp'),
      (title: 'T', body: 'B', image: 'www.x.it/a.png', ok: false, why: 'immagine senza schema'),
      (title: 'T', body: 'B', image: 'javascript:alert(1)', ok: false, why: 'immagine javascript'),
      (title: 'T', body: 'B', image: 'https://x it', ok: false, why: 'immagine con spazi'),
    ];
    for (final c in cases) {
      testWidgets(c.why, (tester) async {
        final repo = await pumpNews(tester);
        await openNew(tester);
        await enterKey(tester, 'news-title', c.title);
        await enterKey(tester, 'news-body', c.body);
        await enterKey(tester, 'news-image', c.image);
        expect(saveEnabled(tester), c.ok);
        await tester.tap(key('save-news'), warnIfMissed: false);
        await tester.pumpAndSettle();
        if (c.ok) {
          expect(repo.saved, hasLength(1));
          expect(repo.saved.single.title, c.title.trim());
          expect(repo.saved.single.imageUrl, c.image.isEmpty ? null : c.image);
        } else {
          expect(repo.saved, isEmpty);
          expect(key('news-title'), findsOneWidget, reason: 'la finestra resta aperta');
        }
      });
    }

    testWidgets('messaggi d\'errore sui campi', (tester) async {
      await pumpNews(tester);
      await openNew(tester);
      await enterKey(tester, 'news-title', 'a' * 201);
      await enterKey(tester, 'news-body', 'b' * 5001);
      await enterKey(tester, 'news-image', 'ftp://x');
      expect(find.text('Massimo 200 caratteri'), findsOneWidget);
      expect(find.text('Massimo 5000 caratteri'), findsOneWidget);
      expect(find.text('Indirizzo http(s) non valido'), findsOneWidget);
    });
  });

  group('pubblicazione', () {
    testWidgets('"Pubblica subito": published_at = ora dell\'orologio, tutte le sedi, UTC', (tester) async {
      final repo = await pumpNews(tester);
      await openNew(tester);
      await fillValid(tester);
      await save(tester);
      final s = repo.saved.single;
      expect(s.id, isNull, reason: 'insert');
      expect(s.publishedAt, fixedNow);
      expect(s.locationId, isNull);
      expect(s.toRow()['published_at'], fixedNow.toUtc().toIso8601String());
      expect(s.toRow()['published_at'], endsWith('Z'));
      expect(repo.listCalls, 2, reason: 'caricamento + ricarica dopo la scrittura');
    });

    testWidgets('l\'orologio avanza fra apertura e invio: vale l\'ora dell\'invio', (tester) async {
      var now = fixedNow;
      final repo = await pumpNews(tester, clock: () => now);
      await openNew(tester);
      await fillValid(tester);
      now = fixedNow.add(const Duration(minutes: 7));
      await save(tester);
      expect(repo.saved.single.publishedAt, fixedNow.add(const Duration(minutes: 7)));
    });

    testWidgets('"Programma": data e ora scelte, nel futuro, salvate in UTC', (tester) async {
      final pickers = FakePickers(date: DateTime(2026, 12, 24), time: const TimeOfDay(hour: 18, minute: 30));
      final repo = await pumpNews(tester, pickers: pickers);
      await openNew(tester);
      await fillValid(tester);
      await tester.tap(find.text('Programma'));
      await tester.pump();
      expect(saveEnabled(tester), isFalse, reason: 'data e ora non ancora scelte');
      expect(find.text('Scegli data e ora'), findsOneWidget);
      await tester.tap(key('news-pick-date'));
      await tester.pump();
      await tester.tap(key('news-pick-time'));
      await tester.pump();
      expect(saveEnabled(tester), isTrue);
      expect(pickers.lastDateArgs!.first, DateTime(2026, 12, 9), reason: 'non si può scegliere un giorno passato');
      await save(tester);
      final s = repo.saved.single;
      expect(s.publishedAt, DateTime(2026, 12, 24, 18, 30));
      expect(s.toRow()['published_at'], DateTime(2026, 12, 24, 18, 30).toUtc().toIso8601String());
      expect(s.toRow()['published_at'], endsWith('Z'));
    });

    testWidgets('nuova novità programmata nel passato: errore e nessun salvataggio', (tester) async {
      final pickers = FakePickers(date: DateTime(2026, 12, 9), time: const TimeOfDay(hour: 11, minute: 59));
      final repo = await pumpNews(tester, pickers: pickers);
      await openNew(tester);
      await fillValid(tester);
      await tester.tap(find.text('Programma'));
      await tester.pump();
      await tester.tap(key('news-pick-date'));
      await tester.pump();
      await tester.tap(key('news-pick-time'));
      await tester.pump();
      expect(find.text('La data non può essere nel passato'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);
      await tester.tap(key('save-news'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(repo.saved, isEmpty);

      // un minuto dopo l'ora corrente va bene; l'ora esatta pure (non è nel passato)
      pickers.time = const TimeOfDay(hour: 12, minute: 0);
      await tester.tap(key('news-pick-time'));
      await tester.pump();
      expect(find.text('La data non può essere nel passato'), findsNothing);
      expect(saveEnabled(tester), isTrue);
    });

    testWidgets('cambiare idea: da "Programma" a "Pubblica subito" ignora la data scelta', (tester) async {
      final pickers = FakePickers(date: DateTime(2026, 12, 1), time: const TimeOfDay(hour: 8, minute: 0));
      final repo = await pumpNews(tester, pickers: pickers);
      await openNew(tester);
      await fillValid(tester);
      await tester.tap(find.text('Programma'));
      await tester.pump();
      await tester.tap(key('news-pick-date'));
      await tester.pump();
      await tester.tap(key('news-pick-time'));
      await tester.pump();
      expect(saveEnabled(tester), isFalse);
      await tester.tap(find.text('Pubblica subito'));
      await tester.pump();
      expect(saveEnabled(tester), isTrue);
      await save(tester);
      expect(repo.saved.single.publishedAt, fixedNow);
    });

    testWidgets('i selettori reali si aprono', (tester) async {
      await pumpNews(tester);
      await openNew(tester);
      await tester.tap(find.text('Programma'));
      await tester.pump();
      await tester.tap(key('news-pick-date'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.tap(key('news-pick-time'));
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsOneWidget);
    });
  });

  group('modifica', () {
    testWidgets('novità già pubblicata (data passata): la data resta e il controllo sul passato non blocca',
        (tester) async {
      final old = fixedNow.subtract(const Duration(days: 40));
      final repo = FakeNewsRepository(items: [news('n1', title: 'Vecchia', at: old)]);
      await pumpNews(tester, repo: repo);
      await openEdit(tester, 'n1');
      expect(tester.widget<TextField>(key('news-title')).controller!.text, 'Vecchia');
      expect(key('news-publish-mode'), findsNothing);
      expect(find.textContaining('Già pubblicata il'), findsOneWidget);
      expect(saveEnabled(tester), isTrue);
      await enterKey(tester, 'news-title', 'Vecchia corretta');
      await save(tester);
      final s = repo.saved.single;
      expect(s.id, 'n1', reason: 'update');
      expect(s.title, 'Vecchia corretta');
      expect(s.publishedAt, old, reason: 'data invariata');
      expect(s.toRow()['published_at'], old.toUtc().toIso8601String());
    });

    testWidgets('novità ancora programmata: precompilata e validata contro l\'orologio', (tester) async {
      final when = DateTime(2026, 12, 20, 19, 15);
      final pickers = FakePickers(date: DateTime(2026, 12, 8), time: const TimeOfDay(hour: 19, minute: 15));
      final repo = FakeNewsRepository(items: [news('n1', at: when)]);
      await pumpNews(tester, repo: repo, pickers: pickers);
      await openEdit(tester, 'n1');
      expect(key('news-publish-mode'), findsOneWidget);
      expect(find.text('20/12/2026'), findsOneWidget);
      expect(find.text('19:15'), findsOneWidget);
      expect(saveEnabled(tester), isTrue, reason: 'data programmata nel futuro');

      await tester.tap(key('news-pick-date')); // ieri: nel passato
      await tester.pump();
      expect(find.text('La data non può essere nel passato'), findsOneWidget);
      expect(saveEnabled(tester), isFalse);

      pickers.date = DateTime(2026, 12, 31);
      await tester.tap(key('news-pick-date'));
      await tester.pump();
      await save(tester);
      expect(repo.saved.single.publishedAt, DateTime(2026, 12, 31, 19, 15));
      expect(repo.saved.single.id, 'n1');
    });

    testWidgets('programmata -> "Pubblica subito": published_at = ora', (tester) async {
      final repo = FakeNewsRepository(items: [news('n1', at: fixedNow.add(const Duration(days: 5)))]);
      await pumpNews(tester, repo: repo);
      await openEdit(tester, 'n1');
      await tester.tap(find.text('Pubblica subito'));
      await tester.pump();
      await save(tester);
      expect(repo.saved.single.publishedAt, fixedNow);
    });

    testWidgets('l\'orario programmato passa mentre la finestra è aperta: invio respinto', (tester) async {
      var now = fixedNow;
      final repo = FakeNewsRepository(items: [news('n1', at: fixedNow.add(const Duration(minutes: 30)))]);
      await pumpNews(tester, repo: repo, clock: () => now);
      await openEdit(tester, 'n1');
      expect(saveEnabled(tester), isTrue);
      now = fixedNow.add(const Duration(hours: 1));
      await tester.tap(key('save-news')); // il pulsante era ancora abilitato: l'invio ricontrolla
      await tester.pumpAndSettle();
      expect(repo.saved, isEmpty);
      expect(find.text('La data non può essere nel passato'), findsOneWidget);
    });

    testWidgets('sede non nell\'elenco: il menu non va in errore e mostra "Sede sconosciuta"', (tester) async {
      final repo = FakeNewsRepository(items: [news('n1', location: 'sede-cancellata')]);
      await pumpNews(tester, repo: repo);
      await openEdit(tester, 'n1');
      expect(tester.takeException(), isNull);
      expect(find.descendant(of: key('news-location'), matching: find.text('Sede sconosciuta')), findsOneWidget);
      await save(tester);
      expect(repo.saved.single.locationId, 'sede-cancellata', reason: 'la sede non cambia da sola');
    });

    testWidgets('scelta della sede: tutte, una sede, e le voci del menu', (tester) async {
      final repo = FakeNewsRepository(items: [news('n1', location: 'loc-1')]);
      await pumpNews(tester, repo: repo);
      await openEdit(tester, 'n1');
      expect(find.descendant(of: key('news-location'), matching: find.text('Lequile')), findsOneWidget);
      await tester.tap(key('news-location'));
      await tester.pumpAndSettle();
      expect(find.text('Tutte le sedi'), findsWidgets);
      expect(find.text('Lecce'), findsWidgets);
      expect(find.text('Sede sconosciuta'), findsNothing, reason: 'nessuna voce extra se la sede esiste');
      await tester.tap(find.text('Lecce').last);
      await tester.pumpAndSettle();
      await save(tester);
      expect(repo.saved.single.locationId, 'loc-2');

      await openEdit(tester, 'n1');
      await tester.tap(key('news-location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tutte le sedi').last);
      await tester.pumpAndSettle();
      await save(tester);
      expect(repo.saved.last.locationId, isNull);
    });
  });

  group('scritture', () {
    testWidgets('elimina: serve la conferma, Annulla non cancella; poi l\'elenco si ricarica', (tester) async {
      final repo = FakeNewsRepository(items: [news('n1', title: 'Una'), news('n2', title: 'Due')]);
      await pumpNews(tester, repo: repo);
      await tester.tap(key('delete-news-n1'));
      await tester.pumpAndSettle();
      expect(find.text('Eliminare la novità "Una"?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);
      expect(key('news-n1'), findsOneWidget);

      final loads = repo.listCalls;
      await tester.tap(key('delete-news-n1'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Elimina'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['delete:n1']);
      expect(key('news-n1'), findsNothing);
      expect(key('news-n2'), findsOneWidget);
      expect(repo.listCalls, loads + 1);
    });

    testWidgets('errori: messaggio italiano, mai testo grezzo; l\'elenco si ricarica comunque', (tester) async {
      final repo = FakeNewsRepository(items: [news('n1')])
        ..saveError = pgErr('new row violates check constraint "news_title_check"', code: '23514');
      await pumpNews(tester, repo: repo);
      final loads = repo.listCalls;
      await openNew(tester);
      await fillValid(tester);
      await save(tester);
      expect(find.text('Valore fuori dai limiti consentiti'), findsOneWidget);
      expect(find.textContaining('check constraint'), findsNothing);
      expect(repo.listCalls, loads + 1);

      repo.deleteError = StateError('nessuna riga modificata');
      await tester.tap(key('delete-news-n1'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Elimina'));
      await tester.pumpAndSettle();
      expect(find.text('Operazione non riuscita. Riprova.'), findsOneWidget);
    });

    testWidgets('doppio invio: durante il salvataggio i pulsanti sono disabilitati, una sola scrittura',
        (tester) async {
      final repo = FakeNewsRepository(items: [news('n1')])..saveGate = Completer<void>();
      await pumpNews(tester, repo: repo);
      await openNew(tester);
      await fillValid(tester);
      await tester.tap(key('save-news'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(key('news-title'), findsNothing, reason: 'finestra chiusa all\'invio');
      expect(tester.widget<FilledButton>(key('add-news')).onPressed, isNull);
      expect(tester.widget<IconButton>(key('edit-news-n1')).onPressed, isNull);
      expect(tester.widget<IconButton>(key('delete-news-n1')).onPressed, isNull);
      await tester.tap(key('add-news'), warnIfMissed: false);
      await tester.pump();
      expect(repo.saved, hasLength(1));
      repo.saveGate!.complete();
      await tester.pumpAndSettle();
      expect(repo.saved, hasLength(1));
      expect(tester.widget<FilledButton>(key('add-news')).onPressed, isNotNull);
    });

    testWidgets('doppio tap sul Salva della finestra: una sola novità', (tester) async {
      final repo = await pumpNews(tester);
      await openNew(tester);
      await fillValid(tester);
      await tester.tap(key('save-news'));
      await tester.tap(key('save-news'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(repo.saved, hasLength(1));
    });
  });

  group('describeNewsError', () {
    const generic = 'Operazione non riuscita. Riprova.';
    test('codici noti', () {
      expect(describeNewsError(pgErr('x', code: '23514')), 'Valore fuori dai limiti consentiti');
      expect(describeNewsError(pgErr('x', code: '42501')), 'Operazione non consentita');
      expect(describeNewsError(pgErr(' forbidden ')), 'Operazione non consentita');
    });
    test('altro -> generico, mai testo grezzo', () {
      for (final e in [pgErr('violates foreign key', code: '23503'), pgErr('boom'), StateError('x'), 'forbidden']) {
        expect(describeNewsError(e), generic, reason: '$e');
      }
    });
  });
}
