import 'package:admin/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('il segnaposto si avvia', (WidgetTester tester) async {
    await tester.pumpWidget(placeholderApp);
    expect(find.byType(Scaffold), findsOneWidget);
  });
}
