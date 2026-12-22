import 'package:admin/core/external_actions.dart';
import 'package:admin/news/news_push_flow.dart';
import 'package:admin/promotions/campaign_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../promotions/promotions_fakes.dart' show FakeCampaignsRepository, FakeImagePicker, tapAndSettle;
import 'news_fakes.dart';

const n1 = '66666666-6666-4666-8666-666666666666';
const bucketUrl = 'https://example.supabase.co/storage/v1/object/public/promo-images/campaigns/x.png';

Future<void> tapKey(WidgetTester tester, String k) => tapAndSettle(tester, key(k));

void main() {
  FakeImagePicker photo() =>
      FakeImagePicker(PickedImage(bytes: Uint8List.fromList([1, 2, 3]), name: 'panino.png'));

  group('foto della novità', () {
    testWidgets('scelta dalla galleria, caricata e salvata', (tester) async {
      final campaigns = FakeCampaignsRepository();
      final repo = await pumpNews(tester, campaigns: campaigns, images: photo());
      await tapKey(tester, 'add-news');
      expect(find.textContaining('Indirizzo immagine'), findsNothing);
      await fillValid(tester);
      await tapKey(tester, 'upload-image');
      expect(campaigns.uploads.single.$2, 'png');
      expect(key('image-preview'), findsOneWidget);
      await tapKey(tester, 'save-news');
      expect(repo.saved.single.imageUrl, bucketUrl);
      expect(campaigns.saved, isEmpty, reason: 'nessuna notifica se non richiesta');
      expect(campaigns.sendCalls, isEmpty);
    });

    testWidgets('galleria non disponibile: messaggio, e la novità si salva senza foto', (tester) async {
      final images = photo()..error = PlatformException(code: 'explorer_not_found');
      final repo = await pumpNews(tester, images: images);
      await tapKey(tester, 'add-news');
      await fillValid(tester);
      await tapKey(tester, 'upload-image');
      expect(find.textContaining('Impossibile aprire la galleria'), findsOneWidget);
      await tapKey(tester, 'save-news');
      expect(repo.saved.single.imageUrl, isNull);
    });

    testWidgets('novità con indirizzo esterno: resta com\'è, oppure si toglie', (tester) async {
      final repo = await pumpNews(tester,
          repo: FakeNewsRepository(items: [news(n1, image: 'https://altro.it/a.jpg')]));
      await tapKey(tester, 'edit-news-$n1');
      expect(key('image-preview'), findsOneWidget);
      await tapKey(tester, 'save-news');
      expect(repo.saved.single.imageUrl, 'https://altro.it/a.jpg');
      await tapKey(tester, 'edit-news-$n1');
      await tapKey(tester, 'remove-image');
      await tapKey(tester, 'save-news');
      expect(repo.saved.last.imageUrl, isNull);
    });
  });

  group('invio come notifica', () {
    FakeNewsRepository published({String? image}) => FakeNewsRepository(
        items: [news(n1, title: 'Nuovo panino', body: 'Da oggi in sala', image: image)]);

    testWidgets('dall\'elenco: precompilata, destinatari, conferma esplicita, poi invio', (tester) async {
      final campaigns = FakeCampaignsRepository();
      await pumpNews(tester, repo: published(image: bucketUrl), campaigns: campaigns);
      await tapKey(tester, 'notify-news-$n1');
      expect(find.text('Notifica della novità'), findsOneWidget);
      expect(find.text('Destinatari: 25 (con consenso)'), findsOneWidget);
      expect(key('campaign-segment'), findsOneWidget, reason: 'segmenti §45');
      expect(campaigns.saved, isEmpty);
      await tapKey(tester, 'save-campaign');

      final d = campaigns.saved.single;
      expect((d.kind, d.title, d.body, d.imageUrl, d.deepLink, d.scheduledAt),
          (CampaignKind.promotion, 'Nuovo panino', 'Da oggi in sala', bucketUrl, 'hamburgeria://news/$n1', null));
      expect(find.text('Destinatari: 40 clienti'), findsOneWidget);
      expect(campaigns.sendCalls, isEmpty, reason: 'nulla parte senza conferma');

      await tapKey(tester, 'confirm-send');
      expect(campaigns.sendCalls, [('c-new', false)]);
      expect(find.text('Invio avviato: 40 destinatari'), findsOneWidget);
    });

    testWidgets('limite giornaliero: stesso avviso delle promozioni', (tester) async {
      final campaigns = FakeCampaignsRepository()
        ..sendResults = [
          const LimitExceeded(Audience(recipients: 40, alreadyReceived24h: 3)),
          const SendStarted(recipients: 40, limitOverridden: true, status: CampaignStatus.sending),
        ];
      await pumpNews(tester, repo: published(), campaigns: campaigns);
      await tapKey(tester, 'notify-news-$n1');
      await tapKey(tester, 'save-campaign');
      await tapKey(tester, 'confirm-send');
      expect(find.textContaining('3 clienti hanno già ricevuto'), findsOneWidget);
      await tapKey(tester, 'limit-force');
      expect(campaigns.sendCalls, [('c-new', false), ('c-new', true)]);
    });

    testWidgets('annullare l\'editor: nessuna bozza; annullare la conferma: resta la bozza, nessun invio',
        (tester) async {
      final campaigns = FakeCampaignsRepository();
      await pumpNews(tester, repo: published(), campaigns: campaigns);
      await tapKey(tester, 'notify-news-$n1');
      await tapAndSettle(tester, find.text('Annulla'));
      expect(campaigns.saved, isEmpty);
      await tapKey(tester, 'notify-news-$n1');
      await tapKey(tester, 'save-campaign');
      await tapAndSettle(tester, find.text('Annulla'));
      expect(campaigns.sendCalls, isEmpty);
      expect(find.textContaining('tra le bozze in Promozioni'), findsOneWidget);
    });

    testWidgets('novità programmata: niente invio finché non è pubblicata', (tester) async {
      await pumpNews(tester,
          repo: FakeNewsRepository(items: [news(n1, at: fixedNow.add(const Duration(days: 1)))]));
      expect(key('notify-news-$n1'), findsNothing);
    });

    testWidgets('alla pubblicazione, con la casella spuntata: collegamento alla novità appena creata',
        (tester) async {
      final campaigns = FakeCampaignsRepository();
      final repo = await pumpNews(tester, campaigns: campaigns);
      await tapKey(tester, 'add-news');
      await fillValid(tester);
      await tapKey(tester, 'news-notify');
      await tapKey(tester, 'save-news');
      expect(repo.saved, hasLength(1));
      expect(find.text('Notifica della novità'), findsOneWidget);
      await tapKey(tester, 'save-campaign');
      expect(campaigns.saved.single.deepLink, 'hamburgeria://news/$newNewsId');
      expect(campaigns.sendCalls, isEmpty);
      await tapKey(tester, 'confirm-send');
      expect(campaigns.sendCalls, [('c-new', false)]);
    });

    testWidgets('casella spuntata e poi «Programma», o salvataggio fallito: nessuna notifica', (tester) async {
      final campaigns = FakeCampaignsRepository();
      final pickers = FakePickers(date: DateTime(2026, 12, 24), time: const TimeOfDay(hour: 18, minute: 30));
      final repo = await pumpNews(tester, campaigns: campaigns, pickers: pickers);
      await tapKey(tester, 'add-news');
      await fillValid(tester);
      await tapKey(tester, 'news-notify');
      await tapAndSettle(tester, find.text('Programma'));
      expect(key('news-notify'), findsNothing);
      await tapKey(tester, 'news-pick-date');
      await tapKey(tester, 'news-pick-time');
      await tapKey(tester, 'save-news');
      expect(repo.saved, hasLength(1));
      expect(find.text('Notifica della novità'), findsNothing);

      repo.saveError = pgErr('x', code: '23514');
      await tapKey(tester, 'add-news');
      await fillValid(tester);
      await tapKey(tester, 'news-notify');
      await tapKey(tester, 'save-news');
      expect(find.text('Notifica della novità'), findsNothing);
      expect(find.text('Valore fuori dai limiti consentiti'), findsOneWidget);
    });

    testWidgets('foto rifiutata dal server: si può continuare senza foto', (tester) async {
      final campaigns = FakeCampaignsRepository()..imageSaveError = pgErr('images_not_configured');
      await pumpNews(tester, repo: published(image: bucketUrl), campaigns: campaigns);
      await tapKey(tester, 'notify-news-$n1');
      await tapKey(tester, 'save-campaign');
      expect(find.text('Inviare la notifica senza foto?'), findsOneWidget);
      await tapAndSettle(tester, find.text('Continua senza foto'));
      expect(campaigns.saved.last.imageUrl, isNull);
      await tapKey(tester, 'confirm-send');
      expect(campaigns.sendCalls, hasLength(1));
    });

    testWidgets('errore di preparazione: messaggio italiano', (tester) async {
      final campaigns = FakeCampaignsRepository()..loadError = StateError('x');
      await pumpNews(tester, repo: published(), campaigns: campaigns);
      await tapKey(tester, 'notify-news-$n1');
      expect(find.textContaining('Impossibile preparare la notifica'), findsOneWidget);
    });
  });

  group('newsCampaignDraft', () {
    test('testi lunghi accorciati ai limiti della notifica, foto esterna esclusa', () {
      final d = newsCampaignDraft(
          news(n1, title: 'a' * 200, body: '🍔' * 5000, image: 'https://altro.it/a.jpg'));
      expect(campaignTitleError(d.title), isNull);
      expect(campaignBodyError(d.body), isNull);
      expect((d.title.length, d.title.endsWith('…'), d.body.runes.length), (80, true, 500));
      expect(d.imageUrl, isNull);
    });
    test('il limite esatto non si tocca; le emoji composte non si spezzano', () {
      expect(fitNotificationText(' ${'a' * 80} ', 80), 'a' * 80);
      expect(fitNotificationText('abc👨‍👩‍👧def', 6), 'abc…');
    });
  });
}
