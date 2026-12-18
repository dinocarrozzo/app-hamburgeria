// L'elenco dei collegamenti ammessi è ancorato a inizio e fine (^…$): un collegamento ammesso
// nascosto dentro un altro indirizzo non deve aprire nulla.
import 'package:customer/core/deep_links.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = 'bbbbbbbb-0000-4000-8000-000000000001';

void main() {
  test('collegamento ammesso dentro un altro indirizzo: rifiutato', () {
    for (final link in [
      'x://y?hamburgeria://promo/$_id',
      'https://esempio.it/hamburgeria://product/$_id',
      'xhamburgeria://news/$_id',
      'evil:hamburgeria://menu',
      'x://hamburgeria://menu?location=$_id',
    ]) {
      expect(routeForLink(link), isNull, reason: link);
    }
  });

  test('coda dopo un collegamento ammesso: rifiutato', () {
    for (final link in [
      'hamburgeria://promo/$_id/altro',
      'hamburgeria://promo/${_id}x',
      'hamburgeria://menu?location=$_id&x=1',
      'hamburgeria://menux',
      'hamburgeria://product/$_id#frammento',
    ]) {
      expect(routeForLink(link), isNull, reason: link);
    }
  });

  test('controllo: le forme esatte sono accettate', () {
    expect(routeForLink('hamburgeria://promo/$_id'), '/promo/$_id');
    expect(routeForLink('hamburgeria://menu?location=$_id'), '/menu?location=$_id');
  });
}
