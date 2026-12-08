import 'dart:async';

import 'package:admin/auth/role_provider.dart';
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
}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo ?? FakeAuthRepository()),
      pushBackendProvider.overrideWithValue(backend ?? FakePushBackend()),
      if (source != null) pushTokenSourceProvider.overrideWithValue(source),
    ],
    child: MaterialApp(home: AdminShell(profile: profile, pages: pages)),
  ));
  await tester.pump();
}

void main() {
  setUp(() => _CounterState.inits.clear());

  testWidgets('mostra la pagina registrata e l\'etichetta del ruolo', (tester) async {
    await pumpShell(tester, pages: {AdminSection.orders: (_) => const Text('PAGINA ORDINI')});
    expect(find.text('PAGINA ORDINI'), findsOneWidget);
    expect(find.text('Staff'), findsOneWidget);
    await pumpShell(tester, profile: adminProfile);
    expect(find.text('Amministratore'), findsOneWidget);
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

  testWidgets('logout: unregister PRIMA di signOut', (tester) async {
    final log = CallLog();
    final repo = FakeAuthRepository(log: log);
    final backend = FakePushBackend(log: log);
    final source = FakePushTokenSource(token: 'tok-1');
    final gate = Completer<void>();
    backend.unregisterGate = gate;
    await pumpShell(tester, repo: repo, backend: backend, source: source);
    await tester.pump();
    expect(backend.registered, hasLength(1));
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    // unregister ancora in corso: signOut non deve essere partito.
    expect(log.entries, ['unregister']);
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(log.entries, ['unregister', 'signOut']);
    expect(backend.unregistered, ['tok-1']);
  });

  testWidgets('logout: un errore di unregister non impedisce signOut', (tester) async {
    final log = CallLog();
    final repo = FakeAuthRepository(log: log);
    final backend = FakePushBackend(log: log)..unregisterError = Exception('rete');
    final source = FakePushTokenSource(token: 'tok-1');
    final logs = <String>[];
    final old = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
    addTearDown(() => debugPrint = old);
    await pumpShell(tester, repo: repo, backend: backend, source: source);
    await tester.pump();
    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.pump();
    expect(log.entries, ['unregister', 'signOut']);
    expect(logs.join(), isNot(contains('tok-1')));
  });

  testWidgets('avvia la registrazione push per il profilo mostrato', (tester) async {
    final backend = FakePushBackend();
    await pumpShell(tester,
        backend: backend, source: FakePushTokenSource(token: 'tok-s'));
    await tester.pump();
    expect(backend.registered.single.app, 'staff');
    expect(backend.registered.single.token, 'tok-s');
  });
}

