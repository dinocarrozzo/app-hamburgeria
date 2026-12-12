import 'dart:typed_data';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/core/external_actions.dart';
import 'package:admin/core/live_feed.dart';
import 'package:admin/map/deliveries_map_page.dart';
import 'package:admin/map/map_config.dart';
import 'package:admin/orders/order_format.dart' show clockProvider;
import 'package:admin/riders/rider_models.dart';
import 'package:admin/riders/riders_repository.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../riders/riders_fakes.dart';
import '../support/fakes.dart';

/// PNG 1×1 trasparente: tessere finte, nessuna rete nei test.
final _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class FakeTileProvider extends TileProvider {
  FakeTileProvider({this.broken = false});

  /// Tessere che non si caricano (chiave errata o scaduta).
  final bool broken;
  final List<TileCoordinates> requested = [];

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    requested.add(coordinates);
    return MemoryImage(broken ? Uint8List.fromList([0, 1, 2, 3]) : _png);
  }
}

const validUrl = 'https://tiles.example.com/{z}/{x}/{y}.png?key=abc';

Future<(FakeRidersRepository, FakeLinkOpener)> pumpMap(WidgetTester tester,
    {Profile profile = staffProfile,
    FakeRidersRepository? repo,
    String tileUrl = validUrl,
    String attribution = '',
    FakeTileProvider? tiles,
    ValueNotifier<bool>? visible}) async {
  final r = repo ?? FakeRidersRepository();
  final opener = FakeLinkOpener();
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      ridersRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
      clockProvider.overrideWithValue(() => fixedNow),
      linkOpenerProvider.overrideWithValue(opener),
      mapTileConfigProvider.overrideWithValue(parseMapTileConfig(tileUrl, attribution)),
      mapTileProviderProvider.overrideWithValue(tiles ?? FakeTileProvider()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: visible == null
            ? const DeliveriesMapPage()
            : ValueListenableBuilder<bool>(
                valueListenable: visible,
                builder: (_, v, _) => IndexedStack(index: v ? 0 : 1, children: const [DeliveriesMapPage(), SizedBox()]),
              ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return (r, opener);
}

RiderPosition pos(double lat, double lng, DateTime at) => RiderPosition(lat: lat, lng: lng, recordedAt: at);

void main() {
  group('parseMapTileConfig', () {
    test('valida: https con {z} {x} {y}', () {
      final c = parseMapTileConfig(' $validUrl ', ' © MapTiler ');
      expect((c.urlTemplate, c.providerAttribution, c.problem), (validUrl, '© MapTiler', null));
    });
    test('mancante -> nessuna mappa (mai il server pubblico OSM come predefinito)', () {
      expect(parseMapTileConfig('', '').problem, MapConfigProblem.missing);
      expect(parseMapTileConfig('', '').urlTemplate, isNull);
    });
    test('non valida: http, segnaposto mancanti', () {
      expect(parseMapTileConfig('http://t.example.com/{z}/{x}/{y}.png', '').problem, MapConfigProblem.invalid);
      expect(parseMapTileConfig('https://t.example.com/{z}/{x}.png', '').problem, MapConfigProblem.invalid);
    });
    test('server pubblico di OpenStreetMap rifiutato (uso commerciale)', () {
      for (final u in [
        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
        'https://a.TILE.OpenStreetMap.org/{z}/{x}/{y}.png',
        'https://tile.openstreetmap.org./{z}/{x}/{y}.png',
        'https://tile.openstreetmap.org:443/{z}/{x}/{y}.png',
        'https://tile.osm.org/{z}/{x}/{y}.png',
        'https://osm.org/{z}/{x}/{y}.png',
        'https://osm.org./{z}/{x}/{y}.png',
        'https://tile.osm.org.:443/{z}/{x}/{y}.png',
        'https://tile.openstreetmap.de/{z}/{x}/{y}.png',
        'https://{s}.tile.openstreetmap.fr/osmfr/{z}/{x}/{y}.png',
      ]) {
        expect(parseMapTileConfig(u, '').problem, MapConfigProblem.publicOsm, reason: u);
      }
    });
    test('autorità ambigue rifiutate: credenziali, caratteri codificati, host vuoto', () {
      for (final u in [
        'https://x@tile.openstreetmap.org/{z}/{x}/{y}.png',
        'https://user:pw@tiles.example.com/{z}/{x}/{y}.png',
        'https://tile%2eopenstreetmap.org/{z}/{x}/{y}.png',
        'https://:443/{z}/{x}/{y}.png',
        'https://./{z}/{x}/{y}.png',
      ]) {
        expect(parseMapTileConfig(u, '').problem, MapConfigProblem.invalid, reason: u);
      }
    });
    test('fornitori legittimi accettati (anche con {s}, porta e punto finale)', () {
      for (final u in [
        'https://api.maptiler.com/maps/streets/{z}/{x}/{y}.png?key=abc',
        'https://{s}.tiles.example.com:8443/{z}/{x}/{y}.png',
        'https://tiles.example.com./{z}/{x}/{y}.png',
        'https://openstreetmapper.example.com/{z}/{x}/{y}.png',
      ]) {
        expect(parseMapTileConfig(u, '').problem, isNull, reason: u);
      }
    });
  });

  group('tessere e attribuzione', () {
    testWidgets('tessere che non si caricano: avviso comprensibile, l\'elenco resta', (tester) async {
      final repo = FakeRidersRepository(deliveries: [delivery('o1', lat: 40.3, lng: 18.1)]);
      await tester.runAsync(() async {
        await pumpMap(tester, repo: repo, tiles: FakeTileProvider(broken: true));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump();
      expect(key('tiles-error'), findsOneWidget);
      expect(find.textContaining('La mappa non si carica'), findsOneWidget);
      expect(key('map-delivery-o1'), findsOneWidget);
    });

    testWidgets('tessere caricate: nessun avviso', (tester) async {
      final repo = FakeRidersRepository(deliveries: [delivery('o1', lat: 40.3, lng: 18.1)]);
      await tester.runAsync(() async {
        await pumpMap(tester, repo: repo);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      expect(key('tiles-error'), findsNothing);
    });

    testWidgets('attribuzione: è un link per le tecnologie assistive', (tester) async {
      final handle = tester.ensureSemantics();
      final repo = FakeRidersRepository(deliveries: [delivery('o1', lat: 40.3, lng: 18.1)]);
      final (_, opener) = await pumpMap(tester, repo: repo);
      expect(tester.getSemantics(key('map-attribution-link')), isSemantics(isLink: true, hasTapAction: true));
      await tester.tap(key('map-attribution-link'));
      await tester.pump();
      expect(opener.opened.single.toString(), 'https://www.openstreetmap.org/copyright');
      handle.dispose();
    });
  });

  group('accesso', () {
    for (final p in [customerProfile, riderProfile]) {
      testWidgets('profilo ${p.role.name}: "Non autorizzato"', (tester) async {
        final (repo, _) = await pumpMap(tester, profile: p);
        expect(find.text('Non autorizzato'), findsOneWidget);
        expect(repo.overviewCalls, 0);
      });
    }
  });

  group('senza fornitore di tessere', () {
    testWidgets('avviso comprensibile, nessuna mappa, elenco con Google Maps', (tester) async {
      final repo = FakeRidersRepository(
          shifts: [shift('s1')], deliveries: [delivery('o1', lat: 40.3, lng: 18.12)], names: {'r1': 'Luca'});
      final tiles = FakeTileProvider();
      final (_, opener) = await pumpMap(tester, repo: repo, tileUrl: '', tiles: tiles);
      expect(find.byType(FlutterMap), findsNothing);
      expect(tiles.requested, isEmpty);
      expect(find.textContaining('La mappa non è configurata'), findsOneWidget);
      expect(find.textContaining('MAP_TILE_URL'), findsNothing, reason: 'nessun dettaglio tecnico per lo staff');
      await tester.tap(key('gmaps-dest-o1'));
      await tester.pump();
      expect(opener.opened.single.toString(), 'https://www.google.com/maps/search/?api=1&query=40.3%2C18.12');
    });

    testWidgets('URL del server pubblico OSM: stesso ripiego, avviso specifico', (tester) async {
      await pumpMap(tester, tileUrl: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png');
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.textContaining('La mappa non è configurata'), findsOneWidget);
    });
  });

  group('con la mappa', () {
    testWidgets('marker di destinazione e del rider, attribuzione OpenStreetMap visibile', (tester) async {
      final repo = FakeRidersRepository(deliveries: [
        delivery('o1', lat: 40.30, lng: 18.12, position: pos(40.31, 18.13, fixedNow.subtract(const Duration(seconds: 30)))),
        delivery('o2', name: 'Anna'),
      ]);
      final tiles = FakeTileProvider();
      await pumpMap(tester, repo: repo, attribution: '© MapTiler', tiles: tiles);
      expect(find.byType(FlutterMap), findsOneWidget);
      expect(tiles.requested, isNotEmpty);
      expect(key('dest-o1'), findsOneWidget);
      expect(key('rider-o1'), findsOneWidget);
      expect(key('dest-o2'), findsNothing);
      expect(find.textContaining('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.textContaining('© MapTiler'), findsOneWidget);
      expect(find.text('Consegne in corso'), findsOneWidget);
      expect(find.textContaining('Anna'), findsOneWidget);
    });

    testWidgets('posizione del rider aggiornata o vecchia; senza posizione', (tester) async {
      final repo = FakeRidersRepository(deliveries: [
        delivery('o1', position: pos(40.31, 18.13, fixedNow.subtract(const Duration(seconds: 30)))),
        delivery('o2', name: 'Anna', position: pos(40.31, 18.13, fixedNow.subtract(const Duration(minutes: 7)))),
        delivery('o3', name: 'Pia'),
      ]);
      await pumpMap(tester, repo: repo);
      expect(find.descendant(of: key('map-delivery-o1'), matching: find.textContaining('aggiornata alle 19:59')),
          findsOneWidget);
      expect(find.descendant(of: key('map-delivery-o2'), matching: find.textContaining('non aggiornata da 7 min')),
          findsOneWidget);
      expect(find.descendant(of: key('map-delivery-o3'), matching: find.textContaining('Posizione del rider non disponibile')),
          findsOneWidget);
    });

    testWidgets('collegamenti: destinazione per indirizzo se mancano le coordinate; posizione del rider', (tester) async {
      final repo = FakeRidersRepository(deliveries: [
        delivery('o1', address: 'Via Roma 1, Lequile', position: pos(40.31, 18.13, fixedNow)),
      ]);
      final (_, opener) = await pumpMap(tester, repo: repo);
      await tester.tap(key('gmaps-dest-o1'));
      await tester.tap(key('gmaps-rider-o1'));
      await tester.pump();
      expect(opener.opened.map((u) => u.queryParameters['query']), ['Via Roma 1, Lequile', '40.31,18.13']);
    });

    testWidgets('posizione nuova (Realtime su rider_locations): rilegge solo le posizioni', (tester) async {
      final repo = FakeRidersRepository(deliveries: [delivery('o1', lat: 40.3, lng: 18.1)]);
      await pumpMap(tester, repo: repo);
      expect(repo.channels, [true]);
      expect(key('rider-o1'), findsNothing);
      final overviews = repo.overviewCalls;
      repo.deliveries = [delivery('o1', lat: 40.3, lng: 18.1, position: pos(40.31, 18.13, fixedNow))];
      repo.changesController.add(FeedSignal.partial);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(key('rider-o1'), findsOneWidget);
      expect(repo.positionsCalls, 1);
      expect(repo.overviewCalls, overviews, reason: 'turni, nomi e sedi non si rileggono');
    });

    testWidgets('sezione nascosta: nessuna lettura; tornando visibile ricarica', (tester) async {
      final visible = ValueNotifier(true);
      final repo = FakeRidersRepository(deliveries: [delivery('o1', lat: 40.3, lng: 18.1)]);
      await pumpMap(tester, repo: repo, visible: visible);
      visible.value = false;
      await tester.pump();
      final before = (repo.overviewCalls, repo.positionsCalls);
      repo.changesController.add(FeedSignal.partial);
      await tester.pump(const Duration(minutes: 2));
      expect((repo.overviewCalls, repo.positionsCalls), before);
      visible.value = true;
      await tester.pumpAndSettle();
      expect(repo.overviewCalls, before.$1 + 1);
    });

    testWidgets('dopo che l\'utente ha spostato la mappa non la si riposiziona da sola; "Mostra tutte" sì',
        (tester) async {
      final repo = FakeRidersRepository(deliveries: [delivery('o1', lat: 40.3, lng: 18.1)]);
      await pumpMap(tester, repo: repo);
      await tester.drag(find.byType(FlutterMap), const Offset(-300, 0));
      await tester.pumpAndSettle();
      repo.deliveries = [delivery('o1', lat: 40.3, lng: 18.1, position: pos(41.5, 19.5, fixedNow))];
      repo.changesController.add(FeedSignal.partial);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(key('rider-o1'), findsNothing, reason: 'fuori dalla vista scelta dall\'utente');
      await tester.tap(key('map-fit'));
      await tester.pumpAndSettle();
      expect(key('rider-o1'), findsOneWidget);
    });

    testWidgets('nessuna consegna: messaggio', (tester) async {
      await pumpMap(tester);
      expect(find.text('Nessuna consegna in corso'), findsOneWidget);
    });

    testWidgets('errore di caricamento con Riprova', (tester) async {
      final repo = FakeRidersRepository()..loadError = StateError('x');
      await pumpMap(tester, repo: repo);
      expect(find.text('Impossibile caricare le consegne'), findsOneWidget);
      repo.loadError = null;
      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();
      expect(find.text('Nessuna consegna in corso'), findsOneWidget);
    });
  });
}
