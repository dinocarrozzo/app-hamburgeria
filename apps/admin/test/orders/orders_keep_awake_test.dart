import 'package:admin/device/device_controls.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fakes.dart';
import 'page_harness.dart';

void main() {
  testWidgets('la sezione Ordini tiene acceso lo schermo del tablet', (tester) async {
    final h = PageHarness();
    await h.pump(tester, profile: staffProfile);
    expect(find.byType(KeepScreenOn), findsOneWidget);
  });
}
