import 'package:customer/profile/profile_page.dart';
import 'dart:async';

import 'package:customer/profile/profile_repository.dart';
import 'package:customer/push/push_token_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/harness.dart';
import '../support/orders_fakes.dart';
import '../support/tracking_fakes.dart';

/// Profilo e uscita che restano in attesa finché il test non li libera.
class _SlowProfiles extends FakeProfileRepository {
  _SlowProfiles() : super({'u-1': profile1});

  final loadGate = Completer<void>();
  final exportGate = Completer<void>();

  @override
  Future<CustomerProfile> load(String userId) async {
    await loadGate.future;
    return super.load(userId);
  }

  @override
  Future<Map<String, dynamic>> exportData() async {
    await exportGate.future;
    return super.exportData();
  }
}

class _SlowSignOut extends FakeAuthRepository {
  _SlowSignOut() : super(userId: 'u-1');

  final gate = Completer<void>();

  @override
  Future<void> signOut() async {
    await gate.future;
    return super.signOut();
  }
}

Finder spinner(String label) =>
    find.byWidgetPredicate((w) => w is CircularProgressIndicator && w.semanticsLabel == label);

/// Accessibilità delle schermate del Blocco E (piano §1): tracciamento (riquadro testuale, senza mappa),
/// pagina delle notifiche, scelta delle promozioni, profilo, modifica ed eliminazione;
/// aree toccabili, etichette, contrasto, testo al 200% senza errori.
void main() {
  Future<TestApp> open(WidgetTester t, String path, {double textScale = 1}) async {
    final orders = FakeOrdersRepository()..rows = [orderRow(status: 'in_consegna')];
    final tracking = FakeTrackingRepository()..row = trackingRow(rider: riderRow());
    final tokens = FakePushTokenSource()..status = PushPermission.denied;
    final app = await pumpCustomerApp(t,
        userId: 'u-1', orders: orders, tracking: tracking, tokens: tokens, textScale: textScale);
    if (path == 'consent') {
      await app.go('/profile');
      final tile = find.byKey(const Key('consent-open'));
      await t.scrollUntilVisible(tile, 200,
          scrollable: find.descendant(of: find.byType(ProfilePage), matching: find.byType(Scrollable)).first);
      await t.ensureVisible(tile);
      await t.pumpAndSettle();
      await t.tap(tile);
      await t.pumpAndSettle();
    } else {
      await app.go(path);
    }
    return app;
  }

  final cases = <String>[
    '/orders/$order1Id',
    '/notifications',
    '/notification-status',
    '/profile',
    '/profile/edit',
    '/profile/delete',
    '/privacy/marketing',
    'consent',
  ];
  for (final path in cases) {
    final name = path;
    testWidgets('$name: aree toccabili, etichette e contrasto', (t) async {
      final handle = t.ensureSemantics();
      await open(t, path);
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(iOSTapTargetGuideline));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('$name: testo al 200% senza tagli', (t) async {
      await open(t, path, textScale: 2);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('tracciamento: lo stato del rider è annunciato (live region)', (t) async {
    final handle = t.ensureSemantics();
    await open(t, '/orders/$order1Id');
    final node = t.getSemantics(find.byKey(const Key('tracking-title')));
    expect(node.flagsCollection.isLiveRegion, isTrue);
    handle.dispose();
  });

  testWidgets('profilo: gli indicatori di caricamento hanno un\'etichetta per i lettori di schermo (mn-6)', (t) async {
    final profiles = _SlowProfiles();
    final auth = _SlowSignOut();
    final app = await pumpCustomerApp(t, auth: auth, profiles: profiles);
    app.router.go('/profile');
    // l'indicatore gira: niente pumpAndSettle finché è visibile
    await t.pump(const Duration(milliseconds: 500));
    expect(spinner('Caricamento del profilo'), findsOneWidget);
    profiles.loadGate.complete();
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('profile-export')));
    await t.tap(find.byKey(const Key('profile-export')));
    await t.pump();
    expect(spinner('Preparo i tuoi dati'), findsOneWidget);
    profiles.exportGate.complete();
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('profile-signout')));
    await t.tap(find.byKey(const Key('profile-signout')));
    await t.pump();
    expect(spinner('Uscita in corso'), findsOneWidget);
    auth.gate.complete();
    await t.pumpAndSettle();
  });
}
