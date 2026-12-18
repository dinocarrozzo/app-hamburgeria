import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Consenso alle promozioni (per dispositivo, sul token: decisions §17). Si concede e si
/// ritira SOLO con `set_marketing_consent` e la versione dell'informativa mostrata (0020).
abstract class ConsentRepository {
  Future<void> setMarketing({required String token, required bool granted, required String policyVersion});

  /// Consenso registrato per questo dispositivo dell'utente (null = token non registrato).
  Future<bool?> deviceConsent({required String userId, required String token});

  /// Ultima scelta registrata dall'utente su qualunque dispositivo (`consent_log`), null se
  /// nessuna.
  Future<bool?> lastGranted(String userId);
}

class SupabaseConsentRepository implements ConsentRepository {
  SupabaseConsentRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<void> setMarketing({required String token, required bool granted, required String policyVersion}) =>
      _client.rpc('set_marketing_consent', params: {
        'p_token': token,
        'p_granted': granted,
        'p_policy_version': policyVersion,
      });

  @override
  Future<bool?> deviceConsent({required String userId, required String token}) async {
    final row = await _client
        .from('push_tokens')
        .select('marketing_consent')
        .eq('user_id', userId)
        .eq('token', token)
        .eq('app', 'customer')
        .maybeSingle();
    return row?['marketing_consent'] as bool?;
  }

  @override
  Future<bool?> lastGranted(String userId) async {
    // filtro esplicito sull'utente: la RLS lascerebbe leggere tutto a un admin
    final row = await _client
        .from('consent_log')
        .select('granted')
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    return row?['granted'] as bool?;
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final consentRepositoryProvider = Provider<ConsentRepository>(
  (ref) => throw UnimplementedError('consentRepositoryProvider non sovrascritto'),
);
