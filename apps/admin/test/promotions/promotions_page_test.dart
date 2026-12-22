import 'dart:async';
import 'dart:typed_data';

import 'package:admin/core/external_actions.dart';
import 'package:admin/promotions/campaign_models.dart';
import 'package:admin/promotions/campaigns_repository.dart';
import 'package:admin/promotions/promotions_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../news/news_fakes.dart' show FakePickers;
import '../support/fakes.dart';
import 'promotions_fakes.dart';

PostgrestException pgErr(String m) => PostgrestException(message: m, code: 'P0001');

Finder inKey(String k, Finder f) => find.descendant(of: key(k), matching: f);

Future<void> openNew(WidgetTester tester) => tapAndSettle(tester, key('add-campaign'));

Future<void> fillValid(WidgetTester tester) async {
  await enterKey(tester, 'campaign-title', 'Panino del mese');
  await enterKey(tester, 'campaign-body', 'Solo questo weekend');
}

Future<void> choose(WidgetTester tester, String dropdownKey, String item) async {
  await tapAndSettle(tester, key(dropdownKey));
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

void main() {
  group('accesso: solo admin', () {
    for (final p in [staffProfile, customerProfile, riderProfile]) {
      testWidgets('profilo ${p.role.name}: "Non autorizzato", nessuna lettura', (tester) async {
        final repo = await pumpPromotions(tester, profile: p, repo: FakeCampaignsRepository(items: [campaign('c1')]));
        expect(find.text('Non autorizzato'), findsOneWidget);
        expect(key('add-campaign'), findsNothing);
        expect(repo.listCalls, 0);
      });
    }
  });

  group('elenco e storico', () {
    testWidgets('da inviare e storico; stato, tipo, conteggi, saltati e limite superato', (tester) async {
      final repo = FakeCampaignsRepository(items: [
        campaign('bozza'),
        campaign('prog', kind: CampaignKind.info, status: CampaignStatus.scheduled, scheduledAt: DateTime(2026, 12, 12, 18, 30)),
        campaign('inviata', status: CampaignStatus.sent, recipients: 120, skipped: 7, sentAt: DateTime(2026, 12, 9, 18)),
        campaign('forzata', status: CampaignStatus.sent, recipients: 50, overridden: true),
        campaign('annullata', status: CampaignStatus.cancelled),
      ]);
      await pumpPromotions(tester, repo: repo);
      expect(inKey('campaign-bozza', find.text('Bozza')), findsOneWidget);
      expect(inKey('campaign-bozza', find.text('Promozione')), findsOneWidget);
      expect(inKey('campaign-prog', find.text('Programmata')), findsOneWidget);
      expect(inKey('campaign-prog', find.text('Avviso informativo')), findsOneWidget);
      expect(inKey('campaign-prog', find.textContaining('Invio programmato: 12/12/2026 18:30')), findsOneWidget);
      expect(inKey('campaign-inviata', find.textContaining('Destinatari: 120')), findsOneWidget);
      expect(inKey('campaign-inviata', find.text('Saltati perché già raggiunti da una promozione nelle 24 ore: 7')),
          findsOneWidget);
      expect(inKey('campaign-forzata', find.text('Inviata comunque oltre il limite giornaliero')), findsOneWidget);
      expect(inKey('campaign-annullata', find.text('Annullata')), findsOneWidget);
      final history = tester.getTopLeft(find.text('Storico')).dy;
      expect(tester.getTopLeft(key('campaign-bozza')).dy, lessThan(history));
      expect(tester.getTopLeft(key('campaign-prog')).dy, lessThan(history));
      expect(tester.getTopLeft(key('campaign-inviata')).dy, greaterThan(history));
      expect(key('send-campaign-inviata'), findsNothing);
      expect(key('send-campaign-bozza'), findsOneWidget);
      expect(key('cancel-campaign-prog'), findsOneWidget);
      expect(key('edit-campaign-prog'), findsNothing);
    });

    testWidgets('invio fermo da oltre 15 minuti: avviso', (tester) async {
      final repo = FakeCampaignsRepository(items: [
        campaign('ferma', status: CampaignStatus.sending, sendStartedAt: fixedNow.subtract(const Duration(minutes: 20))),
        campaign('ok', status: CampaignStatus.sending, sendStartedAt: fixedNow.subtract(const Duration(minutes: 2))),
      ]);
      await pumpPromotions(tester, repo: repo);
      expect(inKey('campaign-ferma', find.textContaining('L\'invio sembra fermo')), findsOneWidget);
      expect(inKey('campaign-ok', find.textContaining('L\'invio sembra fermo')), findsNothing);
    });

    testWidgets('«Aggiorna» rilegge l\'elenco', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1', status: CampaignStatus.sending, sendStartedAt: fixedNow)]);
      await pumpPromotions(tester, repo: repo);
      final before = repo.listCalls;
      repo.items = [campaign('c1', status: CampaignStatus.sent, sendStartedAt: fixedNow)];
      await tapAndSettle(tester, key('campaigns-refresh'));
      expect(repo.listCalls, before + 1);
      expect(inKey('campaign-c1', find.text('Inviata')), findsOneWidget);
    });

    testWidgets('ricarico automatico ogni 20 s solo finché ci sono invii in corso o programmati', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1', status: CampaignStatus.sending, sendStartedAt: fixedNow)]);
      await pumpPromotions(tester, repo: repo);
      final before = repo.listCalls;
      await tester.pump(const Duration(seconds: 19));
      expect(repo.listCalls, before);
      repo.items = [campaign('c1', status: CampaignStatus.sent, sendStartedAt: fixedNow)];
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(repo.listCalls, before + 1);
      expect(inKey('campaign-c1', find.text('Inviata')), findsOneWidget);
      await tester.pump(const Duration(minutes: 2));
      expect(repo.listCalls, before + 1, reason: 'niente più in corso: nessun ricarico');
    });

    testWidgets('anche una programmata attiva il ricarico automatico; solo bozze no', (tester) async {
      final repo = FakeCampaignsRepository(items: [
        campaign('p', status: CampaignStatus.scheduled, scheduledAt: fixedNow.add(const Duration(hours: 1))),
      ]);
      await pumpPromotions(tester, repo: repo);
      final before = repo.listCalls;
      await tester.pump(const Duration(seconds: 20));
      expect(repo.listCalls, before + 1);
      repo.items = [campaign('b')];
      await tester.pump(const Duration(seconds: 20));
      final after = repo.listCalls;
      await tester.pump(const Duration(minutes: 2));
      expect(repo.listCalls, after);
    });

    testWidgets('sezione nascosta: nessun ricarico; tornando visibile rilegge subito', (tester) async {
      final visible = ValueNotifier(true);
      final repo = FakeCampaignsRepository(items: [campaign('c1', status: CampaignStatus.sending, sendStartedAt: fixedNow)]);
      await pumpPromotions(tester, repo: repo, visible: visible);
      visible.value = false;
      await tester.pump();
      final before = repo.listCalls;
      await tester.pump(const Duration(minutes: 5));
      expect(repo.listCalls, before);
      visible.value = true;
      await tester.pumpAndSettle();
      expect(repo.listCalls, before + 1);
    });

    testWidgets('dati non aggiornati (lettura fallita): nessun falso «sembra fermo»', (tester) async {
      var now = fixedNow;
      final repo = FakeCampaignsRepository(items: [
        campaign('c1', status: CampaignStatus.sending, sendStartedAt: fixedNow.subtract(const Duration(minutes: 5))),
      ]);
      await pumpPromotions(tester, repo: repo, clock: () => now);
      repo.loadError = StateError('rete');
      now = fixedNow.add(const Duration(minutes: 20));
      await tester.pump(const Duration(seconds: 20));
      tester.element(find.byType(PromotionsView)).markNeedsBuild();
      await tester.pump();
      expect(find.textContaining('L\'invio sembra fermo'), findsNothing,
          reason: 'all\'ultima lettura l\'invio era partito da 5 minuti');
      expect(find.textContaining('Impossibile aggiornare'), findsNothing, reason: 'il ricarico automatico fallisce in silenzio');
      repo.loadError = null;
      await tester.pump(const Duration(seconds: 20));
      await tester.pump();
      expect(find.textContaining('L\'invio sembra fermo'), findsOneWidget, reason: 'letto ora: in invio da 25 minuti');
    });

    testWidgets('errore di caricamento con Riprova', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1')])..loadError = StateError('x');
      await pumpPromotions(tester, repo: repo);
      expect(find.text('Impossibile caricare le promozioni'), findsOneWidget);
      repo.loadError = null;
      await tapAndSettle(tester, find.text('Riprova'));
      expect(key('campaign-c1'), findsOneWidget);
    });
  });

  group('composizione', () {
    testWidgets('bozza minima: promozione, tutti, nessun collegamento, invio subito', (tester) async {
      final repo = await pumpPromotions(tester);
      await openNew(tester);
      expect(enabled(tester, 'save-campaign'), isFalse);
      await fillValid(tester);
      await tapAndSettle(tester, key('save-campaign'));
      final d = repo.saved.single;
      expect((d.id, d.kind, d.title, d.body, d.imageUrl, d.deepLink, d.scheduledAt),
          (null, CampaignKind.promotion, 'Panino del mese', 'Solo questo weekend', null, null, null));
      expect(d.segment.toJson(), {'type': 'all'});
      expect(find.textContaining('Bozza salvata: premi «Invia notifica»'), findsOneWidget);
    });

    testWidgets('limiti: titolo 80, testo 500', (tester) async {
      await pumpPromotions(tester);
      await openNew(tester);
      await enterKey(tester, 'campaign-title', 'a' * 80);
      await enterKey(tester, 'campaign-body', 'b' * 500);
      expect(enabled(tester, 'save-campaign'), isTrue);
      // Oltre il limite il campo non accetta altri caratteri (contatore visibile).
      await enterKey(tester, 'campaign-title', 'a' * 81);
      expect(tester.widget<TextField>(key('campaign-title')).controller!.text, 'a' * 80);
      await enterKey(tester, 'campaign-body', 'b' * 501);
      expect(tester.widget<TextField>(key('campaign-body')).controller!.text, 'b' * 500);
      expect(find.text('80/80'), findsOneWidget);
      await enterKey(tester, 'campaign-title', '   ');
      expect(enabled(tester, 'save-campaign'), isFalse);
    });

    testWidgets('avviso informativo: avvertenza visibile solo per quel tipo', (tester) async {
      final repo = await pumpPromotions(tester);
      await openNew(tester);
      expect(key('info-warning'), findsNothing);
      await tapAndSettle(tester, find.text('Avviso informativo'));
      expect(key('info-warning'), findsOneWidget);
      expect(inKey('info-warning', find.textContaining('solo per comunicazioni di servizio')), findsOneWidget);
      await fillValid(tester);
      await tapAndSettle(tester, key('save-campaign'));
      expect(repo.saved.single.kind, CampaignKind.info);
    });

    testWidgets('destinatari: chi ha dato il consenso, clienti di una sede', (tester) async {
      final repo = await pumpPromotions(tester);
      await openNew(tester);
      await fillValid(tester);
      await choose(tester, 'campaign-segment', 'Chi ha dato il consenso');
      await choose(tester, 'campaign-location', 'Lecce');
      await tapAndSettle(tester, key('save-campaign'));
      expect(repo.saved.single.segment.toJson(), {'type': 'consented', 'location_id': lecceId});
    });

    group('segmenti predefiniti e conteggio dei destinatari', () {
      testWidgets('ogni scelta rilegge il conteggio; la promozione dice «con consenso»', (tester) async {
        final repo = FakeCampaignsRepository()
          ..audienceFor = (k, s) => Audience(recipients: s.preset == null ? 25 : 3, alreadyReceived24h: 0);
        await pumpPromotions(tester, repo: repo);
        await openNew(tester);
        expect(find.text('Destinatari: 25 (con consenso)'), findsOneWidget);
        await choose(tester, 'campaign-segment', 'A rischio / dormienti');
        expect(find.text('Destinatari: 3 (con consenso)'), findsOneWidget);
        await choose(tester, 'campaign-location', 'Lecce');
        await tapAndSettle(tester, find.text('Avviso informativo'));
        expect(find.text('Destinatari: 3 (anche senza consenso alle promozioni)'), findsOneWidget);
        final preset = {'type': 'preset', 'key': 'dormienti'};
        expect([for (final (k, s) in repo.audienceCalls) [k, s]], [
          [CampaignKind.promotion, {'type': 'all'}],
          [CampaignKind.promotion, preset],
          [CampaignKind.promotion, {...preset, 'location_id': lecceId}],
          [CampaignKind.info, {...preset, 'location_id': lecceId}],
        ]);
        await fillValid(tester);
        await tapAndSettle(tester, key('save-campaign'));
        expect(repo.saved.single.segment.toJson(), {...preset, 'location_id': lecceId});
      });

      testWidgets('avviso al segmento «consenso»: resta «con consenso»', (tester) async {
        await pumpPromotions(tester);
        await openNew(tester);
        await tapAndSettle(tester, find.text('Avviso informativo'));
        await choose(tester, 'campaign-segment', 'Chi ha dato il consenso');
        expect(find.text('Destinatari: 25 (con consenso)'), findsOneWidget);
      });

      testWidgets('«Mai ordinato»: la sede si toglie', (tester) async {
        final repo = await pumpPromotions(tester);
        await openNew(tester);
        await fillValid(tester);
        await choose(tester, 'campaign-location', 'Lecce');
        await choose(tester, 'campaign-segment', 'Mai ordinato');
        expect(key('campaign-location'), findsNothing);
        await tapAndSettle(tester, key('save-campaign'));
        expect(repo.saved.single.segment.toJson(), {'type': 'preset', 'key': 'mai_ordinato'});
      });

      testWidgets('una bozza salvata si riapre sul suo segmento', (tester) async {
        final repo = FakeCampaignsRepository(items: [
          campaign('c1', segment: const CampaignSegment(type: SegmentType.preset, preset: SegmentPreset.persi)),
        ]);
        await pumpPromotions(tester, repo: repo);
        expect(find.text('Pubblico: Persi'), findsOneWidget);
        await tapAndSettle(tester, key('edit-campaign-c1'));
        expect(inKey('campaign-segment', find.text('Persi')), findsOneWidget);
        expect(repo.audienceCalls.single.$2, {'type': 'preset', 'key': 'persi'});
      });

      testWidgets('conteggio non riuscito: avviso, ma la bozza si salva', (tester) async {
        final repo = FakeCampaignsRepository()..audienceError = pgErr('segreto');
        await pumpPromotions(tester, repo: repo);
        await openNew(tester);
        expect(find.textContaining('conteggio non disponibile'), findsOneWidget);
        expect(find.textContaining('segreto'), findsNothing);
        await fillValid(tester);
        await tapAndSettle(tester, key('save-campaign'));
        expect(repo.saved, hasLength(1));
      });

      testWidgets('un conteggio vecchio in ritardo non copre quello nuovo', (tester) async {
        final slow = Completer<void>();
        final repo = FakeCampaignsRepository()
          ..audienceGates = [slow]
          ..audienceFor = (k, s) => Audience(recipients: s.preset == null ? 25 : 3, alreadyReceived24h: 0);
        await pumpPromotions(tester, repo: repo);
        await openNew(tester);
        expect(find.text('Destinatari: conteggio in corso…'), findsOneWidget);
        await choose(tester, 'campaign-segment', 'Persi');
        slow.complete();
        await tester.pumpAndSettle();
        expect(find.text('Destinatari: 3 (con consenso)'), findsOneWidget);
      });
    });

    group('collegamento diretto da elenco chiuso', () {
      for (final c in [
        (kind: 'Menu', item: null, uri: 'hamburgeria://menu'),
        (kind: 'Menu', item: 'Lequile', uri: 'hamburgeria://menu?location=$lequileId'),
        (kind: 'Una novità', item: 'Aperti a Natale', uri: 'hamburgeria://news/$newsId'),
        (kind: 'Un prodotto', item: 'Bacon Burger', uri: 'hamburgeria://product/$productId'),
      ]) {
        testWidgets('${c.kind} ${c.item ?? ''} -> ${c.uri}', (tester) async {
          final repo = await pumpPromotions(tester);
          await openNew(tester);
          await fillValid(tester);
          await choose(tester, 'link-kind', c.kind);
          if (c.kind == 'Un prodotto') {
            await tester.enterText(key('link-target'), 'bacon');
            await tester.pumpAndSettle();
            await tester.tap(find.text('Bacon Burger — Burger (Lequile)').last);
            await tester.pumpAndSettle();
          } else if (c.item != null) {
            await choose(tester, 'link-target', c.item!);
          }
          await tapAndSettle(tester, key('save-campaign'));
          expect(repo.saved.single.deepLink, c.uri);
        });
      }

      testWidgets('una promozione esistente; elemento non scelto -> non si salva', (tester) async {
        final repo = await pumpPromotions(tester,
            repo: FakeCampaignsRepository(items: [
              campaign('55555555-5555-4555-8555-555555555555', title: 'Promo Natale', status: CampaignStatus.sent),
              campaign('i1', title: 'Chiusura', kind: CampaignKind.info, status: CampaignStatus.sent),
            ]));
        await openNew(tester);
        await fillValid(tester);
        await choose(tester, 'link-kind', 'Una promozione');
        expect(enabled(tester, 'save-campaign'), isFalse);
        await tapAndSettle(tester, key('link-target'));
        expect(find.text('Chiusura'), findsOneWidget, reason: 'solo la carta dell\'elenco: gli avvisi non sono collegabili');
        expect(find.text('Promo Natale'), findsNWidgets(2), reason: 'carta + voce del menu');
        await tester.tap(find.text('Promo Natale').last);
        await tester.pumpAndSettle();
        await tapAndSettle(tester, key('save-campaign'));
        expect(repo.saved.single.deepLink, 'hamburgeria://promo/55555555-5555-4555-8555-555555555555');
      });
    });

    group('prodotto collegato: ricerca, etichette, avvisi', () {
      const bigEgg = 'aaaaaaaa-4444-4444-8444-444444444441';
      const acqua = 'aaaaaaaa-4444-4444-8444-444444444442';

      FakeCampaignsRepository withProducts({List<Campaign> items = const []}) => FakeCampaignsRepository(items: items)
        ..targets = LinkTargets(locations: [lequile, lecceSoloMenu], products: [
          ProductOption(id: bigEgg, name: 'Big Egg', category: 'Special', locations: [lecceSoloMenu]),
          ProductOption(id: acqua, name: 'Acqua', category: 'Bevande', locations: [lecceSoloMenu, lequile]),
          ProductOption(id: productId, name: 'Bacon Burger', category: 'Burger', locations: [lequile]),
        ]);

      Future<void> pickProduct(WidgetTester tester, String query, String label) async {
        await choose(tester, 'link-kind', 'Un prodotto');
        await tester.enterText(key('link-target'), query);
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      testWidgets('la ricerca filtra per nome, categoria o sede; senza risultati nessuna voce', (tester) async {
        await pumpPromotions(tester, repo: withProducts());
        await openNew(tester);
        await choose(tester, 'link-kind', 'Un prodotto');
        await tester.enterText(key('link-target'), 'lequile');
        await tester.pumpAndSettle();
        expect(find.text('Acqua — Bevande (Lecce, Lequile)'), findsOneWidget);
        expect(find.text('Bacon Burger — Burger (Lequile)'), findsOneWidget);
        expect(find.text('Big Egg — Special (Lecce)'), findsNothing);
        await tester.enterText(key('link-target'), 'egg spec');
        await tester.pumpAndSettle();
        expect(find.text('Big Egg — Special (Lecce)'), findsOneWidget);
        expect(find.text('Acqua — Bevande (Lecce, Lequile)'), findsNothing);
        await tester.enterText(key('link-target'), 'zzz');
        await tester.pumpAndSettle();
        expect(find.textContaining('—'), findsNothing);
      });

      testWidgets('prodotto di una sede senza ordini: avviso; con una sede che ordina: nessun avviso', (tester) async {
        final repo = withProducts();
        await pumpPromotions(tester, repo: repo);
        await openNew(tester);
        await fillValid(tester);
        await pickProduct(tester, 'egg', 'Big Egg — Special (Lecce)');
        expect(find.text('A Lecce non si può ordinare dall\'app: il cliente vedrà solo la scheda.'), findsOneWidget);
        expect(enabled(tester, 'save-campaign'), isTrue, reason: 'è un avviso, non un blocco');
        await tester.enterText(key('link-target'), 'acqua');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Acqua — Bevande (Lecce, Lequile)').last);
        await tester.pumpAndSettle();
        expect(key('product-warning'), findsNothing);
        await tapAndSettle(tester, key('save-campaign'));
        expect(repo.saved.single.deepLink, 'hamburgeria://product/$acqua');
      });

      testWidgets('modificare il testo dopo la scelta annulla la scelta: non si salva', (tester) async {
        await pumpPromotions(tester, repo: withProducts());
        await openNew(tester);
        await fillValid(tester);
        await pickProduct(tester, 'bacon', 'Bacon Burger — Burger (Lequile)');
        expect(enabled(tester, 'save-campaign'), isTrue);
        await tester.enterText(key('link-target'), 'Bacon');
        await tester.pumpAndSettle();
        expect(enabled(tester, 'save-campaign'), isFalse);
      });

      testWidgets('modifica di una bozza: il prodotto è già scelto con la sua etichetta', (tester) async {
        final repo = withProducts(items: [campaign('c1', deepLink: 'hamburgeria://product/$bigEgg')]);
        await pumpPromotions(tester, repo: repo);
        await tapAndSettle(tester, key('edit-campaign-c1'));
        expect(find.widgetWithText(TextField, 'Big Egg — Special (Lecce)'), findsOneWidget);
        expect(key('product-warning'), findsOneWidget);
        expect(enabled(tester, 'save-campaign'), isTrue);
      });

      testWidgets('riga della promozione: «Apre: Big Egg»; prodotto sconosciuto: «Apre: Un prodotto»', (tester) async {
        await pumpPromotions(
            tester,
            repo: withProducts(items: [
              campaign('c1', deepLink: 'hamburgeria://product/$bigEgg'),
              campaign('c2', deepLink: 'hamburgeria://product/00000000-0000-4000-8000-000000000000'),
            ]));
        expect(inKey('campaign-c1', find.text('Apre: Big Egg')), findsOneWidget);
        expect(inKey('campaign-c2', find.text('Apre: Un prodotto')), findsOneWidget);
      });
    });

    testWidgets('programmata: data e ora future; nel passato non si salva', (tester) async {
      final pickers = FakePickers(date: DateTime(2026, 12, 12), time: const TimeOfDay(hour: 18, minute: 30));
      final repo = await pumpPromotions(tester, pickers: pickers);
      await openNew(tester);
      await fillValid(tester);
      await tapAndSettle(tester, key('send-schedule'));
      await tapAndSettle(tester, key('pick-date'));
      await tapAndSettle(tester, key('pick-time'));
      expect(find.textContaining('12/12/2026 18:30'), findsWidgets);
      await tapAndSettle(tester, key('save-campaign'));
      expect(repo.saved.single.scheduledAt, DateTime(2026, 12, 12, 18, 30));

      await openNew(tester);
      await fillValid(tester);
      pickers
        ..date = DateTime(2026, 12, 10)
        ..time = const TimeOfDay(hour: 11, minute: 0);
      await tapAndSettle(tester, key('send-schedule'));
      await tapAndSettle(tester, key('pick-date'));
      await tapAndSettle(tester, key('pick-time'));
      expect(find.text('L\'orario deve essere futuro'), findsOneWidget);
      expect(enabled(tester, 'save-campaign'), isFalse);
    });

    testWidgets('modifica di una bozza: valori precaricati, salvataggio con id', (tester) async {
      final repo = await pumpPromotions(tester,
          repo: FakeCampaignsRepository(items: [
            campaign('c1',
                kind: CampaignKind.info,
                title: 'Chiusi lunedì',
                deepLink: 'hamburgeria://news/$newsId',
                segment: const CampaignSegment(type: SegmentType.consented, locationId: lequileId)),
          ]));
      await tapAndSettle(tester, key('edit-campaign-c1'));
      expect(find.widgetWithText(TextField, 'Chiusi lunedì'), findsOneWidget);
      expect(key('info-warning'), findsOneWidget);
      await enterKey(tester, 'campaign-title', 'Chiusi martedì');
      await tapAndSettle(tester, key('save-campaign'));
      final d = repo.saved.single;
      expect((d.id, d.title, d.kind, d.deepLink), ('c1', 'Chiusi martedì', CampaignKind.info, 'hamburgeria://news/$newsId'));
      expect(d.segment.toJson(), {'type': 'consented', 'location_id': lequileId});
    });

    testWidgets('errore di salvataggio: messaggio italiano', (tester) async {
      final repo = FakeCampaignsRepository()..saveError = pgErr('invalid_deep_link');
      await pumpPromotions(tester, repo: repo);
      await openNew(tester);
      await fillValid(tester);
      await tapAndSettle(tester, key('save-campaign'));
      expect(find.text('Collegamento non valido: sceglilo di nuovo'), findsOneWidget);
    });
  });

  group('immagine', () {
    testWidgets('caricata nel bucket: anteprima e URL nella bozza; rimovibile', (tester) async {
      final images = FakeImagePicker(PickedImage(bytes: Uint8List.fromList([1, 2, 3]), name: 'Foto.PNG'));
      final repo = await pumpPromotions(tester, images: images);
      await openNew(tester);
      await fillValid(tester);
      await tapAndSettle(tester, key('upload-image'));
      expect(repo.uploads.single.$2, 'png');
      expect(repo.uploads.single.$1, [1, 2, 3]);
      expect(key('image-preview'), findsOneWidget);
      await tapAndSettle(tester, key('save-campaign'));
      expect(repo.saved.single.imageUrl,
          'https://example.supabase.co/storage/v1/object/public/promo-images/campaigns/x.png');

      await openNew(tester);
      await fillValid(tester);
      await tapAndSettle(tester, key('upload-image'));
      await tapAndSettle(tester, key('remove-image'));
      expect(key('image-preview'), findsNothing);
      await tapAndSettle(tester, key('save-campaign'));
      expect(repo.saved.last.imageUrl, isNull);
    });

    testWidgets('formato o dimensione non ammessi: messaggio, nessun caricamento', (tester) async {
      final images = FakeImagePicker(PickedImage(bytes: Uint8List(10), name: 'a.gif'));
      final repo = await pumpPromotions(tester, images: images);
      await openNew(tester);
      await tapAndSettle(tester, key('upload-image'));
      expect(find.text('Formato non ammesso: usa JPG, PNG o WEBP'), findsOneWidget);
      images.result = PickedImage(bytes: Uint8List(maxImageBytes + 1), name: 'a.jpg');
      await tester.tap(key('upload-image'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2))); // isolate reale
      await tester.pumpAndSettle();
      expect(find.textContaining('Non riesco a leggere la foto'), findsOneWidget);
      expect(repo.uploads, isEmpty);
    });

    testWidgets('dimensione nota dal selettore: un file troppo grande non viene letto in memoria', (tester) async {
      var reads = 0;
      final images = FakeImagePicker(PickedImage.lazy(
        name: 'enorme.jpg',
        length: 300 * 1024 * 1024,
        read: () async {
          reads++;
          return Uint8List(1);
        },
      ));
      final repo = await pumpPromotions(tester, images: images);
      await openNew(tester);
      await tapAndSettle(tester, key('upload-image'));
      expect(find.text('Foto troppo grande per essere elaborata (massimo 40 MB)'), findsOneWidget);
      expect(reads, 0);
      expect(repo.uploads, isEmpty);
      // formato non ammesso: nemmeno letto
      images.result = PickedImage.lazy(name: 'a.gif', length: 10, read: () async {
        reads++;
        return Uint8List(10);
      });
      await tapAndSettle(tester, key('upload-image'));
      expect(reads, 0);
    });

    testWidgets('dimensione non nota: si legge e si controlla la lunghezza letta', (tester) async {
      final images = FakeImagePicker(
          PickedImage.lazy(name: 'a.jpg', length: null, read: () async => Uint8List(maxImageBytes + 1)));
      final repo = await pumpPromotions(tester, images: images);
      await openNew(tester);
      await tester.tap(key('upload-image'));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2))); // isolate reale
      await tester.pumpAndSettle();
      expect(find.textContaining('Non riesco a leggere la foto'), findsOneWidget);
      expect(repo.uploads, isEmpty);
    });

    testWidgets('caricamento fallito: messaggio; salvataggio bloccato durante il caricamento', (tester) async {
      final images = FakeImagePicker(PickedImage(bytes: Uint8List(3), name: 'a.jpg'));
      final repo = FakeCampaignsRepository()..uploadGate = Completer();
      await pumpPromotions(tester, repo: repo, images: images);
      await openNew(tester);
      await fillValid(tester);
      await tester.tap(key('upload-image'));
      await tester.pump();
      expect(enabled(tester, 'save-campaign'), isFalse);
      repo.uploadError = Exception('rete');
      repo.uploadGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Operazione non riuscita. Riprova.'), findsOneWidget);
      expect(key('image-preview'), findsNothing);
      expect(enabled(tester, 'save-campaign'), isTrue);
    });
  });

  group('invio e limite morbido', () {
    testWidgets('anteprima con il conteggio, conferma, invio senza force', (tester) async {
      final repo = await pumpPromotions(tester, repo: FakeCampaignsRepository(items: [campaign('c1')]));
      await tapAndSettle(tester, key('send-campaign-c1'));
      expect(repo.calls, ['preview:c1']);
      expect(find.text('Destinatari: 40 clienti'), findsOneWidget);
      expect(repo.sendCalls, isEmpty, reason: 'nulla parte prima della conferma');
      await tapAndSettle(tester, key('confirm-send'));
      expect(repo.sendCalls, [('c1', false)]);
      expect(find.text('Invio avviato: 40 destinatari'), findsOneWidget);
    });

    testWidgets('anteprima: già raggiunti nelle 24 ore indicati prima di inviare', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1')])
        ..previewResult = const Audience(recipients: 40, alreadyReceived24h: 3);
      await pumpPromotions(tester, repo: repo);
      await tapAndSettle(tester, key('send-campaign-c1'));
      expect(find.text('Di questi, 3 hanno già ricevuto una promozione nelle ultime 24 ore.'), findsOneWidget);
    });

    testWidgets('limite superato: "N clienti…" con Annulla / Invia comunque -> seconda chiamata con force', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1')])
        ..sendResults = [
          const LimitExceeded(Audience(recipients: 40, alreadyReceived24h: 3)),
          const SendStarted(recipients: 40, limitOverridden: true, status: CampaignStatus.sending),
        ];
      await pumpPromotions(tester, repo: repo);
      await tapAndSettle(tester, key('send-campaign-c1'));
      await tapAndSettle(tester, key('confirm-send'));
      expect(find.text('3 clienti hanno già ricevuto una promozione nelle ultime 24 ore'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Annulla'), findsOneWidget);
      expect(find.text('Invia comunque'), findsOneWidget);
      expect(repo.sendCalls, [('c1', false)]);
      await tapAndSettle(tester, key('limit-force'));
      expect(repo.sendCalls, [('c1', false), ('c1', true)]);
      expect(find.text('Invio avviato: 40 destinatari'), findsOneWidget);
    });

    testWidgets('limite superato e Annulla: nessuna seconda chiamata', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1')])
        ..sendResults = [const LimitExceeded(Audience(recipients: 40, alreadyReceived24h: 1))];
      await pumpPromotions(tester, repo: repo);
      await tapAndSettle(tester, key('send-campaign-c1'));
      await tapAndSettle(tester, key('confirm-send'));
      expect(find.text('1 cliente ha già ricevuto una promozione nelle ultime 24 ore'), findsOneWidget);
      await tapAndSettle(tester, key('limit-cancel'));
      expect(repo.sendCalls, [('c1', false)]);
      expect(find.text('Invio annullato: la promozione resta in bozza'), findsOneWidget);
    });

    testWidgets('limite senza conteggi leggibili: testo generico', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1')])..sendResults = [const LimitExceeded(null)];
      await pumpPromotions(tester, repo: repo);
      await tapAndSettle(tester, key('send-campaign-c1'));
      await tapAndSettle(tester, key('confirm-send'));
      expect(find.text('Alcuni clienti hanno già ricevuto una promozione nelle ultime 24 ore'), findsOneWidget);
    });

    testWidgets('annullare la conferma: nessun invio', (tester) async {
      final repo = await pumpPromotions(tester, repo: FakeCampaignsRepository(items: [campaign('c1')]));
      await tapAndSettle(tester, key('send-campaign-c1'));
      await tapAndSettle(tester, find.text('Annulla'));
      expect(repo.sendCalls, isEmpty);
    });

    group('programmata', () {
      final at = DateTime(2026, 12, 12, 18, 30);
      for (final include in [false, true]) {
        testWidgets('conferma con "includi i già raggiunti" = $include -> force $include', (tester) async {
          final repo = FakeCampaignsRepository(items: [campaign('c1', scheduledAt: at)])
            ..sendResults = [SendScheduled(at.toUtc())];
          await pumpPromotions(tester, repo: repo);
          await tapAndSettle(tester, key('send-campaign-c1'));
          expect(find.textContaining('Verrà inviata il 12/12/2026 alle 18:30'), findsOneWidget);
          expect(find.textContaining('verranno saltati'), findsOneWidget);
          if (include) await tapAndSettle(tester, key('force-scheduled'));
          await tapAndSettle(tester, key('confirm-send'));
          expect(repo.sendCalls, [('c1', include)]);
          expect(find.text('Invio programmato per il 12/12/2026 alle 18:30'), findsOneWidget);
        });
      }

      testWidgets('avviso informativo programmato: nessuna scelta sul limite', (tester) async {
        final repo = FakeCampaignsRepository(
            items: [campaign('c1', kind: CampaignKind.info, scheduledAt: DateTime(2026, 12, 12, 18, 30))]);
        await pumpPromotions(tester, repo: repo);
        await tapAndSettle(tester, key('send-campaign-c1'));
        expect(key('force-scheduled'), findsNothing);
      });

      testWidgets('orario passato secondo il tablet: la scelta resta (decide il server, non l\'orologio del tablet)',
          (tester) async {
        final repo = FakeCampaignsRepository(items: [campaign('c1', scheduledAt: DateTime(2026, 12, 10, 11))]);
        await pumpPromotions(tester, repo: repo);
        await tapAndSettle(tester, key('send-campaign-c1'));
        expect(find.textContaining('risulta già passato'), findsOneWidget);
        expect(key('force-scheduled'), findsOneWidget);
        await tapAndSettle(tester, key('force-scheduled'));
        await tapAndSettle(tester, key('confirm-send'));
        expect(repo.sendCalls, [('c1', true)]);
        expect(find.text('Invio avviato: 40 destinatari'), findsOneWidget, reason: 'il server ha deciso: invio immediato');
      });

      testWidgets('orologio del tablet avanti: senza spunta resta il limite morbido del server', (tester) async {
        final repo = FakeCampaignsRepository(items: [campaign('c1', scheduledAt: DateTime(2026, 12, 10, 11))])
          ..sendResults = [SendScheduled(DateTime.utc(2026, 12, 10, 10))];
        await pumpPromotions(tester, repo: repo);
        await tapAndSettle(tester, key('send-campaign-c1'));
        await tapAndSettle(tester, key('confirm-send'));
        expect(repo.sendCalls, [('c1', false)]);
        expect(find.textContaining('Invio programmato per il'), findsOneWidget);
      });
    });

    testWidgets('doppio tocco su «Invia» e sulla conferma: una sola anteprima e un solo invio', (tester) async {
      final repo = await pumpPromotions(tester, repo: FakeCampaignsRepository(items: [campaign('c1')]));
      await tester.tap(key('send-campaign-c1'));
      await tester.tap(key('send-campaign-c1'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(repo.calls, ['preview:c1']);
      await tester.tap(key('confirm-send'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(key('confirm-send'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(repo.sendCalls, [('c1', false)]);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('errori di anteprima e invio: messaggi italiani; elenco ricaricato', (tester) async {
      final repo = FakeCampaignsRepository(items: [campaign('c1')])..previewError = pgErr('forbidden');
      await pumpPromotions(tester, repo: repo);
      await tapAndSettle(tester, key('send-campaign-c1'));
      expect(find.text('Operazione non consentita'), findsOneWidget);
      repo
        ..previewError = null
        ..sendError = pgErr('invalid_status');
      final before = repo.listCalls;
      await tapAndSettle(tester, key('send-campaign-c1'));
      await tapAndSettle(tester, key('confirm-send'));
      expect(find.text('La promozione è già stata inviata o annullata: aggiorna l\'elenco'), findsOneWidget);
      expect(repo.listCalls, greaterThan(before));
    });
  });

  group('altre azioni', () {
    testWidgets('annulla un invio programmato (con conferma)', (tester) async {
      final repo = await pumpPromotions(tester,
          repo: FakeCampaignsRepository(
              items: [campaign('c1', status: CampaignStatus.scheduled, scheduledAt: DateTime(2026, 12, 12))]));
      await tapAndSettle(tester, key('cancel-campaign-c1'));
      await tapAndSettle(tester, find.text('Annulla invio').last);
      expect(repo.calls, ['cancel:c1']);
    });

    testWidgets('elimina una bozza (con conferma)', (tester) async {
      final repo = await pumpPromotions(tester, repo: FakeCampaignsRepository(items: [campaign('c1')]));
      await tapAndSettle(tester, key('delete-campaign-c1'));
      await tapAndSettle(tester, find.text('Elimina').last);
      expect(repo.calls, ['delete:c1']);
      expect(key('campaign-c1'), findsNothing);
    });
  });
}
