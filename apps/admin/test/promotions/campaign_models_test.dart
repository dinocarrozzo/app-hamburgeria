import 'package:admin/promotions/campaign_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, StorageException;

const id = '0a1b2c3d-0000-4000-8000-00000000abcd';

void main() {
  group('Campaign.fromJson', () {
    test('campi, stato, contatori, segmento', () {
      final c = Campaign.fromJson({
        'id': 'c1', 'kind': 'promotion', 'title': 'T', 'body': 'B', 'image_url': null,
        'deep_link': 'hamburgeria://menu', 'segment': {'type': 'consented', 'location_id': id},
        'scheduled_at': '2026-12-12T18:00:00+00:00', 'status': 'sent', 'created_at': '2026-12-10T10:00:00Z',
        'send_started_at': null, 'sent_at': '2026-12-12T18:01:00Z', 'recipients_count': 120,
        'skipped_recent': 7, 'limit_overridden': true,
      });
      expect((c.kind, c.status, c.recipientsCount, c.skippedRecent, c.limitOverridden),
          (CampaignKind.promotion, CampaignStatus.sent, 120, 7, true));
      expect((c.segment.type, c.segment.locationId), (SegmentType.consented, id));
      expect(c.scheduledAt, DateTime.utc(2026, 12, 12, 18));
      expect(c.status.isHistory, isTrue);
    });

    test('segmento sconosciuto: leggibile e conservato così com\'è', () {
      final s = CampaignSegment.fromJson({'type': 'vip', 'min_orders': 3});
      expect(s.label, 'Segmento personalizzato');
      expect(s.toJson(), {'type': 'vip', 'min_orders': 3});
    });

    test('segmento predefinito: andata e ritorno, con e senza sede', () {
      for (final json in [
        {'type': 'preset', 'key': 'dormienti'},
        {'type': 'preset', 'key': 'solo_ritiro', 'location_id': id},
      ]) {
        expect(CampaignSegment.fromJson(json).toJson(), json);
      }
      expect(CampaignSegment.fromJson({'type': 'preset', 'key': 'dormienti'}).label, 'A rischio / dormienti');
    });

    test('segmento predefinito con chiave sconosciuta: conservato, non modificabile', () {
      final s = CampaignSegment.fromJson({'type': 'preset', 'key': 'futuro'});
      expect((s.type, s.label), (null, 'Segmento personalizzato'));
      expect(s.toJson(), {'type': 'preset', 'key': 'futuro'});
    });
  });

  group('CampaignDraft.toRow', () {
    test('solo colonne di composizione, testi ripuliti, orario UTC, segmento con sede', () {
      final row = CampaignDraft(
        kind: CampaignKind.info,
        title: '  Chiusi lunedì ',
        body: ' Per ferie ',
        deepLink: 'hamburgeria://menu',
        segment: const CampaignSegment(type: SegmentType.all, locationId: id),
        scheduledAt: DateTime.parse('2026-12-24T20:30:00+01:00'),
      ).toRow();
      expect(row, {
        'kind': 'info',
        'title': 'Chiusi lunedì',
        'body': 'Per ferie',
        'image_url': null,
        'deep_link': 'hamburgeria://menu',
        'segment': {'type': 'all', 'location_id': id},
        'scheduled_at': '2026-12-24T19:30:00.000Z',
      });
      expect(row.keys, isNot(contains('status')));
    });

    test('invio subito: scheduled_at null; segmento senza sede', () {
      final row = const CampaignDraft(kind: CampaignKind.promotion, title: 't', body: 'b').toRow();
      expect(row['scheduled_at'], isNull);
      expect(row['segment'], {'type': 'all'});
    });
  });

  group('validazioni', () {
    test('titolo 1..80, testo 1..500 (caratteri, non byte)', () {
      expect(campaignTitleError('a' * 80), isNull);
      expect(campaignTitleError('è' * 80), isNull);
      expect(campaignTitleError('a' * 81), 'Massimo 80 caratteri');
      expect(campaignTitleError('   '), 'Obbligatorio');
      expect(campaignBodyError('b' * 500), isNull);
      expect(campaignBodyError('b' * 501), 'Massimo 500 caratteri');
      expect(campaignBodyError(''), 'Obbligatorio');
    });

    test('immagine: jpg/png/webp fino a 2 MB', () {
      expect(promoImageError('Foto.JPG', 1000), isNull);
      expect(promoImageError('a.webp', maxImageBytes), isNull);
      expect(promoImageError('a.png', maxImageBytes + 1), isNull); // si rimpicciolisce (§48)
      expect(promoImageError('a.png', maxPickedImageBytes + 1), pickedImageTooBigError);
      expect(promoImageError('a.gif', 10), 'Formato non ammesso: usa JPG, PNG o WEBP');
      expect(promoImageError('senza-estensione', 10), 'Formato non ammesso: usa JPG, PNG o WEBP');
      expect(promoImageError('a.png', 0), 'Immagine vuota');
      expect(imageExtension('x.JPEG'), 'jpeg');
    });
  });

  group('DeepLinkTarget', () {
    test('elenco chiuso, UUID in minuscolo', () {
      expect(const DeepLinkTarget(DeepLinkKind.none).toUri(), isNull);
      expect(const DeepLinkTarget(DeepLinkKind.menu).toUri(), 'hamburgeria://menu');
      expect(const DeepLinkTarget(DeepLinkKind.menu, id).toUri(), 'hamburgeria://menu?location=$id');
      expect(DeepLinkTarget(DeepLinkKind.news, id.toUpperCase()).toUri(), 'hamburgeria://news/$id');
      expect(const DeepLinkTarget(DeepLinkKind.product, id).toUri(), 'hamburgeria://product/$id');
      expect(const DeepLinkTarget(DeepLinkKind.promo, id).toUri(), 'hamburgeria://promo/$id');
      expect(const DeepLinkTarget(DeepLinkKind.news).toUri(), isNull);
      expect(const DeepLinkTarget(DeepLinkKind.news).isComplete, isFalse);
      expect(const DeepLinkTarget(DeepLinkKind.menu).isComplete, isTrue);
    });

    test('parse: ritorno dall\'URI salvato; altro -> nessuno', () {
      for (final t in [
        const DeepLinkTarget(DeepLinkKind.menu),
        const DeepLinkTarget(DeepLinkKind.menu, id),
        const DeepLinkTarget(DeepLinkKind.news, id),
        const DeepLinkTarget(DeepLinkKind.promo, id),
      ]) {
        final back = DeepLinkTarget.parse(t.toUri());
        expect((back.kind, back.id), (t.kind, t.id));
      }
      expect(DeepLinkTarget.parse('https://evil.example').kind, DeepLinkKind.none);
      expect(DeepLinkTarget.parse(null).kind, DeepLinkKind.none);
    });
  });

  group('esito dell\'invio', () {
    test('avviato, concluso, programmato', () {
      final s = parseSendResult({
        'status': 'sending', 'recipients': 600, 'already_received_24h': 0, 'enqueued': 500, 'limit_overridden': false,
      });
      expect(s, isA<SendStarted>().having((x) => x.recipients, 'recipients', 600));
      final f = parseSendResult({'status': 'sent', 'recipients': 3, 'enqueued': 3, 'limit_overridden': true});
      expect((f as SendStarted).limitOverridden, isTrue);
      final p = parseSendResult({'status': 'scheduled', 'scheduled_at': '2026-12-12T18:00:00+00:00'});
      expect((p as SendScheduled).at, DateTime.utc(2026, 12, 12, 18));
    });

    test('frequency_limit_exceeded: conteggi dal DETAIL (stringa JSON o mappa)', () {
      final e = PostgrestException(
          message: 'frequency_limit_exceeded', code: 'P0001',
          details: '{"recipients": 40, "already_received_24h": 3}');
      final l = limitExceededFrom(e)!;
      expect((l.counts!.recipients, l.counts!.alreadyReceived24h), (40, 3));
      final m = limitExceededFrom(const PostgrestException(
          message: 'frequency_limit_exceeded', details: {'recipients': 2, 'already_received_24h': 2}))!;
      expect(m.counts!.alreadyReceived24h, 2);
      expect(limitExceededFrom(const PostgrestException(message: 'frequency_limit_exceeded', details: 'boh'))!.counts,
          isNull);
      expect(limitExceededFrom(const PostgrestException(message: 'forbidden')), isNull);
      expect(limitExceededFrom(StateError('x')), isNull);
    });

    test('testo del limite', () {
      expect(alreadyReceivedText(const Audience(recipients: 40, alreadyReceived24h: 3)),
          '3 clienti hanno già ricevuto una promozione nelle ultime 24 ore');
      expect(alreadyReceivedText(const Audience(recipients: 40, alreadyReceived24h: 1)),
          '1 cliente ha già ricevuto una promozione nelle ultime 24 ore');
      expect(alreadyReceivedText(null), 'Alcuni clienti hanno già ricevuto una promozione nelle ultime 24 ore');
    });
  });

  test('describeCampaignError: codici noti, mai testo grezzo', () {
    PostgrestException e(String m, [String code = 'P0001']) => PostgrestException(message: m, code: code);
    expect(describeCampaignError(e('invalid_status')), 'La promozione è già stata inviata o annullata: aggiorna l\'elenco');
    expect(describeCampaignError(e('invalid_image_url')),
        'Immagine non accettata: caricala di nuovo. Se succede ancora, salva senza immagine e avvisa chi gestisce il sistema');
    expect(describeCampaignError(e('images_not_configured')),
        'Le immagini delle promozioni non sono configurate: salva senza immagine e avvisa chi gestisce il sistema');
    expect(describeCampaignError(e('invalid_deep_link')), 'Collegamento non valido: sceglilo di nuovo');
    expect(describeCampaignError(e('forbidden')), 'Operazione non consentita');
    expect(describeCampaignError(e('violates check constraint "x"', '23514')), 'Valore fuori dai limiti consentiti');
    expect(describeCampaignError(e('new row violates row-level security', '42501')), 'Operazione non consentita');
    expect(describeCampaignError(e('ERROR: syntax')), 'Operazione non riuscita. Riprova.');
    expect(describeCampaignError(const StorageException('The resource already exists')),
        'Caricamento dell\'immagine non riuscito. Riprova.');
    expect(describeCampaignError(Exception('rete')), 'Operazione non riuscita. Riprova.');
  });
}
