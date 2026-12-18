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

  test('stream auth: un errore non chiude lo stream e non arriva ai nuovi iscritti', () async {
    // onAuthStateChange è un ReplaySubject: l'errore emesso prima dell'iscrizione viene
    // ripetuto. Con il client vero: errore (es. rinnovo fallito), poi un login.
    final client = SupabaseClient('http://localhost:54321', 'anon');
    final repo = SupabaseAuthRepository(client);
    // ignore: invalid_use_of_internal_member
    client.auth.notifyException(Exception('rinnovo fallito'));
    final out = <String?>[];
    final errors = <Object>[];
    var done = false;
    final sub = repo.userIdChanges().listen(out.add, onError: errors.add, onDone: () => done = true);
    await Future<void>.delayed(Duration.zero);
    // ignore: invalid_use_of_internal_member
    client.auth.notifyAllSubscribers(AuthChangeEvent.signedIn,
        session: Session(
          accessToken: 'x',
          tokenType: 'bearer',
          user: const User(id: 'u1', appMetadata: {}, userMetadata: {}, aud: '', createdAt: ''),
        ));
    await Future<void>.delayed(Duration.zero);
    expect(errors, isEmpty);
    expect(done, isFalse);
    expect(out, ['u1'], reason: "il login dopo l'errore deve arrivare");
    unawaited(sub.cancel());
  });

  test('distinctUserIds: errore poi login, stream ancora aperto', () async {
    final raw = StreamController<String?>();
    final out = <String?>[];
    final errors = <Object>[];
    var done = false;
    final sub = distinctUserIds(raw.stream)
        .listen(out.add, onError: errors.add, onDone: () => done = true);
    raw.addError(Exception('offline'));
    raw.add('a');
    raw.addError(Exception('offline'));
    raw.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(out, ['a', null]);
    expect(errors, isEmpty);
    expect(done, isFalse);
    unawaited(sub.cancel());
  });
}
