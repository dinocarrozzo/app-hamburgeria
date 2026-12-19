import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/auth/auth_failure.dart';

import '../support/fakes.dart';
import '../support/harness.dart';

void main() {
  Future<void> requestCode(WidgetTester t, TestApp app) async {
    await app.go('/reset');
    await t.enterText(find.byKey(const Key('reset-email')), ' luca@posta.it ');
    await t.tap(find.byKey(const Key('reset-send')));
    await t.pumpAndSettle();
  }

  testWidgets('richiesta del codice: messaggio neutro e passo del codice', (t) async {
    final app = await pumpRiderApp(t);
    await requestCode(t, app);
    expect(app.auth.resetRequests.single, 'luca@posta.it');
    expect(find.text("Se l'email è registrata, ti abbiamo inviato un codice"), findsOneWidget);
    expect(find.byKey(const Key('reset-code')), findsOneWidget);
  });

  testWidgets("l'email sconosciuta dà lo stesso messaggio neutro", (t) async {
    final auth = FakeAuthRepository()..resetRequestError = failure(AuthFailureKind.unknown);
    final app = await pumpRiderApp(t, auth: auth);
    await requestCode(t, app);
    expect(find.text("Se l'email è registrata, ti abbiamo inviato un codice"), findsOneWidget);
    expect(find.byKey(const Key('reset-code')), findsOneWidget);
  });

  testWidgets('primo accesso: codice, scelta della password, il rider entra su «Turno»', (t) async {
    final app = await pumpRiderApp(t);
    await requestCode(t, app);
    await t.enterText(find.byKey(const Key('reset-code')), '123456');
    await t.enterText(find.byKey(const Key('reset-password')), 'nuovapass1');
    await t.enterText(find.byKey(const Key('reset-confirm')), 'nuovapass1');
    await t.tap(find.byKey(const Key('reset-submit')));
    await t.pumpAndSettle();
    expect(app.auth.recoveryCodes.single, (email: 'luca@posta.it', code: '123456'));
    expect(app.auth.passwordUpdates, ['nuovapass1']);
    expect(app.location, '/shift');
    expect(app.push.registered.single.app, 'rider');
  });

  testWidgets('password rifiutata dopo il codice: si ritenta senza ridigitare il codice', (t) async {
    final auth = FakeAuthRepository()..updatePasswordError = failure(AuthFailureKind.weakPassword);
    final app = await pumpRiderApp(t, auth: auth);
    await requestCode(t, app);
    await t.enterText(find.byKey(const Key('reset-code')), '123456');
    await t.enterText(find.byKey(const Key('reset-password')), 'password1');
    await t.enterText(find.byKey(const Key('reset-confirm')), 'password1');
    await t.tap(find.byKey(const Key('reset-submit')));
    await t.pumpAndSettle();
    expect(find.text('Password troppo debole: scegline una più lunga e meno comune'), findsOneWidget);
    expect(find.byKey(const Key('reset-code')), findsNothing, reason: 'il codice è già stato consumato');
    auth.updatePasswordError = null;
    await t.enterText(find.byKey(const Key('reset-password')), 'Piu-lunga-1');
    await t.enterText(find.byKey(const Key('reset-confirm')), 'Piu-lunga-1');
    await t.tap(find.byKey(const Key('reset-submit')));
    await t.pumpAndSettle();
    expect(auth.recoveryCodes, hasLength(1), reason: 'un solo codice usato');
    expect(auth.passwordUpdates, ['password1', 'Piu-lunga-1']);
  });

  testWidgets('codice sbagliato: errore e nessuna sessione', (t) async {
    final auth = FakeAuthRepository()..recoveryError = failure(AuthFailureKind.invalidCode);
    final app = await pumpRiderApp(t, auth: auth);
    await requestCode(t, app);
    await t.enterText(find.byKey(const Key('reset-code')), '000000');
    await t.enterText(find.byKey(const Key('reset-password')), 'nuovapass1');
    await t.enterText(find.byKey(const Key('reset-confirm')), 'nuovapass1');
    await t.tap(find.byKey(const Key('reset-submit')));
    await t.pumpAndSettle();
    expect(find.text('Codice non valido o scaduto: chiedine uno nuovo'), findsOneWidget);
    expect(app.auth.passwordUpdates, isEmpty);
    expect(app.auth.userId, isNull);
  });

  testWidgets('pulsanti bloccati in volo: una sola richiesta del codice', (t) async {
    final auth = FakeAuthRepository()..callGate = Completer<void>();
    final app = await pumpRiderApp(t, auth: auth);
    await app.go('/reset');
    await t.enterText(find.byKey(const Key('reset-email')), 'luca@posta.it');
    await t.tap(find.byKey(const Key('reset-send')));
    await t.tap(find.byKey(const Key('reset-send')));
    await t.pump();
    expect(auth.resetRequests, hasLength(1));
    auth.callGate!.complete();
    await t.pumpAndSettle();
  });
}
