import 'package:admin/loyalty/loyalty_page.dart';
import 'package:admin/main.dart';
import 'package:admin/map/deliveries_map_page.dart';
import 'package:admin/promotions/promotions_page.dart';
import 'package:admin/riders/riders_page.dart';
import 'package:admin/menu/menu_page.dart';
import 'package:admin/news/news_page.dart';
import 'package:admin/shell/admin_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<Widget> build(WidgetTester tester, AdminSection section) async {
  expect(adminPages.keys, contains(section));
  late Widget page;
  await tester.pumpWidget(Builder(builder: (context) {
    page = adminPages[section]!(context);
    return const SizedBox.shrink();
  }));
  return page;
}

void main() {
  testWidgets('la sezione Menu è registrata in main.dart con MenuPage', (tester) async {
    expect(await build(tester, AdminSection.menu), isA<MenuPage>());
  });

  testWidgets('la sezione Fedeltà è registrata in main.dart con LoyaltyPage', (tester) async {
    expect(await build(tester, AdminSection.loyalty), isA<LoyaltyPage>());
  });

  testWidgets('la sezione Novità è registrata in main.dart con NewsPage', (tester) async {
    expect(await build(tester, AdminSection.news), isA<NewsPage>());
  });

  testWidgets('Promozioni, Rider e Mappa sono registrate in main.dart', (tester) async {
    expect(await build(tester, AdminSection.promotions), isA<PromotionsPage>());
    expect(await build(tester, AdminSection.riders), isA<RidersPage>());
    expect(await build(tester, AdminSection.map), isA<DeliveriesMapPage>());
  });
}
