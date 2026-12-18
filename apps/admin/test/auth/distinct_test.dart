import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/fakes.dart';

void main() {
  test('SupabaseAuthRepository: eventi ripetuti con lo stesso id emettono una sola volta',
      () async {
    final raw = StreamController<String?>();
    final client = SupabaseClient('http://localhost:54321', 'anon');
    final repo = SupabaseAuthRepository(client, rawIdEvents: raw.stream);
    final out = <String?>[];
    final sub = repo.authUserIdChanges().listen(out.add);
    for (final id in ['a', 'a', 'a', null, null, 'b']) {
      raw.add(id);
    }
    await Future<void>.delayed(Duration.zero);
    expect(out, ['a', null, 'b']);
    unawaited(sub.cancel());
  });

  test('provider: tre rinnovi dello stesso id non ricaricano il profilo', () async {
    final repo = FakeAuthRepository(userId: 'u-staff', profiles: {'u-staff': staffProfile});
    final container = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(repo)]);
    addTearDown(container.dispose);
    final ids = <String?>[];
    final profiles = <String?>[];
    container.listen(authUserIdProvider, (_, n) => ids.add(n.value), fireImmediately: true);
    container.listen(currentProfileProvider, (_, n) => profiles.add(n.value?.id),
        fireImmediately: true);
    await container.read(currentProfileProvider.future);
    for (var i = 0; i < 3; i++) {
      repo.emitRaw('u-staff');
      await Future<void>.delayed(Duration.zero);
    }
    expect(repo.loadCount, 1);
    expect(ids.where((e) => e == 'u-staff'), hasLength(1));
    expect(profiles.where((e) => e == 'u-staff'), hasLength(1));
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
    final sub = repo.authUserIdChanges().listen(out.add, onError: errors.add, onDone: () => done = true);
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

  test('userIdChanges: errore poi login, stream ancora aperto', () async {
    final raw = StreamController<String?>();
    final out = <String?>[];
    final errors = <Object>[];
    var done = false;
    final sub = userIdChanges(raw.stream)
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
