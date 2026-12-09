import 'package:admin/news/news_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('published_at sempre in UTC', () {
    test('un istante locale diventa "…Z" con lo stesso istante', () {
      final local = DateTime(2026, 12, 24, 20, 30); // ora locale del dispositivo
      final row = NewsItem(title: 't', body: 'b', publishedAt: local).toRow();
      final s = row['published_at'] as String;
      expect(s, endsWith('Z'), reason: 'mai un orario locale senza fuso');
      expect(DateTime.parse(s).isUtc, isTrue);
      expect(DateTime.parse(s).isAtSameMomentAs(local), isTrue);
      expect(s, local.toUtc().toIso8601String());
    });

    test('anche un istante già UTC resta lo stesso', () {
      final utc = DateTime.utc(2026, 7, 1, 10, 0);
      expect(NewsItem(title: 't', body: 'b', publishedAt: utc).toRow()['published_at'],
          '2026-07-01T10:00:00.000Z');
    });

    test('un offset nel testo letto dal server si converte in UTC', () {
      final item = NewsItem.fromJson({
        'id': 'n1',
        'title': 't',
        'body': 'b',
        'image_url': null,
        'location_id': null,
        'published_at': '2026-12-24T20:30:00+01:00',
      });
      expect(item.toRow()['published_at'], '2026-12-24T19:30:00.000Z');
    });

    test('estate e inverno: stringhe UTC esatte (offset +02:00 / +01:00 di Roma)', () {
      NewsItem at(String iso) => NewsItem.fromJson({
            'id': 'n', 'title': 't', 'body': 'b', 'image_url': null, 'location_id': null, 'published_at': iso,
          });
      expect(at('2026-07-15T09:00:00+02:00').toRow()['published_at'], '2026-07-15T07:00:00.000Z');
      expect(at('2026-01-15T09:00:00+01:00').toRow()['published_at'], '2026-01-15T08:00:00.000Z');
    });

    // Con TZ=Europe/Rome (come in produzione); con un altro fuso gli orari locali cambiano, quindi si salta.
    final isRome = DateTime(2026, 7, 15).timeZoneOffset == const Duration(hours: 2) &&
        DateTime(2026, 1, 15).timeZoneOffset == const Duration(hours: 1);
    test('estate e inverno: orari locali 09:00 a Roma -> UTC esatto', () {
      expect(NewsItem(title: 't', body: 'b', publishedAt: DateTime(2026, 7, 15, 9)).toRow()['published_at'],
          '2026-07-15T07:00:00.000Z');
      expect(NewsItem(title: 't', body: 'b', publishedAt: DateTime(2026, 1, 15, 9)).toRow()['published_at'],
          '2026-01-15T08:00:00.000Z');
    }, skip: isRome ? false : 'richiede TZ=Europe/Rome');

    test('publishedAt nullo: la chiave published_at non c\'è nel corpo', () {
      final row = const NewsItem(title: 't', body: 'b').toRow();
      expect(row.containsKey('published_at'), isFalse);
    });
  });

  test('toRow: testi ripuliti, immagine vuota -> null, sede null = tutte', () {
    final row = NewsItem(
            title: '  Ciao ',
            body: ' Testo\n',
            imageUrl: '  ',
            locationId: null,
            publishedAt: DateTime.utc(2026))
        .toRow();
    expect(row['title'], 'Ciao');
    expect(row['body'], 'Testo');
    expect(row['image_url'], isNull);
    expect(row['location_id'], isNull);
    expect(row.containsKey('id'), isFalse);
    expect(
        NewsItem(title: 't', body: 'b', imageUrl: ' https://x.it/a.png ', locationId: 'l1', publishedAt: DateTime.utc(2026))
            .toRow()['image_url'],
        'https://x.it/a.png');
  });

  test('isScheduled: solo se strettamente nel futuro', () {
    final now = DateTime(2026, 12, 9, 12);
    NewsItem at(DateTime t) => NewsItem(title: 't', body: 'b', publishedAt: t);
    expect(at(now.add(const Duration(minutes: 1))).isScheduled(now), isTrue);
    expect(at(now).isScheduled(now), isFalse);
    expect(at(now.subtract(const Duration(minutes: 1))).isScheduled(now), isFalse);
  });

  test('validatori', () {
    expect(newsTitleError(''), 'Obbligatorio');
    expect(newsTitleError('   '), 'Obbligatorio');
    expect(newsTitleError('a' * 200), isNull);
    expect(newsTitleError('a' * 201), 'Massimo 200 caratteri');
    expect(newsBodyError('\n'), 'Obbligatorio');
    expect(newsBodyError('a' * 5000), isNull);
    expect(newsBodyError('a' * 5001), 'Massimo 5000 caratteri');
    for (final ok in ['', '  ', 'http://x.it', 'https://x.it/a.png?q=1', 'HTTPS://X.IT']) {
      expect(newsImageError(ok), isNull, reason: ok);
    }
    for (final bad in ['ftp://x.it', 'www.x.it', 'javascript:alert(1)', 'https://', 'http://a b', 'x.it/a.png', 'httpx://a.it']) {
      expect(newsImageError(bad), 'Indirizzo http(s) non valido', reason: bad);
    }
  });

  test('etichetta della sede', () {
    expect(newsLocationLabel(null, {'a': 'Lecce'}), 'Tutte le sedi');
    expect(newsLocationLabel('a', {'a': 'Lecce'}), 'Lecce');
    expect(newsLocationLabel('zzz', {'a': 'Lecce'}), 'Sede sconosciuta');
    expect(newsLocationLabel('a', const {}), 'Sede sconosciuta');
  });

  test('formatNewsDate: ora locale dd/MM/yyyy HH:mm', () {
    expect(formatNewsDate(DateTime(2026, 3, 5, 9, 7)), '05/03/2026 09:07');
    expect(formatNewsDate(DateTime(2026, 12, 24, 20, 30).toUtc()), '24/12/2026 20:30');
  });
}
