import 'dart:async';

import 'package:customer/auth/auth_errors.dart';
import 'package:customer/auth/auth_failure.dart';
import 'package:customer/auth/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthApiException;

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  group('codice di conferma', () {
    Future<TestApp> open(WidgetTester t, {FakeAuthRepository? auth, String query = ''}) async {
      final app = await pumpCustomerApp(t, auth: auth);
      app.container.read(pendingEmailProvider.notifier).set('mario@posta.it');
      await app.go('/verify$query');
      return app;
    }

    testWidgets('solo 6 cifre: lettere scartate, lunghezza verificata', (t) async {
      final app = await open(t);
      await t.enterText(find.byKey(const Key('verify-code')), '12ab34');
      await t.tap(find.byKey(const Key('verify-submit')));
      await t.pumpAndSettle();
      expect(find.text('Il codice ha 6 cifre'), findsOneWidget);
      await t.enterText(find.byKey(const Key('verify-code')), '12345678');
      await t.pump();
      expect(t.widget<TextFormField>(find.byKey(const Key('verify-code'))).controller!.text, '123456');
      expect(app.auth.verifications, isEmpty);
    });

    testWidgets('codice giusto: utente collegato e ritorno a next', (t) async {
      final app = await open(t, query: '?next=%2Fcheckout');
      await t.enterText(find.byKey(const Key('verify-code')), '123456');
      await t.tap(find.byKey(const Key('verify-submit')));
      await t.pumpAndSettle();
      expect(app.auth.verifications.single, (email: 'mario@posta.it', code: '123456'));
      expect(app.location, '/checkout');
      expect(app.container.read(pendingEmailProvider), isNull);
    });

    testWidgets('codice sbagliato: messaggio mappato', (t) async {
      final auth = FakeAuthRepository()..verifyError = failure(AuthFailureKind.invalidCode);
      await open(t, auth: auth);
      await t.enterText(find.byKey(const Key('verify-code')), '000000');
      await t.tap(find.byKey(const Key('verify-submit')));
      await t.pumpAndSettle();
      expect(find.text('Codice non valido o scaduto: chiedine uno nuovo'), findsOneWidget);
    });

    testWidgets('«Invia di nuovo» con attesa di 60 s', (t) async {
      final app = await open(t, query: '?sent=1');
      TextButton resend() => t.widget<TextButton>(find.byKey(const Key('verify-resend')));
      expect(resend().onPressed, isNull);
      expect(find.text('Invia di nuovo tra 60 s'), findsOneWidget);
      await t.pump(const Duration(seconds: 59));
      expect(find.text('Invia di nuovo tra 1 s'), findsOneWidget);
      expect(resend().onPressed, isNull);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Invia di nuovo'), findsOneWidget);
      await t.tap(find.byKey(const Key('verify-resend')));
      await t.pump();
      expect(app.auth.resends, ['mario@posta.it']);
      expect(find.text('Ti abbiamo inviato un nuovo codice'), findsOneWidget);
      expect(find.text('Invia di nuovo tra 60 s'), findsOneWidget);
      await t.tap(find.byKey(const Key('verify-resend')), warnIfMissed: false);
      await t.pump();
      expect(app.auth.resends, hasLength(1));
      await t.pump(const Duration(seconds: 61));
    });

    testWidgets('doppio tocco su «Conferma» nello stesso frame: una sola verifica', (t) async {
      final auth = FakeAuthRepository()..callGate = Completer<void>();
      final app = await open(t, auth: auth);
      await t.enterText(find.byKey(const Key('verify-code')), '123456');
      await t.tap(find.byKey(const Key('verify-submit')));
      await t.tap(find.byKey(const Key('verify-submit')));
      await t.pump();
      expect(app.auth.verifications, hasLength(1));
      auth.callGate!.complete();
      await t.pumpAndSettle();
      expect(app.auth.verifications, hasLength(1));
    });

    testWidgets('doppio tocco su «Invia di nuovo» nello stesso frame: un solo reinvio', (t) async {
      final auth = FakeAuthRepository()..callGate = Completer<void>();
      final app = await open(t, auth: auth);
      await t.tap(find.byKey(const Key('verify-resend')));
      await t.tap(find.byKey(const Key('verify-resend')));
      await t.pump();
      expect(app.auth.resends, hasLength(1));
      auth.callGate!.complete();
      await t.pumpAndSettle();
      expect(app.auth.resends, hasLength(1));
      await t.pump(const Duration(seconds: 61));
    });

    testWidgets('senza codice appena inviato il reinvio è subito disponibile', (t) async {
      await open(t);
      expect(t.widget<TextButton>(find.byKey(const Key('verify-resend'))).onPressed, isNotNull);
    });
  });

  group('recupero password', () {
    Future<void> requestCode(WidgetTester t) async {
      await t.enterText(find.byKey(const Key('reset-email')), 'chiunque@posta.it');
      await t.tap(find.byKey(const Key('reset-send')));
      await t.pumpAndSettle();
    }

    testWidgets('messaggio neutro con account esistente', (t) async {
      final app = await pumpCustomerApp(t);
      await app.go('/reset');
      await requestCode(t);
      expect(find.text(passwordResetSentMessage), findsOneWidget);
      expect(find.byKey(const Key('reset-code')), findsOneWidget);
    });

    testWidgets('stesso messaggio neutro se il server dice «utente non trovato»', (t) async {
      final auth = FakeAuthRepository()
        ..resetRequestError = const AuthApiException('User not found', code: 'user_not_found');
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset');
      await requestCode(t);
      expect(find.text(passwordResetSentMessage), findsOneWidget);
      expect(find.textContaining('non trovato'), findsNothing);
      expect(find.textContaining('non è registrata'), findsNothing);
      expect(find.textContaining('User not found'), findsNothing);
      expect(find.byKey(const Key('reset-code')), findsOneWidget);
    });

    testWidgets('rete assente: si resta sul primo passo con il messaggio di rete', (t) async {
      final auth = FakeAuthRepository()..resetRequestError = failure(AuthFailureKind.network);
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset');
      await requestCode(t);
      expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
      expect(find.byKey(const Key('reset-code')), findsNothing);
    });

    Future<void> fill(WidgetTester t, {String code = '123456', String pass = 'nuovapass1'}) async {
      if (code.isNotEmpty) await t.enterText(find.byKey(const Key('reset-code')), code);
      await t.enterText(find.byKey(const Key('reset-password')), pass);
      await t.enterText(find.byKey(const Key('reset-confirm')), pass);
    }

    testWidgets('codice e nuova password: controlli, errore del codice, successo', (t) async {
      final auth = FakeAuthRepository()..recoveryError = failure(AuthFailureKind.invalidCode);
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset?next=%2Fcheckout');
      await requestCode(t);
      await t.enterText(find.byKey(const Key('reset-code')), '123456');
      await t.enterText(find.byKey(const Key('reset-password')), 'nuovapass1');
      await t.enterText(find.byKey(const Key('reset-confirm')), 'diversa123');
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pumpAndSettle();
      expect(find.text('Le due password non coincidono'), findsOneWidget);
      expect(app.auth.recoveryCodes, isEmpty);
      await t.enterText(find.byKey(const Key('reset-confirm')), 'nuovapass1');
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pumpAndSettle();
      expect(find.text('Codice non valido o scaduto: chiedine uno nuovo'), findsOneWidget);
      expect(app.auth.passwordUpdates, isEmpty, reason: 'codice sbagliato: niente salvataggio');
      expect(find.byKey(const Key('reset-code')), findsOneWidget);
      auth.recoveryError = null;
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pumpAndSettle();
      expect(app.auth.recoveryCodes.last, (email: 'chiunque@posta.it', code: '123456'));
      expect(app.auth.passwordUpdates, ['nuovapass1']);
      expect(app.location, '/checkout');
    });

    testWidgets('password uguale alla precedente: messaggio dedicato, nuovo tentativo senza codice',
        (t) async {
      final auth = FakeAuthRepository()
        ..updatePasswordError = const AuthApiException('same', code: 'same_password');
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset');
      await requestCode(t);
      await fill(t);
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pumpAndSettle();
      expect(find.text('La nuova password deve essere diversa da quella attuale'), findsOneWidget);
      expect(app.location, startsWith('/reset'), reason: 'si resta sulla pagina per ritentare');
      expect(find.byKey(const Key('reset-code')), findsNothing,
          reason: 'il codice è già consumato: non si richiede');
      expect(find.text('Codice verificato: ora scegli la nuova password'), findsOneWidget);
      auth.updatePasswordError = null;
      await fill(t, code: '', pass: 'altrapass2');
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pumpAndSettle();
      expect(app.auth.recoveryCodes, hasLength(1), reason: 'il codice si verifica una volta sola');
      expect(app.auth.passwordUpdates, ['nuovapass1', 'altrapass2']);
      expect(app.location, '/');
    });

    testWidgets('password debole dal server: messaggio dedicato', (t) async {
      final auth = FakeAuthRepository()
        ..updatePasswordError = const AuthApiException('weak', code: 'weak_password');
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset');
      await requestCode(t);
      await fill(t);
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pumpAndSettle();
      expect(find.text('Password troppo debole: scegline una più lunga e meno comune'),
          findsOneWidget);
      expect(app.auth.recoveryCodes, hasLength(1));
    });

    testWidgets('doppio tocco su «Salva»: una sola verifica', (t) async {
      final auth = FakeAuthRepository()..callGate = Completer<void>();
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset');
      auth.callGate!.complete();
      await requestCode(t);
      auth.callGate = Completer<void>();
      await fill(t);
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.tap(find.byKey(const Key('reset-submit')));
      await t.pump();
      expect(app.auth.recoveryCodes, hasLength(1));
      auth.callGate!.complete();
      await t.pumpAndSettle();
      expect(app.auth.recoveryCodes, hasLength(1));
      expect(app.auth.passwordUpdates, hasLength(1));
    });

    testWidgets('doppio tocco su «Invia il codice»: una sola richiesta', (t) async {
      final auth = FakeAuthRepository()..callGate = Completer<void>();
      final app = await pumpCustomerApp(t, auth: auth);
      await app.go('/reset');
      await t.enterText(find.byKey(const Key('reset-email')), 'chiunque@posta.it');
      await t.tap(find.byKey(const Key('reset-send')));
      await t.tap(find.byKey(const Key('reset-send')));
      await t.pump();
      expect(app.auth.resetRequests, hasLength(1));
      auth.callGate!.complete();
      await t.pumpAndSettle();
      expect(app.auth.resetRequests, hasLength(1));
    });
  });
}
