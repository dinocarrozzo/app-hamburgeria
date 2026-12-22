import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/push/notification_router.dart';
import 'package:admin/push/push_registrar.dart';
import 'package:admin/push/push_token_source.dart';
import 'package:admin/shell/admin_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';

class _Counter extends StatefulWidget {
  const _Counter(this.name);
  final String name;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  static final Map<String, int> inits = {};
  @override
  void initState() {
    super.initState();
    inits[widget.name] = (inits[widget.name] ?? 0) + 1;
  }

  @override
  Widget build(BuildContext context) => Text('pagina-${widget.name}');
}

Future<void> pumpShell(
  WidgetTester tester, {
  Profile profile = staffProfile,
  Map<AdminSection, WidgetBuilder> pages = const {},
  FakeAuthRepository? repo,
  FakePushBackend? backend,
  FakePushTokenSource? source,
  void Function(String)? registrarLog,
  Duration? timeout,
}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo ?? FakeAuthRepository()),
      pushBackendProvider.overrideWithValue(backend ?? FakePushBackend()),
      if (source != null) pushTokenSourceProvider.overrideWithValue(source),
      if (timeout != null) pushTimeoutProvider.overrideWithValue(timeout),
      if (registrarLog != null)
        pushRegistrarProvider.overrideWith((ref) {
          final r = PushRegistrar(
            backend: ref.watch(pushBackendProvider),
            source: ref.watch(pushTokenSourceProvider),
            timeout: ref.watch(pushTimeoutProvider),
            log: registrarLog,
          );
          ref.onDispose(r.dispose);
          return r;
        }),
    ],
    child: MaterialApp(home: AdminShell(profile: profile, pages: pages)),
  ));
  await tester.pump();
}

void main() {
  test('sectionsForRole: rider e cliente non vedono nulla oltre a Ordini', () {
    expect(sectionsForRole(AppRole.rider), [AdminSection.orders]);
    expect(sectionsForRole(AppRole.customer), [AdminSection.orders]);
    expect(sectionsForRole(AppRole.staff), isNot(contains(AdminSection.promotions)));
    expect(sectionsForRole(AppRole.staff), isNot(contains(AdminSection.customers)));
    expect(sectionsForRole(AppRole.admin), AdminSection.values);
  });

  setUp(() => _CounterState.inits.clear());

  testWidgets('mostra la pagina registrata e l\'etichetta del ruolo', (tester) async {
    await pumpShell(tester, pages: {AdminSection.orders: (_) => const Text('PAGINA ORDINI')});
    expect(find.text('PAGINA ORDINI'), findsOneWidget);
    expect(find.text('Staff'), findsOneWidget);
    await pumpShell(tester, profile: adminProfile);
    expect(find.text('Amministratore'), findsOneWidget);
  });

  testWidgets('staff: nessuna voce "Fedeltà" né "Novità", nemmeno con le pagine registrate', (tester) async {
    await pumpShell(tester, profile: staffProfile, pages: {
      AdminSection.orders: (_) => const Text('PAGINA ORDINI'),
      AdminSection.loyalty: (_) => const Text('PAGINA FEDELTA'),
      AdminSection.news: (_) => const Text('PAGINA NOVITA'),
    });
    expect(find.text('Fedeltà'), findsNothing);
    expect(find.text('Novità'), findsNothing);
    expect(find.text('Ordini'), findsOneWidget);
    expect(find.text('Menu'), findsOneWidget);
    expect(find.text('PAGINA FEDELTA', skipOffstage: false), findsNothing);
    expect(find.text('PAGINA NOVITA', skipOffstage: false), findsNothing);
  });

  testWidgets('admin: vede Fedeltà e Novità e le apre', (tester) async {
    await pumpShell(tester, profile: adminProfile, pages: {
      AdminSection.loyalty: (_) => const Text('PAGINA FEDELTA'),
      AdminSection.news: (_) => const Text('PAGINA NOVITA'),
    });
    await tester.tap(find.text('Fedeltà'));
    await tester.pump();
    expect(find.text('PAGINA FEDELTA'), findsOneWidget);
    await tester.tap(find.text('Novità'));
    await tester.pump();
    expect(find.text('PAGINA NOVITA'), findsOneWidget);
  });

  testWidgets('staff: vede Rider e Mappa (della sua sede) ma non Promozioni', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpShell(tester, profile: staffProfile, pages: {
      AdminSection.promotions: (_) => const Text('PAGINA PROMO'),
      AdminSection.riders: (_) => const Text('PAGINA RIDER'),
      AdminSection.map: (_) => const Text('PAGINA MAPPA'),
    });
    expect(find.text('Promozioni'), findsNothing);
    expect(find.text('PAGINA PROMO', skipOffstage: false), findsNothing);
    expect(
        [for (final d in tester.widget<NavigationRail>(find.byType(NavigationRail)).destinations) (d.label as Text).data],
        ['Ordini', 'Menu', 'Rider', 'Mappa']);
    await tester.tap(find.text('Rider'));
    await tester.pump();
    expect(find.text('PAGINA RIDER'), findsOneWidget);
    await tester.tap(find.text('Mappa'));
    await tester.pump();
    expect(find.text('PAGINA MAPPA'), findsOneWidget);
  });

  testWidgets('admin: tutte le sezioni, Promozioni compresa', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpShell(tester, profile: adminProfile, pages: {
      AdminSection.promotions: (_) => const Text('PAGINA PROMO'),
    });
    expect(
        [for (final d in tester.widget<NavigationRail>(find.byType(NavigationRail)).destinations) (d.label as Text).data],
        ['Ordini', 'Menu', 'Fedeltà', 'Novità', 'Promozioni', 'Clienti', 'Rider', 'Zone', 'Mappa']);
    await tester.tap(find.text('Promozioni'));
    await tester.pump();
    expect(find.text('PAGINA PROMO'), findsOneWidget);
  });

  testWidgets('schermo basso: il menu laterale scorre invece di traboccare', (tester) async {
    tester.view.physicalSize = const Size(1000, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpShell(tester, profile: adminProfile);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('Mappa'), 50,
        scrollable: find.descendant(of: find.byKey(const ValueKey('shell-rail')), matching: find.byType(Scrollable)));
    await tester.tap(find.text('Mappa'));
    await tester.pump();
    expect(tester.widget<NavigationRail>(find.byType(NavigationRail)).selectedIndex, 8);
  });

  testWidgets('Zone di consegna: solo admin (le policy di 0021 scrivono solo l\'admin)', (tester) async {
    expect(sectionsForRole(AppRole.admin), contains(AdminSection.zones));
    for (final r in [AppRole.staff, AppRole.rider, AppRole.customer]) {
      expect(sectionsForRole(r), isNot(contains(AdminSection.zones)), reason: r.name);
    }
  });

  testWidgets('sezione senza pagina: "In arrivo"', (tester) async {
    await pumpShell(tester);
    expect(find.text('In arrivo'), findsOneWidget);
  });

  testWidgets('sezioni visitate restano montate, le altre non sono costruite', (tester) async {
    await pumpShell(tester, pages: {
      AdminSection.orders: (_) => const _Counter('ordini'),
      AdminSection.menu: (_) => const _Counter('menu'),
    });
    expect(_CounterState.inits, {'ordini': 1});
    await tester.tap(find.text('Menu'));
    await tester.pump();
    expect(_CounterState.inits, {'ordini': 1, 'menu': 1});
    // Ordini resta montata (fuori schermo) quando si è in Menu.
    expect(find.text('pagina-ordini', skipOffstage: false), findsOneWidget);
    expect(find.text('pagina-ordini'), findsNothing);
    await tester.tap(find.text('Ordini'));
    await tester.pump();
    expect(_CounterState.inits, {'ordini': 1, 'menu': 1});
    expect(find.text('pagina-ordini'), findsOneWidget);
  });

  testWidgets('richiesta "apri ordine" da notifica: torna alla sezione Ordini', (tester) async {
    await pumpShell(tester, pages: {
      AdminSection.orders: (_) => const _Counter('ordini'),
      AdminSection.menu: (_) => const _Counter('menu'),
    });
    await tester.tap(find.text('Menu'));
    await tester.pump();
    expect(find.text('pagina-ordini'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(AdminShell)));
    container.read(notificationRouterProvider).openOrder('o-1');
    await tester.pump();
    expect(find.text('pagina-ordini'), findsOneWidget);
    expect(_CounterState.inits, {'ordini': 1, 'menu': 1});
  });

  Future<PushRegistrar> startedRegistrar(WidgetTester tester) async {
    final container = ProviderScope.containerOf(tester.element(find.byType(AdminShell)));
    final registrar = container.read(pushRegistrarProvider);
    unawaited(registrar.start(staffProfile));
    await tester.pump();
    await tester.pump();
    return registrar;
  }

  testWidgets('logout: unregister PRIMA di signOut', (tester) async {
    final log = CallLog();
    final repo = FakeAuthRepository(log: log);
    final backend = FakePushBackend(log: log);
    final gate = Completer<void>();
    backend.unregisterGate = gate;
    await pumpShell(tester,
        repo: repo, backend: backend, source: FakePushTokenSource(token: 'tok-1'));
    await startedRegistrar(tester);
    expect(backend.registered, hasLength(1));
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    // unregister ancora in corso: signOut non deve essere partito.
    expect(log.entries, ['register:tok-1', 'unregister:tok-1']);
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(log.entries, ['register:tok-1', 'unregister:tok-1', 'signOut']);
    expect(backend.unregistered, ['tok-1']);
  });

  testWidgets('logout: unregister che non termina mai -> signOut dopo il timeout',
      (tester) async {
    final log = CallLog();
    final repo = FakeAuthRepository(log: log);
    final backend = FakePushBackend(log: log)..unregisterGate = Completer<void>();
    final logs = <String>[];
    await pumpShell(tester,
        repo: repo,
        backend: backend,
        source: FakePushTokenSource(token: 'tok-1'),
        registrarLog: logs.add,
        timeout: const Duration(seconds: 2));
    await startedRegistrar(tester);
    await tester.tap(find.text('Esci'));
    await tester.pump(const Duration(seconds: 1));
    expect(log.entries.contains('signOut'), isFalse);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(log.entries.last, 'signOut');
    expect(logs, isNotEmpty);
    expect(logs.join(), isNot(contains('tok-1')));
  });

  testWidgets('logout: errore di unregister -> signOut, con log senza token', (tester) async {
    final log = CallLog();
    final repo = FakeAuthRepository(log: log);
    final backend = FakePushBackend(log: log)..unregisterError = Exception('rete tok-1');
    final logs = <String>[];
    await pumpShell(tester,
        repo: repo,
        backend: backend,
        source: FakePushTokenSource(token: 'tok-1'),
        registrarLog: logs.add);
    await startedRegistrar(tester);
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    expect(log.entries, ['register:tok-1', 'unregister:tok-1', 'signOut']);
    expect(logs, isNotEmpty);
    expect(logs.join(), isNot(contains('tok-1')));
  });

  testWidgets('logout: signOut che fallisce non lancia e "Esci" resta utilizzabile',
      (tester) async {
    final repo = FakeAuthRepository()..signOutError = Exception('rete');
    final printed = captureDebugPrint();
    await pumpShell(tester, repo: repo);
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(printed, ['Uscita non riuscita (_Exception)']);
    final button = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Esci'));
    expect(button.onPressed, isNotNull);
  });

  testWidgets('signOut fallisce dopo unregister: la registrazione push riparte', (tester) async {
    final log = CallLog();
    final repo = FakeAuthRepository(log: log, userId: 'u-staff')
      ..signOutError = Exception('rete');
    final backend = FakePushBackend(log: log, sessionUser: () => repo.currentUserId);
    captureDebugPrint();
    await pumpShell(tester,
        repo: repo, backend: backend, source: FakePushTokenSource(token: 'tok-1'));
    await startedRegistrar(tester);
    expect(backend.rows, {'tok-1': 'u-staff'});
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(log.entries,
        ['register:tok-1', 'unregister:tok-1', 'signOut', 'register:tok-1']);
    expect(backend.rows, {'tok-1': 'u-staff'});
  });
}
