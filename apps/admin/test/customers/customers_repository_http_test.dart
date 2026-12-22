// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:admin/customers/customer_models.dart';
import 'package:admin/customers/customers_repository.dart';
import 'package:admin/orders/order_models.dart' show OrderType;
import 'package:admin/promotions/campaign_models.dart' show SegmentPreset;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../zones/zone_repository_http_test.dart' show FakeHttp;

(SupabaseCustomersRepository, FakeHttp) repoReturning(Object body) {
  final fake = FakeHttp(body);
  final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
  addTearDown(client.dispose);
  return (SupabaseCustomersRepository(client), fake);
}

/// [percorso, corpo] dell'unica richiesta (lista: `expect` confronta le mappe in profondità).
List<Object?> call(FakeHttp h) {
  final r = h.requests.single as http.Request;
  return [r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)];
}

void main() {
  test('customersRepositoryProvider va sovrascritto', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(() => c.read(customersRepositoryProvider), throwsA(anything));
  });

  test('dashboard: solo date (senza ore né fuso) e sede; rapporti nulli', () async {
    final (repo, h) = repoReturning({
      'registered_customers': 7, 'new_customers': 2, 'consented_customers': 4, 'ordering_customers': 4,
      'recurring_customers': 1, 'repeat_rate': 0.25, 'orders': 6, 'revenue': 114.10, 'avg_ticket': 19.02,
      'orders_per_customer': null, 'points_earned': 349, 'points_redeemed': 50,
    });
    final d = await repo.dashboard(DateTime(2026, 1, 5), DateTime(2026, 12, 22, 23, 59), locationId: 'l1');
    expect(call(h),
        ['/rest/v1/rpc/customer_dashboard', {'p_from': '2026-01-05', 'p_to': '2026-12-22', 'p_location_id': 'l1'}]);
    expect((d.registered, d.newCustomers, d.consented, d.ordering, d.recurring, d.repeatRate, d.orders),
        (7, 2, 4, 4, 1, 0.25, 6));
    expect((d.revenueCents, d.avgTicketCents, d.ordersPerCustomer, d.pointsEarned, d.pointsRedeemed),
        (11410, 1902, null, 349, 50));
  });

  test('list: tutti i filtri; un segmento sconosciuto si ignora', () async {
    final (repo, h) = repoReturning({
      'total': 9,
      'rows': [
        {
          'user_id': 'c1', 'full_name': 'Anna', 'email': 'a@x.it', 'phone': null, 'orders_count': 3, 'total_spent': 62.5,
          'days_since_last_order': 5, 'favorite_location': 'Lequile', 'points': 40, 'marketing_consent': true,
          'segments': ['abituali', 'futuro'],
        }
      ],
    });
    final p = await repo.list(
        const CustomerFilter(
            search: 'an', locationId: 'l1', segment: SegmentPreset.maiOrdinato, consent: false, sort: CustomerSort.name),
        limit: 50,
        offset: 100);
    expect(call(h), [
      '/rest/v1/rpc/customer_list',
      {
        'p_search': 'an', 'p_location_id': 'l1', 'p_segment': 'mai_ordinato', 'p_consent': false, 'p_sort': 'name',
        'p_limit': 50, 'p_offset': 100,
      }
    ]);
    expect((p.total, p.rows.single.totalSpentCents, p.rows.single.consent), (9, 6250, true));
    expect(p.rows.single.segments, [SegmentPreset.abituali]);
  });

  test('detail', () async {
    final (repo, h) = repoReturning({
      'user_id': 'c1', 'full_name': null, 'email': 'a@x.it', 'phone': '3', 'registered_at': '2026-01-01T10:00:00+00:00',
      'orders_count': 1, 'total_spent': 10, 'avg_ticket': 10, 'first_order_at': '2026-02-01T10:00:00+00:00',
      'last_order_at': '2026-02-01T10:00:00+00:00', 'days_since_last_order': 3, 'pickup_count': 0, 'delivery_count': 1,
      'favorite_type': 'delivery', 'favorite_location': 'Lecce', 'points': 5, 'marketing_consent': false,
      'marketing_consent_at': '2026-03-01T10:00:00+00:00', 'segments': <String>[],
      'top_products': [{'name': 'Bacon', 'quantity': 2}], 'top_categories': <Object>[],
    });
    final d = await repo.detail('c1');
    expect(call(h), ['/rest/v1/rpc/customer_detail', {'p_user_id': 'c1'}]);
    expect((d.displayName, d.favoriteType, d.consent, d.consentAt, d.avgTicketCents),
        ('a@x.it', OrderType.delivery, false, DateTime.utc(2026, 3, 1, 10), 1000));
    expect(d.topProducts, [(name: 'Bacon', quantity: 2)]);
  });

  test('segments: chiavi sconosciute saltate', () async {
    final (repo, h) = repoReturning([
      {'key': 'dormienti', 'rule': 'R', 'total': 7, 'consented': 3},
      {'key': 'futuro', 'rule': 'X', 'total': 1, 'consented': 1},
    ]);
    final s = (await repo.segments()).single;
    expect(call(h).first, '/rest/v1/rpc/customer_segments');
    expect((s.preset, s.rule, s.total, s.consented), (SegmentPreset.dormienti, 'R', 7, 3));
  });

  test('describeCustomerError: messaggi italiani, mai testo grezzo', () {
    PostgrestException e(String m, [String c = 'P0001']) => PostgrestException(message: m, code: c);
    expect(describeCustomerError(e('forbidden')), 'Operazione non consentita');
    expect(describeCustomerError(e('permission denied', '42501')), 'Operazione non consentita');
    expect(describeCustomerError(e('invalid_period')), 'Periodo non valido: controlla le date');
    expect(describeCustomerError(e('boom segreto')), 'Impossibile caricare i dati. Riprova.');
  });

  test('daysAgoText', () {
    expect([for (final d in [0, 1, 2]) daysAgoText(d)], ['oggi', 'ieri', '2 giorni fa']);
  });
}
