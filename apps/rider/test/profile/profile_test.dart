import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider/auth/sign_out.dart';
import 'package:rider/core/app_info.dart';
import 'package:rider/deliveries/delivery_guard.dart';
import 'package:rider/deliveries/my_delivery_models.dart';
import 'package:rider/deliveries/deliveries_controllers.dart';
import 'package:rider/profile/battery_guide_page.dart';
import 'package:rider/profile/privacy_page.dart';
import 'package:rider/push/push_token_source.dart';
import 'package:rider/shift/shift_controller.dart';

import '../support/delivery_fakes.dart';
import '../support/fakes.dart';
import '../support/harness.dart';

Finder key(String k) => find.byKey(Key(k));

final _now = t0.add(const Duration(hours: 1));

Future<TestApp> _profile(
  WidgetTester t, {
  FakeDeliveriesRepository? deliveries,
  FakeShiftRepository? shift,
  FakeMessaging? messaging,
  FakePushTokenSource? tokens,
  String privacyEmail = '',
  double textScale = 1,
  String? userId = 'r-1',
}) async {
  final app = await pumpRiderApp(
    t,
    userId: userId,
    deliveries: deliveries,
    shift: shift,
    messaging: messaging,
    tokens: tokens,
    privacyEmail: privacyEmail,
    textScale: textScale,
    now: _now,
  );
  await app.go('/profile');
  return app;
}

void main() {
  group('contenuto del profilo', () {
    testWidgets('nome, email in SOLA lettura, versione dell\'app', (t) async {
      await _profile(t);
      expect(find.text('Luca Bianchi'), findsOneWidget);
      expect(find.text('luca@posta.it'), findsOneWidget);
      expect(
        find.byType(TextField),
        findsNothing,
        reason: 'l\'email non si modifica',
      );
      expect(find.byType(TextFormField), findsNothing);
      expect(find.text('Versione $appVersionName'), findsOneWidget);
    });

    test('la versione mostrata è quella di pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final v = RegExp(
        r'^version:\s*([0-9.]+)\+',
        multiLine: true,
      ).firstMatch(pubspec)!.group(1);
      expect(appVersionName, v);
    });

    testWidgets(
      'nessun «Scarica i miei dati» né «Elimina account»: solo «scrivi al locale»',
      (t) async {
        await _profile(t);
        expect(find.textContaining('Scarica'), findsNothing);
        expect(find.textContaining('Elimina'), findsNothing);
        expect(find.textContaining('Cancella il mio'), findsNothing);
        expect(
          find.textContaining('scrivi o parla con il locale'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'richiesta dati: «Scrivi al locale» solo se l\'email è configurata',
      (t) async {
        await _profile(t);
        expect(key('profile-write'), findsNothing);
      },
    );

    testWidgets(
      'richiesta dati: con l\'email configurata apre un mailto con oggetto codificato',
      (t) async {
        final app = await _profile(t, privacyEmail: 'privacy@misterd.it');
        await t.ensureVisible(key('profile-write'));
        await t.tap(key('profile-write'));
        await t.pumpAndSettle();
        expect(app.links.opened, hasLength(1));
        final uri = app.links.opened.single;
        expect(uri.scheme, 'mailto');
        expect(uri.path, 'privacy@misterd.it');
        expect(
          uri.toString(),
          contains('subject=Richiesta%20sui%20miei%20dati'),
        );
      },
    );

    test('privacyMailto: indirizzi non validi → nessun collegamento', () {
      for (final bad in [
        '',
        'senza-chiocciola',
        'a@b',
        'a b@c.it',
        'a@b.it\nBcc: x@y.it',
        'a@@b.it',
        'a@b.it,c@d.it',
      ]) {
        expect(privacyMailto(bad), isNull, reason: bad);
      }
      expect(privacyMailto(' ok@posta.it ')!.path, 'ok@posta.it');
    });
  });

  group('notifiche nel profilo', () {
    testWidgets('permesso dato: «Attive»', (t) async {
      await _profile(t, messaging: FakeMessaging());
      expect(find.text('Attive: sentirai le nuove consegne.'), findsOneWidget);
      expect(key('profile-notifications-settings'), findsNothing);
    });

    testWidgets('permesso negato: «Disattivate» e «Apri impostazioni»', (
      t,
    ) async {
      final tokens = FakePushTokenSource()..status = PushPermission.denied;
      final app = await _profile(t, messaging: FakeMessaging(), tokens: tokens);
      expect(
        find.textContaining('Disattivate: non sentirai le nuove consegne'),
        findsOneWidget,
      );
      await t.ensureVisible(key('profile-notifications-settings'));
      await t.tap(key('profile-notifications-settings'));
      await t.pump();
      expect(app.positions.appSettings, 1);
    });

    testWidgets(
      'permesso ancora da dare: «Attiva le notifiche» chiede il permesso',
      (t) async {
        final tokens = FakePushTokenSource()
          ..status = PushPermission.unknown
          ..requestResult = PushPermission.granted;
        await _profile(t, messaging: FakeMessaging(), tokens: tokens);
        await t.ensureVisible(key('profile-notifications-enable'));
        await t.tap(key('profile-notifications-enable'));
        await t.pumpAndSettle();
        expect(tokens.permissionRequests, 1);
        expect(
          find.text('Attive: sentirai le nuove consegne.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('senza Firebase nella build: lo dice, senza pulsanti', (
      t,
    ) async {
      await _profile(t);
      expect(
        find.textContaining('Non attive su questa installazione'),
        findsOneWidget,
      );
      expect(key('profile-notifications-settings'), findsNothing);
      expect(key('profile-notifications-enable'), findsNothing);
    });
  });

  group('informativa privacy e guida batteria', () {
    testWidgets(
      'informativa: cosa si condivide e quando (posizione solo durante la consegna)',
      (t) async {
        final app = await _profile(t);
        await t.ensureVisible(key('profile-privacy'));
        await t.tap(key('profile-privacy'));
        await t.pumpAndSettle();
        expect(app.location, '/profile/privacy');
        expect(find.text('Informativa privacy per i rider'), findsOneWidget);
        expect(
          find.textContaining('TESTO PROVVISORIO'),
          findsOneWidget,
          reason: 'segnaposto da confermare',
        );
        expect(
          find.textContaining(
            'Solo con il turno aperto e una consegna in corso',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Fuori dalle consegne l\'app non legge la tua posizione',
          ),
          findsOneWidget,
        );
        expect(find.text('Versione: $riderPrivacyVersion'), findsOneWidget);
        await t.tap(key('privacy-back'));
        await t.pumpAndSettle();
        expect(app.location, '/profile');
      },
    );

    test('il file dell\'informativa porta la versione del codice e nessuna mappa promessa', () {
      final parsed = parseRiderPrivacy(
        File(riderPrivacyAsset).readAsStringSync(),
      );
      expect(parsed.version, riderPrivacyVersion);
      final all = parsed.blocks.map((b) => b.text).join('\n').toLowerCase();
      expect(all, contains('solo con il turno aperto'));
      expect(all, contains('6 ore'));
      expect(all, contains('nome del cliente'));
      expect(all, contains('[['), reason: 'punti da completare ben visibili');
      expect(all, isNot(contains('sempre attiva')));
      expect(all, isNot(contains('in background')));
    });

    testWidgets(
      'l\'informativa è registrata come asset dell\'app e si carica',
      (t) async {
        final loaded = await t.runAsync(
          () => rootBundle.loadString(riderPrivacyAsset),
        );
        expect(loaded, File(riderPrivacyAsset).readAsStringSync());
      },
    );

    test('parseRiderPrivacy: titoli, punti elenco, paragrafi, righe vuote ignorate', () {
      final p = parseRiderPrivacy('versione: x-1\n\n# T\n## S\n- uno\npar\n');
      expect(p.version, 'x-1');
      expect(p.blocks.map((b) => b.kind), [
        PrivacyBlockKind.title,
        PrivacyBlockKind.heading,
        PrivacyBlockKind.bullet,
        PrivacyBlockKind.paragraph,
      ]);
    });

    testWidgets(
      'guida batteria in italiano semplice e «Apri le impostazioni dell\'app»',
      (t) async {
        final app = await _profile(t);
        await t.ensureVisible(key('profile-battery'));
        await t.tap(key('profile-battery'));
        await t.pumpAndSettle();
        expect(app.location, '/profile/battery');
        expect(find.textContaining('Nessuna limitazione'), findsOneWidget);
        expect(find.textContaining('Nuove consegne'), findsOneWidget);
        expect(batteryGuideSteps, hasLength(greaterThanOrEqualTo(6)));
        await t.ensureVisible(key('battery-open-settings'));
        await t.tap(key('battery-open-settings'));
        await t.pump();
        expect(app.positions.appSettings, 1);
        // L'app non chiede da sola di togliere il risparmio batteria (permesso vietato).
        final manifest = File('android/app/src/main/AndroidManifest.xml')
            .readAsStringSync();
        expect(
          manifest.contains('REQUEST_IGNORE_BATTERY_OPTIMIZATIONS'),
          isFalse,
        );
      },
    );

    testWidgets(
      'accessibilità del profilo e delle sue pagine: aree toccabili, etichette, contrasto, 200%',
      (t) async {
        final handle = t.ensureSemantics();
        await _profile(
          t,
          messaging: FakeMessaging(),
          privacyEmail: 'privacy@misterd.it',
        );
        await expectLater(t, meetsGuideline(androidTapTargetGuideline));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(t, meetsGuideline(textContrastGuideline));
        handle.dispose();
      },
    );

    testWidgets('profilo, informativa e guida al 200% senza tagli', (t) async {
      final app = await _profile(
        t,
        textScale: 2,
        privacyEmail: 'privacy@misterd.it',
      );
      expect(t.takeException(), isNull);
      await app.go('/profile/privacy');
      expect(t.takeException(), isNull);
      await app.go('/profile/battery');
      expect(t.takeException(), isNull);
    });
  });

  group('uscita bloccata con una consegna in corso', () {
    testWidgets(
      'consegna in corso (lettura dal server): «Esci» non esce, messaggio chiaro, nessun effetto',
      (t) async {
        final deliveries = FakeDeliveriesRepository();
        final app = await _profile(t, deliveries: deliveries);
        // La consegna c'è sul server ma l'app non l'ha ancora letta (profilo: nessuna schermata consegne).
        deliveries.mineList = [myDel('m1')];
        await tapSignOut(t);
        await t.pumpAndSettle();
        expect(find.text(exitBlockedByDeliveryMessage), findsOneWidget);
        expect(
          find.text(
            'Hai una consegna in corso: concludila o rilasciala prima di uscire',
          ),
          findsOneWidget,
        );
        expect(app.auth.userId, 'r-1', reason: 'ancora collegato');
        expect(app.auth.log.entries.where((e) => e == 'signOut'), isEmpty);
        expect(
          app.auth.log.entries.where((e) => e.startsWith('unregister')),
          isEmpty,
          reason: 'il token resta',
        );
        expect(app.push.rows['tok-1'], 'r-1');
        expect(app.location, '/profile');
      },
    );

    testWidgets(
      'anche con il turno aperto la consegna blocca prima di ogni domanda',
      (t) async {
        final deliveries = FakeDeliveriesRepository()..mineList = [myDel('m1')];
        final shift = FakeShiftRepository(shift: shiftAt(t0));
        final app = await _profile(t, deliveries: deliveries, shift: shift);
        await tapSignOut(t);
        await t.pumpAndSettle();
        expect(find.text(exitBlockedByDeliveryMessage), findsOneWidget);
        expect(
          key('exit-close-shift'),
          findsNothing,
          reason: 'nessun dialogo sul turno',
        );
        expect(shift.ends, 0);
        expect(app.auth.userId, 'r-1');
      },
    );

    testWidgets(
      'lettura fallita e nessuna consegna nota: non si può controllare → non si esce',
      (t) async {
        final deliveries = FakeDeliveriesRepository()
          ..mineError = FakeSocketException();
        final app = await _profile(t, deliveries: deliveries);
        await tapSignOut(t);
        await t.pumpAndSettle();
        expect(find.text(exitCannotCheckMessage), findsOneWidget);
        expect(app.auth.userId, 'r-1');
        expect(app.auth.log.entries.where((e) => e == 'signOut'), isEmpty);
      },
    );

    testWidgets('consegna conclusa o annullata (non in corso): si esce', (
      t,
    ) async {
      final deliveries = FakeDeliveriesRepository()
        ..mineList = [
          myDel('m1', status: DeliveryStatus.completato, paidWith: 'cash'),
          myDel('m2', status: DeliveryStatus.annullato),
        ];
      final app = await _profile(t, deliveries: deliveries);
      await tapSignOut(t);
      await t.pumpAndSettle();
      expect(app.auth.userId, isNull);
      expect(app.location, startsWith('/login'));
    });

    testWidgets('dopo aver concluso la consegna si può uscire', (t) async {
      final deliveries = FakeDeliveriesRepository()..mineList = [myDel('m1')];
      final app = await _profile(t, deliveries: deliveries);
      await tapSignOut(t);
      await t.pumpAndSettle();
      expect(app.auth.userId, 'r-1');
      deliveries.mineList = [
        myDel('m1', status: DeliveryStatus.completato, paidWith: 'pos'),
      ];
      await tapSignOut(t);
      await t.pumpAndSettle();
      expect(app.auth.userId, isNull);
    });

    testWidgets(
      'anche chi chiama l\'uscita senza passare dal profilo è bloccato (controllo nella funzione)',
      (t) async {
        final deliveries = FakeDeliveriesRepository()..mineList = [myDel('m1')];
        final app = await _profile(t, deliveries: deliveries);
        final result = await app.container.read(signOutProvider)();
        expect(result, SignOutResult.blockedByDelivery);
        expect(app.auth.userId, 'r-1');
      },
    );

    testWidgets(
      'un account che non è un rider esce sempre, senza chiamare le RPC dei rider',
      (t) async {
        final deliveries = FakeDeliveriesRepository()..mineList = [myDel('m1')];
        final app = await pumpRiderApp(
          t,
          userId: 'c-1',
          deliveries: deliveries,
          now: _now,
        );
        await t.tap(key('not-rider-signout'));
        await t.pumpAndSettle();
        expect(app.auth.userId, isNull);
        expect(deliveries.mineCalls, 0);
      },
    );
  });

  group('uscita con il turno aperto', () {
    testWidgets('«Annulla»: non esce e non tocca il turno', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _profile(t, shift: shift);
      await tapSignOut(t);
      await t.pumpAndSettle();
      expect(find.text('Il turno è ancora aperto'), findsOneWidget);
      await t.tap(key('exit-cancel'));
      await t.pumpAndSettle();
      expect(app.auth.userId, 'r-1');
      expect(shift.ends, 0);
    });

    testWidgets('«Esci lo stesso»: esce, il turno resta aperto', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0));
      final app = await _profile(t, shift: shift);
      await tapSignOut(t);
      await t.pumpAndSettle();
      await t.tap(key('exit-anyway'));
      await t.pumpAndSettle();
      expect(app.auth.userId, isNull);
      expect(shift.ends, 0);
    });

    testWidgets(
      '«Chiudi il turno ed esci»: chiude PRIMA di uscire, senza aprire il report',
      (t) async {
        final shift = FakeShiftRepository(shift: shiftAt(t0));
        final app = await _profile(t, shift: shift);
        await tapSignOut(t);
        await t.pumpAndSettle();
        await t.tap(key('exit-close-shift'));
        await t.pumpAndSettle();
        expect(shift.ends, 1);
        expect(app.auth.userId, isNull);
        expect(app.location, startsWith('/login'));
        expect(app.location, isNot(contains('report')));
      },
    );

    testWidgets('chiusura del turno fallita: non esce e spiega', (t) async {
      final shift = FakeShiftRepository(shift: shiftAt(t0))
        ..endError = rpcError('delivery_in_progress');
      final app = await _profile(t, shift: shift);
      await tapSignOut(t);
      await t.pumpAndSettle();
      await t.tap(key('exit-close-shift'));
      await t.pumpAndSettle();
      expect(app.auth.userId, 'r-1');
      expect(find.byKey(const Key('profile-error')), findsOneWidget);
    });

    testWidgets('turno chiuso: nessuna domanda sul turno', (t) async {
      final app = await _profile(t);
      await tapSignOut(t);
      await t.pumpAndSettle();
      expect(key('exit-close-shift'), findsNothing);
      expect(app.auth.userId, isNull);
    });
  });

  group('chiusura del turno con una consegna in corso', () {
    testWidgets(
      '«Chiudi il turno» con una consegna in corso: messaggio, nessuna conferma, nessuna chiamata',
      (t) async {
        final deliveries = FakeDeliveriesRepository()..mineList = [myDel('m1')];
        final shift = FakeShiftRepository(shift: shiftAt(t0));
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          deliveries: deliveries,
          shift: shift,
          now: _now,
        );
        await app.go('/shift');
        await t.tap(key('shift-end'));
        await t.pumpAndSettle();
        expect(find.text(shiftEndBlockedByDeliveryMessage), findsOneWidget);
        expect(find.text('Chiudere il turno?'), findsNothing);
        expect(shift.ends, 0);
        expect(find.text('Turno aperto'), findsOneWidget);
      },
    );

    testWidgets(
      'anche se la conferma era già aperta: end() ricontrolla e non chiama il server',
      (t) async {
        final deliveries = FakeDeliveriesRepository();
        final shift = FakeShiftRepository(shift: shiftAt(t0));
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          deliveries: deliveries,
          shift: shift,
          now: _now,
        );
        await app.go('/shift');
        await t.tap(key('shift-end'));
        await t.pumpAndSettle();
        expect(find.text('Chiudere il turno?'), findsOneWidget);
        deliveries.mineList = [
          myDel('m1'),
        ]; // nel frattempo il rider prende una consegna
        await t.tap(key('shift-end-confirm'));
        await t.pumpAndSettle();
        expect(shift.ends, 0);
        expect(find.text(shiftEndBlockedByDeliveryMessage), findsOneWidget);
        expect(app.container.read(shiftControllerProvider).isOpen, isTrue);
      },
    );
  });

  group('dati locali dopo l\'uscita', () {
    testWidgets(
      'niente nomi di clienti in memoria né sul telefono dopo l\'uscita',
      (t) async {
        final deliveries = FakeDeliveriesRepository()
          ..mineList = [
            myDel(
              'm1',
              status: DeliveryStatus.completato,
              name: 'Mario Rossi',
              paidWith: 'cash',
            ),
          ]
          ..availableList = [avail('a1', name: 'Giulia Bianchi')];
        final shift = FakeShiftRepository(shift: shiftAt(t0));
        final app = await pumpRiderApp(
          t,
          userId: 'r-1',
          deliveries: deliveries,
          shift: shift,
          now: _now,
        );
        await app.go('/deliveries');
        expect(
          app.container.read(mineControllerProvider).items.single.customerName,
          'Mario Rossi',
        );
        expect(
          app.container
              .read(availableControllerProvider)
              .items
              .single
              .customerName,
          'Giulia Bianchi',
        );
        // il report di un turno è stato aperto
        await app.go('/shift/report/sh-1');
        expect(find.text('Mario Rossi'), findsOneWidget);
        expect(app.container.read(mineControllerProvider).items, isNotEmpty);

        await app.go('/profile');
        await tapSignOut(t);
        await t.pumpAndSettle();
        await t.tap(key('exit-anyway'));
        await t.pumpAndSettle();
        expect(app.auth.userId, isNull);

        // In memoria: consegne, elenco libere, turno, report e «prossima» azzerati.
        expect(app.container.read(mineControllerProvider).items, isEmpty);
        expect(app.container.read(mineControllerProvider).loaded, isFalse);
        expect(app.container.read(availableControllerProvider).items, isEmpty);
        expect(app.container.read(shiftControllerProvider).shift, isNull);
        // Sul telefono: nessun nome, indirizzo o telefono dei clienti.
        final stored = app.store.values.entries
            .map((e) => '${e.key}=${e.value}')
            .join('\n');
        for (final secret in [
          'Mario',
          'Rossi',
          'Giulia',
          'Via Roma',
          '333',
          'Citofono',
        ]) {
          expect(stored, isNot(contains(secret)), reason: secret);
        }
        // E sulla schermata di accesso non c'è traccia dei nomi.
        expect(find.textContaining('Mario'), findsNothing);
      },
    );

    testWidgets(
      'l\'archivio del telefono contiene solo prese visione (versione, nessun dato personale)',
      (t) async {
        final app = await pumpRiderApp(t, userId: 'r-1', now: _now);
        await app.go('/profile');
        for (final e in app.store.values.entries) {
          expect(
            e.key,
            anyOf(
              startsWith('location_notice_ack:'),
              startsWith('notification_prompt'),
              startsWith('rider_privacy'),
            ),
          );
        }
      },
    );
  });
}
