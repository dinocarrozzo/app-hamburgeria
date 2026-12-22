// Schermate di controllo per la revisione grafica (non fa parte della suite normale):
//   SCREENSHOT_DIR=/percorso flutter test test/tool/home_screenshots_test.dart
// Disegna con i font Roboto veri (nei test di solito c'è solo Ahem, rettangoli al posto
// delle lettere) e salva i PNG nella cartella indicata. Senza la variabile non fa nulla.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:customer/menu/menu_providers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';

const _robotoDir = '/opt/flutter/bin/cache/dart-sdk/bin/resources/devtools/assets/packages/devtools_app_shared/fonts/Roboto';

Future<void> _loadRoboto() async {
  final loader = FontLoader('Roboto');
  for (final w in ['Regular', 'Medium', 'Bold', 'Black']) {
    final bytes = await File('$_robotoDir/Roboto-$w.ttf').readAsBytes();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(File('/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
        .readAsBytes()
        .then((b) => ByteData.sublistView(b)));
  await icons.load();
}

Future<void> _shot(WidgetTester t, String dir, String name) async {
  await t.runAsync(() async {
    for (final a in [
      'assets/brand/logo-misterd.png',
      'assets/brand/logo-smash.png',
      'assets/brand/logo-burger.png',
    ]) {
      final ctx = t.element(find.byType(MaterialApp).first);
      await precacheImage(AssetImage(a), ctx);
    }
  });
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.runAsync(() async {
    final view = t.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    final ui.Image image = await layer.toImage(view.paintBounds);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
  });
}

void main() {
  final dir = Platform.environment['SCREENSHOT_DIR'];
  if (dir == null) return;
  Directory(dir).createSync(recursive: true);

  void phone(WidgetTester t, {double w = 360, double h = 640}) {
    t.view.physicalSize = Size(w * 2, h * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
  }

  final repo = FakeMenuRepository(locations: [
    copyLocation(lecce, phone: '0832 111111'),
    copyLocation(lequile, phone: '+39 0832 123456'),
  ]);

  setUpAll(_loadRoboto);

  testWidgets('scelta sede 360x640', (t) async {
    phone(t);
    await pumpCustomerApp(t, menu: repo, store: MemoryKeyValueStoreWith({}));
    await _shot(t, dir, 'scelta-sede-360');
  });

  testWidgets('home Lequile 360x640 e intera 360x1000', (t) async {
    phone(t);
    await pumpCustomerApp(t, menu: repo);
    await _shot(t, dir, 'home-lequile-360');
    await t.drag(find.byType(ListView).first, const Offset(0, -500));
    await t.pumpAndSettle();
    await _shot(t, dir, 'home-lequile-360-giu');
  });

  testWidgets('home Lequile intera, senza telefono (senza fascia tavolo), ospite', (t) async {
    phone(t, h: 1000);
    await pumpCustomerApp(t);
    await _shot(t, dir, 'home-lequile-intera-senza-telefono');
  });

  testWidgets('home Lecce 360x640 e carosello vuoto', (t) async {
    phone(t);
    await pumpCustomerApp(t,
        menu: repo,
        news: FakeNewsRepository([]),
        campaigns: FakeCampaignsRepository([]),
        store: MemoryKeyValueStoreWith({lastLocationKey: lecceId}));
    await _shot(t, dir, 'home-lecce-360-carosello-vuoto');
  });

  testWidgets('home 411x891 (telefono medio)', (t) async {
    phone(t, w: 411, h: 891);
    await pumpCustomerApp(t, menu: repo, userId: 'u-1');
    await _shot(t, dir, 'home-lequile-411-registrato');
  });

  testWidgets('sedi e altro', (t) async {
    phone(t);
    final app = await pumpCustomerApp(t, menu: repo);
    await app.go('/sedi');
    await _shot(t, dir, 'sedi-360');
    await app.go('/altro');
    await _shot(t, dir, 'altro-360');
  });

  testWidgets('sede scelta a 411 e testo 130%', (t) async {
    phone(t, w: 411, h: 891);
    await pumpCustomerApp(t, menu: repo, store: MemoryKeyValueStoreWith({}), textScale: 1.3);
    await _shot(t, dir, 'scelta-sede-411-testo130');
  });
}
