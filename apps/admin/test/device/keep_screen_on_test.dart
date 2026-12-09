import 'package:admin/device/device_controls.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import 'fake_device_controls.dart';

void main() {
  late FakeDeviceControls device;
  setUp(() => device = FakeDeviceControls());

  Widget app(Widget child) => ProviderScope(
        overrides: [deviceControlsProvider.overrideWithValue(device)],
        child: MaterialApp(home: child),
      );

  testWidgets('acceso finché il widget è montato, poi spento', (tester) async {
    await tester.pumpWidget(app(const KeepScreenOn(child: Text('ordini'))));
    expect(device.calls, ['keepScreenOn:true']);
    await tester.pumpWidget(app(const Text('login')));
    expect(device.calls, ['keepScreenOn:true', 'keepScreenOn:false']);
  });

  testWidgets('sostituzione (cambio utente: nuova chiave) non spegne lo schermo', (tester) async {
    await tester.pumpWidget(app(const KeepScreenOn(key: ValueKey('u1'), child: Text('a'))));
    await tester.pumpWidget(app(const KeepScreenOn(key: ValueKey('u2'), child: Text('b'))));
    expect(device.calls, ['keepScreenOn:true']);
  });

  testWidgets('due istanze: si spegne solo quando se ne va l\'ultima', (tester) async {
    await tester.pumpWidget(app(const Column(children: [
      KeepScreenOn(child: Text('a')),
      KeepScreenOn(child: Text('b')),
    ])));
    await tester.pumpWidget(app(const Column(children: [KeepScreenOn(child: Text('a'))])));
    expect(device.calls, ['keepScreenOn:true']);
    await tester.pumpWidget(app(const SizedBox()));
    expect(device.calls, ['keepScreenOn:true', 'keepScreenOn:false']);
  });

  test('NoopDeviceControls (web/test) non fa nulla e non lancia', () async {
    const noop = NoopDeviceControls();
    await noop.setKeepScreenOn(true);
    expect(await noop.openNotificationSettings(), isFalse);
  });

  test('MethodChannelDeviceControls: errori del canale ignorati (mai un crash)', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final printed = captureDebugPrint();
    final controls = MethodChannelDeviceControls(); // nessun gestore nativo nei test
    await controls.setKeepScreenOn(true);
    expect(await controls.openNotificationSettings(), isFalse);
    expect(printed, hasLength(2));
  });
}
