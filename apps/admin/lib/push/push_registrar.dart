import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/role_provider.dart';
import 'push_token_source.dart';

abstract class PushBackend {
  Future<void> register({required String token, required String platform, required String app});
  Future<void> unregister(String token);
}

class SupabasePushBackend implements PushBackend {
  SupabasePushBackend(this._client);

  final SupabaseClient _client;

  @override
  Future<void> register({
    required String token,
    required String platform,
    required String app,
  }) async {
    await _client.rpc('register_push_token', params: {
      'p_token': token,
      'p_platform': platform,
      'p_app': app,
      'p_marketing_consent': null,
    });
  }

  @override
  Future<void> unregister(String token) async {
    await _client.rpc('unregister_push_token', params: {'p_token': token});
  }
}

/// Registra il token del dispositivo per lo staff/admin che ha fatto accesso.
/// Gli errori non bloccano mai l'app e il token non viene mai scritto nei log.
class PushRegistrar {
  PushRegistrar({
    required this.backend,
    required this.source,
    void Function(String message)? log,
  }) : _log = log ?? debugPrint;

  static const app = 'staff';

  final PushBackend backend;
  final PushTokenSource source;
  final void Function(String message) _log;

  String? _startedFor;
  String? _lastToken;
  StreamSubscription<String>? _refreshSub;
  int _generation = 0;

  Future<void> start(Profile profile) async {
    if (profile.role == AppRole.customer) return;
    if (_startedFor == profile.id) return;
    _startedFor = profile.id;
    final generation = ++_generation;
    _cancelRefresh();
    try {
      _refreshSub = source.onTokenRefresh().listen(
        (token) => _register(token, generation),
        onError: (Object e) => _log('Token push: errore sul rinnovo (${e.runtimeType})'),
      );
      final token = await source.currentToken();
      if (token != null && token.isNotEmpty) await _register(token, generation);
    } catch (e) {
      _log('Token push: lettura non riuscita (${e.runtimeType})');
    }
  }

  Future<void> _register(String token, int generation) async {
    if (token.isEmpty || generation != _generation) return;
    try {
      await backend.register(token: token, platform: source.platform, app: app);
      if (generation == _generation) _lastToken = token;
    } catch (e) {
      _log('Token push: registrazione non riuscita (${e.runtimeType})');
    }
  }

  /// Da chiamare PRIMA di `signOut`: il dispositivo smette di ricevere gli avvisi.
  Future<void> unregister() async {
    _generation++;
    _startedFor = null;
    _cancelRefresh();
    final token = _lastToken;
    _lastToken = null;
    if (token == null) return;
    try {
      await backend.unregister(token);
    } catch (e) {
      _log('Token push: cancellazione non riuscita (${e.runtimeType})');
    }
  }

  void dispose() {
    _generation++;
    _cancelRefresh();
  }

  // Non si attende la cancellazione: non può fallire in modo utile e non deve
  // mai ritardare l'uscita.
  void _cancelRefresh() {
    final sub = _refreshSub;
    _refreshSub = null;
    if (sub != null) unawaited(sub.cancel());
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final pushBackendProvider = Provider<PushBackend>(
  (ref) => throw UnimplementedError('pushBackendProvider non sovrascritto'),
);

final pushRegistrarProvider = Provider<PushRegistrar>((ref) {
  final registrar = PushRegistrar(
    backend: ref.watch(pushBackendProvider),
    source: ref.watch(pushTokenSourceProvider),
  );
  ref.onDispose(registrar.dispose);
  return registrar;
});
