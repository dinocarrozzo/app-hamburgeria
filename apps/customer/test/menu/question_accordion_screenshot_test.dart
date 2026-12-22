/// Istantanee della scheda prodotto a domande (decisions §42), con il vero Roboto di Flutter e le
/// vere icone. Si attivano solo con `SCREENSHOT_DIR=/cartella flutter test <questo file>` e
/// scrivono PNG in quella cartella; senza la variabile il test si salta (niente file nel repo).
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/harness.dart';
import '../support/menu_fixtures.dart';
import 'question_accordion_test.dart' show special, specialId, menuWith, gustoProduct, gustoId;

const _fontDir = '/opt/flutter/bin/cache/artifacts/material_fonts';

Future<void> _loadFonts() async {
  Future<ByteData> bytes(String f) async => ByteData.sublistView(await File('$_fontDir/$f').readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final f in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) {
    roboto.addFont(bytes(f));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')..addFont(bytes('MaterialIcons-Regular.otf'));
  await icons.load();
}

class _Writer extends GoldenFileComparator {
  _Writer(this.dir);
  final String dir;
  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    await update(golden, imageBytes);
    return true;
  }
  @override
  Future<void> update(Uri golden, Uint8List imageBytes) async {
    File('$dir/${golden.pathSegments.last}').writeAsBytesSync(imageBytes);
  }
}

void main() {
  final dir = Platform.environment['SCREENSHOT_DIR'];

  Future<void> shot(WidgetTester t, String name) =>
      expectLater(find.byType(MaterialApp), matchesGoldenFile(name));

  testWidgets('screenshot: scheda prodotto a domande', (t) async {
    await t.runAsync(_loadFonts);
    goldenFileComparator = _Writer(dir!);
    t.view.physicalSize = const Size(822, 3000);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = await pumpCustomerApp(t, menu: menuWith([special]));
    await app.go('/product/$specialId?location=$lequileId');
    await shot(t, 'domande_1_iniziale.png');
    // salse (2 su 2), formaggio fuso (1), doppia carne
    await t.tap(find.byKey(const Key('group-header-g-salse')));
    await t.pumpAndSettle();
    await t.tap(find.text('Burger'));
    await t.tap(find.text('Smoky'));
    await t.tap(find.byKey(const Key('group-header-g-formaggio')));
    await t.pumpAndSettle();
    await t.tap(find.text('Scamorza'));
    await t.pumpAndSettle();
    await shot(t, 'domande_2_aperte.png');
    await t.tap(find.text('Doppia carne +4 €'));
    await t.tap(find.byKey(const Key('group-header-g-salse')));
    await t.tap(find.byKey(const Key('group-header-g-formaggio')));
    await t.pumpAndSettle();
    await shot(t, 'domande_3_riepilogo.png');
  }, skip: dir == null);

  testWidgets('screenshot: Gusto obbligatorio accanto al Formato di default', (t) async {
    await t.runAsync(_loadFonts);
    goldenFileComparator = _Writer(dir!);
    t.view.physicalSize = const Size(822, 3000);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final app = await pumpCustomerApp(t, menu: menuWith([gustoProduct]));
    await app.go('/product/$gustoId?location=$lequileId');
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('domande_4_gusto_obbligatorio.png'));
  }, skip: dir == null);
}
