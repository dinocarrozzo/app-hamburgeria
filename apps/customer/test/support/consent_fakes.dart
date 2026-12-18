import 'package:customer/consent/consent_repository.dart';

class FakeConsentRepository implements ConsentRepository {
  final List<({String token, bool granted, String policyVersion})> calls = [];

  /// Consenso per token (assente = token non registrato).
  final Map<String, bool> devices = {'tok-1': false};
  bool? last;
  Object? setError;

  @override
  Future<void> setMarketing({required String token, required bool granted, required String policyVersion}) async {
    calls.add((token: token, granted: granted, policyVersion: policyVersion));
    if (setError != null) throw setError!;
    devices[token] = granted;
    last = granted;
  }

  @override
  Future<bool?> deviceConsent({required String userId, required String token}) async => devices[token];

  @override
  Future<bool?> lastGranted(String userId) async => last;
}
