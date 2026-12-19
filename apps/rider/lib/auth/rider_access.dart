import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'session.dart';

/// Profilo di chi ha fatto l'accesso (tabella `profiles`, solo la propria riga per RLS).
class RiderProfile {
  const RiderProfile({
    required this.id,
    required this.role,
    this.fullName,
    this.phone,
    this.email,
    this.locationId,
  });

  final String id;

  /// Valore grezzo di `profiles.role`. L'app è solo per `rider`.
  final String role;
  final String? fullName;
  final String? phone;
  final String? email;
  final String? locationId;

  bool get isRider => role == 'rider';

  factory RiderProfile.fromRow(Map<String, dynamic> row) => RiderProfile(
        id: row['id'] as String,
        // Ruolo assente o non testuale: ripiego restrittivo (non rider).
        role: (row['role'] as String?) ?? '',
        fullName: row['full_name'] as String?,
        phone: row['phone'] as String?,
        email: row['email'] as String?,
        locationId: row['location_id'] as String?,
      );
}

abstract class RiderProfileRepository {
  Future<RiderProfile> load(String userId);
}

class SupabaseRiderProfileRepository implements RiderProfileRepository {
  SupabaseRiderProfileRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<RiderProfile> load(String userId) async {
    final row = await _client
        .from('profiles')
        .select('id, role, full_name, phone, email, location_id')
        .eq('id', userId)
        .maybeSingle();
    if (row == null) throw StateError('profilo non trovato');
    return RiderProfile.fromRow(row);
  }
}

/// Sovrascritto in `main.dart` (e nei test).
final riderProfileRepositoryProvider = Provider<RiderProfileRepository>(
  (ref) => throw UnimplementedError('riderProfileRepositoryProvider non sovrascritto'),
);

/// Profilo dell'utente collegato; null senza sessione. Dipende solo dall'id: un rinnovo del
/// token non lo ricarica. Nessun retry automatico: la pagina d'errore resta stabile finché il
/// rider non preme «Riprova».
final currentProfileProvider = FutureProvider<RiderProfile?>(
  (ref) async {
    final userId = await ref.watch(authUserIdProvider.future);
    if (userId == null) return null;
    return ref.watch(riderProfileRepositoryProvider).load(userId);
  },
  retry: (_, _) => null,
);

/// Esito del controllo del ruolo.
enum RiderAccessStatus {
  /// Profilo in lettura (o nessuna sessione: il router guarda prima la sessione).
  loading,

  /// Il profilo è di un `rider`: l'app si apre e il token push si registra.
  ok,

  /// Account di un altro ruolo (cliente, staff, admin): solo il messaggio e «Esci». Nessun
  /// token push, nessuna chiamata alle RPC dei rider.
  notRider,

  /// Profilo non leggibile (rete, server): «Riprova» o «Esci».
  error,
}

class RiderAccess {
  const RiderAccess(this.status, {this.userId, this.profile});

  final RiderAccessStatus status;

  /// Utente collegato a cui si riferisce l'esito.
  final String? userId;
  final RiderProfile? profile;

  bool get isOk => status == RiderAccessStatus.ok;

  /// Utente per cui registrare il token push: SOLO un rider confermato.
  String? get pushUserId => isOk ? userId : null;
}

/// Il profilo conta solo se è quello dell'utente collegato adesso (durante un cambio utente
/// Riverpod può ancora mostrare il valore del precedente) e anche durante un ricaricamento
/// dello stesso utente (nessun lampo di «caricamento» che farebbe annullare il token).
final riderAccessProvider = Provider<RiderAccess>((ref) {
  final user = ref.watch(authUserIdProvider);
  if (!user.hasValue) return const RiderAccess(RiderAccessStatus.loading);
  final userId = user.requireValue;
  if (userId == null) return const RiderAccess(RiderAccessStatus.loading);
  final profileAsync = ref.watch(currentProfileProvider);
  final profile = profileAsync.value;
  if (profile != null && profile.id == userId) {
    return RiderAccess(
      profile.isRider ? RiderAccessStatus.ok : RiderAccessStatus.notRider,
      userId: userId,
      profile: profile,
    );
  }
  if (profileAsync.hasError) return RiderAccess(RiderAccessStatus.error, userId: userId);
  return RiderAccess(RiderAccessStatus.loading, userId: userId);
});
