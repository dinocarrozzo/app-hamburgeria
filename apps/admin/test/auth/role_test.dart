import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppRole.fromDb', () {
    test('mappa i tre ruoli', () {
      expect(AppRole.fromDb('customer'), AppRole.customer);
      expect(AppRole.fromDb('staff'), AppRole.staff);
      expect(AppRole.fromDb('admin'), AppRole.admin);
    });

    test('ruolo sconosciuto o vuoto -> FormatException', () {
      expect(() => AppRole.fromDb('owner'), throwsFormatException);
      expect(() => AppRole.fromDb(''), throwsFormatException);
      expect(() => AppRole.fromDb('Admin'), throwsFormatException);
    });
  });

  test('Profile.fromRow legge ruolo e sede', () {
    final p = Profile.fromRow({'id': 'x', 'role': 'staff', 'location_id': 'l'});
    expect((p.id, p.role, p.locationId), ('x', AppRole.staff, 'l'));
    expect(Profile.fromRow({'id': 'x', 'role': 'admin', 'location_id': null}).locationId, isNull);
  });

  group('userIdChanges (distinct)', () {
    Future<List<String?>> run(List<String?> events, {String? initial}) async {
      final c = StreamController<String?>();
      final out = userIdChanges(c.stream, initial: initial).toList();
      events.forEach(c.add);
      await c.close();
      return out;
    }

    test('id ripetuti (rinnovi del token) emettono una sola volta', () async {
      expect(await run(['a', 'a', 'a']), ['a']);
    });

    test('il primo evento uguale al valore iniziale è scartato', () async {
      expect(await run(['a', 'a'], initial: 'a'), isEmpty);
    });

    test('i cambi reali passano, anche verso null e ritorno', () async {
      expect(await run(['a', 'a', null, null, 'b', 'a']), ['a', null, 'b', 'a']);
    });
  });
}
