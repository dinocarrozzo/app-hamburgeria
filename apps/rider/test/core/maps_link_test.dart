import 'package:flutter_test/flutter_test.dart';
import 'package:rider/core/maps_link.dart';

void main() {
  group('mapsDirectionsUri', () {
    test('coordinate valide: destinazione lat,lng, host e schema fissi', () {
      final u = mapsDirectionsUri(lat: 40.3, lng: 18.1, address: 'Via Roma 1')!;
      expect(u.scheme, 'https');
      expect(u.host, 'www.google.com');
      expect(u.path, '/maps/dir/');
      expect(u.queryParameters['api'], '1');
      expect(u.queryParameters['destination'], '40.3,18.1');
      expect(u.queryParameters['travelmode'], 'driving');
    });

    for (final c in <(String, double, double)>[
      ('(0,0)', 0, 0),
      ('latitudine fuori limite', 91, 18),
      ('longitudine fuori limite', 40, -181),
      ('non finita', double.nan, 18),
    ]) {
      test('${c.$1}: si usa l\'indirizzo', () {
        final u = mapsDirectionsUri(lat: c.$2, lng: c.$3, address: 'Via Roma 1, Lequile')!;
        expect(u.queryParameters['destination'], 'Via Roma 1, Lequile');
      });
    }

    test('coordinate mancanti o a metà: indirizzo', () {
      expect(mapsDirectionsUri(lat: 40.3, address: 'Via X 2')!.queryParameters['destination'], 'Via X 2');
      expect(mapsDirectionsUri(address: 'Via X 2')!.queryParameters['destination'], 'Via X 2');
    });

    test('caratteri speciali dell\'indirizzo codificati: nessuna iniezione di parametri', () {
      final u = mapsDirectionsUri(address: 'Via A & B #3 ?x=1 100% +2\nscala C')!;
      final text = u.toString();
      expect(text, isNot(contains('&B')));
      expect(text, isNot(contains('#')));
      expect(text, isNot(contains('\n')));
      // I parametri restano esattamente tre e la destinazione si ricostruisce identica (spazi compattati).
      expect(u.queryParameters.keys.toSet(), {'api', 'destination', 'travelmode'});
      expect(u.queryParameters['destination'], 'Via A & B #3 ?x=1 100% +2 scala C');
      expect(u.fragment, isEmpty);
    });

    test('indirizzo vuoto e nessuna coordinata: nessun collegamento', () {
      expect(mapsDirectionsUri(address: '   '), isNull);
      expect(mapsDirectionsUri(), isNull);
      expect(mapsDirectionsUri(lat: 0, lng: 0, address: ''), isNull);
    });
  });

  group('PhoneLink.sanitize', () {
    test('numeri validi: cifre e un + iniziale', () {
      expect(PhoneLink.sanitize('+39 333 123 4567'), '+393331234567');
      expect(PhoneLink.sanitize('(0832) 12-34.56'), '0832123456');
      expect(PhoneLink.sanitize('  3331234567 '), '3331234567');
    });

    test('tutto il resto è rifiutato: nessun numero nel collegamento', () {
      for (final bad in [
        null,
        '',
        '   ',
        '123',
        'chiama 333',
        '333;ATD',
        '333,1234567',
        '*21#333',
        '333#1234',
        '+39+333123456',
        '3331234567 int. 2',
        '1' * 30,
      ]) {
        expect(PhoneLink.sanitize(bad), isNull, reason: '$bad');
        expect(PhoneLink.uri(bad), isNull, reason: '$bad');
      }
    });

    test('uri: schema tel e numero ripulito', () {
      expect(PhoneLink.uri('+39 333 123 4567').toString(), 'tel:+393331234567');
    });
  });
}
