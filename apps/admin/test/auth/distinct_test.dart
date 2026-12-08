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
}
