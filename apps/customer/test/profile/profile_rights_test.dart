import 'dart:convert';
import 'dart:typed_data';

import 'package:customer/cart/cart_controller.dart';
import 'package:customer/checkout/checkout_memory.dart';
import 'package:customer/profile/export_data.dart';
import 'package:customer/profile/profile_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/menu_fixtures.dart';
import '../support/orders_fakes.dart';

Finder key(String k) => find.byKey(Key(k));

Future<void> tapKey(WidgetTester tester, String k) async {
  await tester.ensureVisible(key(k));
  await tester.pumpAndSettle();
  await tester.tap(key(k));
  await tester.pumpAndSettle();
}

const staffProfile = CustomerProfile(id: 'u-1', role: 'staff', fullName: 'Anna', phone: '+39 333 0000000', email: 'a@b.it');

void main() {
  group('Modifica di nome e telefono', () {
    testWidgets('salva i valori ripuliti; email in sola lettura', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      await app.go('/profile');
      await tapKey(tester, 'profile-edit');
      expect(app.location, '/profile/edit');
      expect(find.text('mario@posta.it'), findsOneWidget);
      expect(find.byKey(const Key('edit-email')), findsNothing, reason: 'nessun campo email modificabile');
      await tester.enterText(key('edit-name'), '  Luigi Bianchi ');
      await tester.enterText(key('edit-phone'), ' +39 320 1112223 ');
      await tapKey(tester, 'edit-save');
      expect(app.profiles.updates.single, (userId: 'u-1', fullName: 'Luigi Bianchi', phone: '+39 320 1112223'));
      expect(app.location, '/profile');
      expect(find.text('Luigi Bianchi'), findsOneWidget);
    });

    testWidgets('validazione: nome vuoto o telefono non valido -> nessun salvataggio', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      await app.go('/profile/edit');
      await tester.enterText(key('edit-name'), '   ');
      await tester.enterText(key('edit-phone'), 'abc');
      await tapKey(tester, 'edit-save');
      expect(find.text('Inserisci nome e cognome'), findsOneWidget);
      expect(find.text('Numero non valido: solo cifre, spazi e il + iniziale'), findsOneWidget);
      expect(app.profiles.updates, isEmpty);
    });

    testWidgets('errore di rete: messaggio semplice, si resta sulla pagina', (tester) async {
      final profiles = FakeProfileRepository({'u-1': profile1})..updateError = ClientException();
      final app = await pumpCustomerApp(tester, userId: 'u-1', profiles: profiles);
      await app.go('/profile/edit');
      await tapKey(tester, 'edit-save');
      expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
      expect(app.location, '/profile/edit');
    });
  });

  group('Scarica i miei dati', () {
    testWidgets('JSON di export_my_data al condivisore, con il nome del file', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1');
      await app.go('/profile');
      await tapKey(tester, 'profile-export');
      expect(app.profiles.exports, 1);
      final shared = app.sharer.files.single;
      expect(shared.fileName, 'i-miei-dati-hamburgeria.json');
      expect(shared.mimeType, 'application/json');
      expect(jsonDecode(utf8.decode(shared.bytes)), app.profiles.exported);
    });

    testWidgets('errore: messaggio, nessun file', (tester) async {
      final profiles = FakeProfileRepository({'u-1': profile1})..exportError = rpcError('qualcosa');
      final app = await pumpCustomerApp(tester, userId: 'u-1', profiles: profiles);
      await app.go('/profile');
      await tapKey(tester, 'profile-export');
      expect(app.sharer.files, isEmpty);
      expect(find.text('Qualcosa non ha funzionato. Riprova tra poco.'), findsOneWidget);
    });
  });

  group('Elimina account', () {
    testWidgets('«Elimina account» nascosto per i ruoli non cliente', (tester) async {
      final app = await pumpCustomerApp(tester, userId: 'u-1', profiles: FakeProfileRepository({'u-1': staffProfile}));
      await app.go('/profile');
      expect(key('profile-delete'), findsNothing);
      await app.go('/profile/delete');
      expect(find.text('Questo account si gestisce dal locale'), findsOneWidget);
      expect(key('delete-confirm'), findsNothing);
    });

    testWidgets('solo con ELIMINA scritto esatto; ordine: token, RPC, uscita; dati locali puliti', (tester) async {
      final store = MemoryKeyValueStoreWith(
          {cartStoreKey: '{}', checkoutMemoryKey: '{}', 'last_location_id': 'x', 'u-1-segreto': 'x'});
      final log = CallLog();
      final auth = FakeAuthRepository(userId: 'u-1', log: log);
      final profiles = FakeProfileRepository({'u-1': profile1});
      final app = await pumpCustomerApp(tester, auth: auth, profiles: profiles, store: store);
      expect(app.push.registered, isNotEmpty);
      await app.go('/profile');
      await tapKey(tester, 'profile-delete');
      expect(app.location, '/profile/delete');
      expect(find.textContaining('Cancelleremo profilo, punti, preferenze e dispositivi'), findsOneWidget);
      Future<bool> enabled() async =>
          tester.widget<FilledButton>(key('delete-confirm')).onPressed != null;
      expect(await enabled(), isFalse);
      for (final wrong in ['elimina', 'ELIMIN', 'ELIMINA ', ' ELIMINA', 'ELIMINAA']) {
        await tester.enterText(key('delete-word'), wrong);
        await tester.pump();
        expect(await enabled(), isFalse, reason: wrong);
      }
      await tester.enterText(key('delete-word'), 'ELIMINA');
      await tester.pump();
      expect(await enabled(), isTrue);
      log.entries.clear();
      await tapKey(tester, 'delete-confirm');
      expect(log.entries.take(3), ['unregister:tok-1', 'delete_my_account', 'signOut']);
      // dopo l'uscita il ciclo di vita prova (senza sessione, quindi senza effetto) a
      // annullare ancora: mai una nuova registrazione
      expect(log.entries.where((e) => e.startsWith('register:')), isEmpty);
      expect(app.location, '/');
      expect(find.text('Account eliminato'), findsOneWidget);
      for (final k in [cartStoreKey, checkoutMemoryKey, 'last_location_id', 'u-1-segreto']) {
        expect(store.values.containsKey(k), isFalse, reason: k);
      }
      expect(app.container.read(cartProvider).lines, isEmpty);
    });

    testWidgets('uscita fallita per la rete: dati locali puliti lo stesso', (tester) async {
      final store = MemoryKeyValueStoreWith({cartStoreKey: '{}'});
      final auth = FakeAuthRepository(userId: 'u-1')..signOutError = ClientException();
      final app = await pumpCustomerApp(tester, auth: auth, store: store);
      await app.go('/profile/delete');
      await tester.enterText(key('delete-word'), 'ELIMINA');
      await tester.pump();
      await tapKey(tester, 'delete-confirm');
      expect(store.values.containsKey(cartStoreKey), isFalse);
      expect(find.text('Account eliminato'), findsOneWidget);
    });

    for (final (code, text) in [
      ('open_orders', 'Hai un ordine in corso: potrai eliminare l\'account quando sarà concluso'),
      ('forbidden', 'Questo account si gestisce dal locale'),
      ('account_deletion_unavailable', 'Eliminazione non disponibile ora: riprova più tardi o contatta il locale'),
    ]) {
      testWidgets('errore $code: messaggio, nessuna uscita, token registrato di nuovo', (tester) async {
        final store = MemoryKeyValueStoreWith({cartStoreKey: '{}'});
        final profiles = FakeProfileRepository({'u-1': profile1})..deleteError = rpcError(code);
        final app = await pumpCustomerApp(tester, userId: 'u-1', profiles: profiles, store: store);
        await app.go('/profile/delete');
        await tester.enterText(key('delete-word'), 'ELIMINA');
        await tester.pump();
        final registered = app.push.registered.length;
        await tapKey(tester, 'delete-confirm');
        expect(find.text(text), findsOneWidget);
        expect(app.auth.log.entries, isNot(contains('signOut')));
        expect(app.location, '/profile/delete');
        expect(store.values.containsKey(cartStoreKey), isTrue);
        expect(app.push.registered.length, registered + 1, reason: 'il telefono torna a ricevere le notifiche');
      });
    }

    testWidgets('rete assente: messaggio generico di rete', (tester) async {
      final profiles = FakeProfileRepository({'u-1': profile1})..deleteError = ClientException();
      final app = await pumpCustomerApp(tester, userId: 'u-1', profiles: profiles);
      await app.go('/profile/delete');
      await tester.enterText(key('delete-word'), 'ELIMINA');
      await tester.pump();
      await tapKey(tester, 'delete-confirm');
      expect(find.text('Connessione assente: controlla internet e riprova'), findsOneWidget);
    });

    testWidgets('ospite: l\'indirizzo chiede l\'accesso', (tester) async {
      final app = await pumpCustomerApp(tester);
      await app.go('/profile/delete');
      expect(app.location, startsWith('/login'));
    });
  });

  test('exportBytes: JSON rientrato in UTF-8', () {
    final b = exportBytes({'a': 'è'});
    expect(b, isA<Uint8List>());
    expect(utf8.decode(b), '{\n  "a": "è"\n}');
  });
}
