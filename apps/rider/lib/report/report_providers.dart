import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/session.dart';
import '../shift/shift_controller.dart';
import 'report_models.dart';
import 'report_repository.dart';

/// Il report di un turno. Legato all'utente collegato e libero appena nessuna schermata lo guarda:
/// dopo l'uscita non resta in memoria alcun nome di cliente (decisions §35). Nessun ritento
/// automatico: «Riprova» lo decide il rider.
final shiftReportProvider = FutureProvider.autoDispose
    .family<ShiftReport, String>((ref, shiftId) {
      ref.watch(authUserIdProvider);
      return loadShiftReport(ref.watch(reportRepositoryProvider), shiftId);
    }, retry: (_, _) => null);

/// I miei turni degli ultimi 7 giorni. Si rilegge quando il turno si apre o si chiude.
final recentShiftsProvider = FutureProvider.autoDispose<List<ShiftRef>>((ref) {
  ref.watch(authUserIdProvider);
  ref.watch(shiftControllerProvider.select((s) => (s.status, s.shift?.id)));
  return ref.watch(reportRepositoryProvider).recentShifts();
}, retry: (_, _) => null);
