import 'dart:async';

import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _constant = RegExp(r'\b[A-Z]+(?:_[A-Z]+)+\b');
final _exceptionClass = RegExp(r'\b[A-Z][A-Za-z]*Exception\b');

/// Codice breve e tecnico di un errore delle notifiche, per la schermata «Stato notifiche»
/// (es. `timeout`, `SERVICE_NOT_AVAILABLE`, `forbidden`, `PGRST202`). Mai il messaggio intero:
/// si estraggono solo costanti o nomi di classe, quindi nessun token né dato personale.
String pushErrorCode(Object e) {
  final code = switch (e) {
    TimeoutException() => 'timeout',
    // P0001 = errore sollevato dalle nostre funzioni SQL: il messaggio è già un codice.
    PostgrestException(code: 'P0001', :final message) when RegExp(r'^[a-z_]+$').hasMatch(message) => message,
    PostgrestException(:final code?) when code.isNotEmpty => code,
    // I plugin Firebase (FirebaseException è una PlatformException o ha la stessa forma nel
    // testo) mettono la causa vera nel messaggio Java: «java.io.IOException: AUTHENTICATION_FAILED».
    _ => _fromText(e),
  };
  return code.length > 48 ? code.substring(0, 48) : code;
}

String _fromText(Object e) {
  final text = e.toString();
  final constant = _constant.firstMatch(text)?.group(0);
  if (constant != null) return constant;
  final classes = _exceptionClass.allMatches(text).map((m) => m.group(0)!).toList();
  if (classes.isNotEmpty && classes.last != 'PlatformException') return classes.last;
  if (e is PlatformException && RegExp(r'^[\w-]+$').hasMatch(e.code)) return e.code;
  return '${e.runtimeType}';
}
