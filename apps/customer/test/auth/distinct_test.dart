import 'dart:async';

import 'package:customer/auth/auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('distinctUserIds: solo i cambi veri di id', () async {
    final out = await distinctUserIds(Stream.fromIterable(['a', 'a', null, null, 'b', 'b', 'a']))
        .toList();
    expect(out, ['a', null, 'b', 'a']);
    final fromKnown =
        await distinctUserIds(Stream.fromIterable(['u', 'u', null]), initial: 'u').toList();
    expect(fromKnown, [null], reason: "il primo evento uguale all'id già noto si scarta");
  });

  test('SupabaseAuthRepository: rinnovi del token (stesso id) emettono una volta sola', () async {
    final raw = StreamController<String?>();
    final repo = SupabaseAuthRepository(SupabaseClient('http://localhost:54321', 'anon'),
        rawIdEvents: raw.stream);
    final out = <String?>[];
    final sub = repo.userIdChanges().listen(out.add);
    for (final id in ['a', 'a', 'a', null, null, 'b']) {
      raw.add(id);
    }
    await Future<void>.delayed(Duration.zero);
    expect(out, ['a', null, 'b']);
    unawaited(sub.cancel());
  });
}
