import 'package:admin/main.dart';
import 'package:admin/menu/menu_page.dart';
import 'package:admin/shell/admin_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('la sezione Menu è registrata in main.dart con MenuPage', (tester) async {
    expect(adminPages.keys, contains(AdminSection.menu));
    late Widget page;
    await tester.pumpWidget(Builder(builder: (context) {
      page = adminPages[AdminSection.menu]!(context);
      return const SizedBox.shrink();
    }));
    expect(page, isA<MenuPage>());
  });
}
