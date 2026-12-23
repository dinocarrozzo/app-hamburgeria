import 'package:customer/consent/consent_repository.dart';

import 'orders_fakes.dart';

class FakeConsentRepository implements ConsentRepository {
  final List<({String token, bool granted, String policyVersion})> calls = [];

  /// Consenso per token (assente = token non registrato).
  final Map<String, bool> devices = {'tok-1': false};
  bool? last;
  Object? setError;

  /// Se impostato, un token è «registrato sul server» solo se questa funzione dice sì
  /// (`deviceConsent` = null e `set_marketing_consent` = `token_not_found` altrimenti).
  bool Function(String token)? isRegistered;

  @override
  Future<void> setMarketing({required String token, required bool granted, required String policyVersion}) async {
    calls.add((token: token, granted: granted, policyVersion: policyVersion));
    if (isRegistered != null && !isRegistered!(token)) throw rpcError('token_not_found');
    if (setError != null) throw setError!;
    devices[token] = granted;
    last = granted;
  }

  @override
  Future<bool?> deviceConsent({required String userId, required String token}) async => (isRegistered != null && !isRegistered!(token)) ? null : devices[token];

  @override
  Future<bool?> lastGranted(String userId) async => last;
}
