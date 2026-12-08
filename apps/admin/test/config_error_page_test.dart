import 'package:admin/config_error_page.dart';
import 'package:admin/core/supabase_client.dart';
import 'package:admin/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('ConfigErrorPage nomina le due variabili mancanti', (tester) async {
    await tester.pumpWidget(const ConfigErrorApp());
    expect(find.text('Configurazione mancante'), findsOneWidget);
    expect(find.textContaining('SUPABASE_URL'), findsOneWidget);
    expect(find.textContaining('SUPABASE_ANON_KEY'), findsOneWidget);
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).title, 'Hamburgeria — Pannello');
    expect(find.byType(ConfigErrorPage), findsOneWidget);
  });

  test('nei test le dart-define mancano: non configurato', () {
    expect(isSupabaseConfigured, isFalse);
  });
}
