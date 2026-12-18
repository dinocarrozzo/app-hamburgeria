import 'package:customer/core/deep_links.dart';
import 'package:flutter_test/flutter_test.dart';

const id = '0b6f5c1e-3a2d-4c5b-9e8f-1a2b3c4d5e6f';

void main() {
  group('routeForLink: forme valide (stesso elenco di campaign_deep_link_ok)', () {
    test('promo, news, product', () {
      expect(routeForLink('hamburgeria://promo/$id'), '/promo/$id');
      expect(routeForLink('hamburgeria://news/$id'), '/news/$id');
      expect(routeForLink('hamburgeria://product/$id'), '/product/$id');
    });

    test('menu senza e con sede', () {
      expect(routeForLink('hamburgeria://menu'), '/menu');
      expect(routeForLink('hamburgeria://menu?location=$id'), '/menu?location=$id');
    });

    test('orders/<uuid> rifiutato dai link esterni (non è nell\'elenco del server)', () {
      expect(routeForLink('hamburgeria://orders/$id'), isNull);
    });

    test('spazi attorno ignorati', () {
      expect(routeForLink('  hamburgeria://promo/$id \n'), '/promo/$id');
    });
  });

  group('routeForLink: tutto il resto -> null', () {
    test('maiuscole nello UUID, nel percorso o nello schema', () {
      expect(routeForLink('hamburgeria://promo/${id.toUpperCase()}'), isNull);
      expect(routeForLink('hamburgeria://PROMO/$id'), isNull);
      expect(routeForLink('HAMBURGERIA://promo/$id'), isNull);
      expect(routeForLink('hamburgeria://Menu'), isNull);
      expect(routeForLink('hamburgeria://menu?location=${id.toUpperCase()}'), isNull);
    });

    test('UUID non validi', () {
      expect(routeForLink('hamburgeria://promo/123'), isNull);
      expect(routeForLink('hamburgeria://promo/'), isNull);
      expect(routeForLink('hamburgeria://promo'), isNull);
      expect(routeForLink('hamburgeria://promo/${id.substring(1)}'), isNull);
      expect(routeForLink('hamburgeria://promo/${id.replaceAll('-', '')}'), isNull);
      expect(routeForLink('hamburgeria://promo/g${id.substring(1)}'), isNull);
    });

    test('percorsi extra', () {
      expect(routeForLink('hamburgeria://promo/$id/extra'), isNull);
      expect(routeForLink('hamburgeria://promo/$id/'), isNull);
      expect(routeForLink('hamburgeria://menu/'), isNull);
      expect(routeForLink('hamburgeria://profile'), isNull);
      expect(routeForLink('hamburgeria://orders'), isNull);
      expect(routeForLink('hamburgeria://checkout'), isNull);
      expect(routeForLink('hamburgeria://profile/delete'), isNull);
    });

    test('schemi diversi', () {
      expect(routeForLink('https://promo/$id'), isNull);
      expect(routeForLink('http://hamburgeria/promo/$id'), isNull);
      expect(routeForLink('hamburgeria:/promo/$id'), isNull);
      expect(routeForLink('javascript://promo/$id'), isNull);
      expect(routeForLink('/promo/$id'), isNull);
    });

    test('query sconosciute o in più, frammenti', () {
      expect(routeForLink('hamburgeria://promo/$id?x=1'), isNull);
      expect(routeForLink('hamburgeria://menu?sede=$id'), isNull);
      expect(routeForLink('hamburgeria://menu?location=$id&x=1'), isNull);
      expect(routeForLink('hamburgeria://menu?location='), isNull);
      expect(routeForLink('hamburgeria://menu?'), isNull);
      expect(routeForLink('hamburgeria://menu#top'), isNull);
    });

    test('vuoto o null', () {
      expect(routeForLink(null), isNull);
      expect(routeForLink(''), isNull);
      expect(routeForLink('   '), isNull);
    });
  });

  test('routeForOrderId: solo UUID minuscoli', () {
    expect(routeForOrderId(id), '/orders/$id');
    expect(routeForOrderId(id.toUpperCase()), isNull);
    expect(routeForOrderId('x'), isNull);
    expect(routeForOrderId(null), isNull);
  });
}
