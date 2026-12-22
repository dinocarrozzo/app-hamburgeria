import 'dart:async';

import 'package:customer/core/key_value_store.dart';
import 'package:customer/core/opening_hours.dart';
import 'package:customer/loyalty/loyalty_models.dart';
import 'package:customer/loyalty/loyalty_repository.dart';
import 'package:customer/menu/menu_models.dart';
import 'package:customer/menu/menu_repository.dart';
import 'package:customer/news/campaigns_repository.dart';
import 'package:customer/news/news_repository.dart';

/// Dati di prova simili a quelli reali (supabase/menu): Lecce solo consultazione, Lequile
/// con gli ordini e l'orario 18:00–00:30 a fasce per giorno di calendario.
const lecceId = '10000000-0000-4000-8000-000000000001';
const lequileId = '10000000-0000-4000-8000-000000000002';

final lequileHours = <String, dynamic>{
  for (final d in weekDayKeys)
    d: [
      ['00:00', '00:30'],
      ['18:00', '24:00'],
    ],
};
final deliveryHours = <String, dynamic>{
  for (final d in weekDayKeys)
    d: [
      ['19:30', '23:15'],
    ],
};

final lecce = Location(
  id: lecceId,
  name: 'Lecce',
  address: 'Via Roma 1, Lecce',
  openingHours: {
    for (final d in weekDayKeys)
      d: [
        ['19:00', '24:00'],
      ],
  },
  ordersSupported: false,
);

final lequile = Location(
  id: lequileId,
  name: 'Lequile',
  address: 'Via Fitto 1, Lequile',
  openingHours: lequileHours,
  deliveryHours: deliveryHours,
);

const bigBaconId = 'b88da6a1-6b0d-5250-a96d-46c5a33dead8';
const paninoId = 'dfe5e3ca-de68-5a03-965d-dd7234562e5f';
const cocaId = '0a9e7a18-2174-57b2-97d8-81c02d7a7391';
const classicId = 'd14d173e-9dd1-53fe-be11-7fc58ebda025';

const bigBacon = MenuProduct(
  id: bigBaconId,
  categoryId: 'special',
  name: 'BigBacon Cheese',
  description: 'Hamburger di Manzo da 150g, Cheddar, Bacon, Salsa BBQ, Cipolla Rossa Caramellata.',
  priceCents: 900,
  groups: [
    OptionGroup(id: 'g-formato', name: 'Formato', minSelect: 1, maxSelect: 1, options: [
      MenuOption(id: 'o-single', name: 'Single burger'),
      MenuOption(id: 'o-doppio', name: 'Doppio burger', extraPriceCents: 400),
    ]),
  ],
  ingredients: [
    Ingredient(id: 'i-cipolla', name: 'Cipolla rossa caramellata'),
    Ingredient(id: 'i-pane', name: 'Pane', removable: false),
  ],
);

const panino = MenuProduct(
  id: paninoId,
  categoryId: 'faidate',
  name: 'Panino Smash',
  description: 'Componi il tuo panino.',
  priceCents: 800,
  groups: [
    OptionGroup(id: 'g-pagamento', name: 'Condimenti a pagamento', minSelect: 0, maxSelect: 2, options: [
      MenuOption(id: 'o-funghi', name: 'Funghi', extraPriceCents: 50),
      MenuOption(id: 'o-uovo', name: 'Uovo', extraPriceCents: 100),
      MenuOption(id: 'o-bacon', name: 'Bacon', extraPriceCents: 150),
    ]),
    OptionGroup(id: 'g-pane', name: 'Pane', minSelect: 0, maxSelect: 1, options: [
      MenuOption(id: 'o-glutine', name: 'Pane senza glutine', extraPriceCents: 300),
    ]),
  ],
);

const coca = MenuProduct(id: cocaId, categoryId: 'bevande', name: 'Coca Cola', priceCents: 250);

const lequileMenu = Menu(locationId: lequileId, categories: [
  MenuCategory(id: 'special', name: 'Special Burgers', sortOrder: 11, products: [bigBacon]),
  MenuCategory(id: 'faidate', name: 'Panini fai da te', sortOrder: 12, products: [panino]),
  MenuCategory(id: 'bevande', name: 'Bevande', sortOrder: 16, products: [coca]),
]);

const classic = MenuProduct(
  id: classicId,
  categoryId: 'smash',
  name: 'Classic',
  description: 'Hamburger di Angus, cheddar, bacon, salsa burger, pomodoro, insalata.',
  priceCents: 800,
  groups: [
    OptionGroup(id: 'g-lecce-formato', name: 'Formato', minSelect: 1, maxSelect: 1, options: [
      MenuOption(id: 'o-l-single', name: 'Single'),
      MenuOption(id: 'o-l-doppio', name: 'Doppio', extraPriceCents: 300),
    ]),
  ],
  ingredients: [Ingredient(id: 'i-l-cheddar', name: 'cheddar')],
);

const lecceMenu = Menu(locationId: lecceId, categories: [
  MenuCategory(id: 'smash', name: 'Smashburger', sortOrder: 1, products: [classic]),
]);

class FakeMenuRepository implements MenuRepository {
  FakeMenuRepository({List<Location>? locations, Map<String, Menu>? menus})
      : locationList = locations ?? [lecce, lequile],
        menus = menus ?? {lecceId: lecceMenu, lequileId: lequileMenu};

  List<Location> locationList;
  Map<String, Menu> menus;
  Object? locationsError;
  Object? menuError;
  Completer<void>? locationsGate;
  int locationsCalls = 0;
  final List<String> menuCalls = [];

  @override
  Future<List<Location>> locations() async {
    locationsCalls++;
    await locationsGate?.future;
    if (locationsError != null) throw locationsError!;
    return locationList;
  }

  @override
  Future<Menu> menu(String locationId) async {
    menuCalls.add(locationId);
    if (menuError != null) throw menuError!;
    return menus[locationId] ?? Menu(locationId: locationId, categories: const []);
  }
}

/// Errore di rete come quelli del client HTTP (riconosciuto dal nome del tipo).
class ClientException implements Exception {}

const newsId = 'aaaaaaaa-0000-4000-8000-000000000001';
const promoId = 'bbbbbbbb-0000-4000-8000-000000000001';

final sampleNews = [
  NewsItem(
    id: newsId,
    title: 'Nuovo panino: il Mostro',
    body: 'Doppio hamburger e pulled pork artigianale.',
    locationId: lequileId,
    publishedAt: DateTime.utc(2026, 12, 12, 10),
  ),
  NewsItem(
    id: 'aaaaaaaa-0000-4000-8000-000000000002',
    title: 'Chiusi per ferie a gennaio',
    body: 'Dal 7 al 14 gennaio.',
    publishedAt: DateTime.utc(2026, 12, 10, 10),
  ),
];

class FakeNewsRepository implements NewsRepository {
  FakeNewsRepository([List<NewsItem>? items]) : items = items ?? sampleNews;

  List<NewsItem> items;
  Object? error;
  final List<String?> latestCalls = [];

  @override
  Future<List<NewsItem>> latest({String? locationId, int limit = 20}) async {
    latestCalls.add(locationId);
    if (error != null) throw error!;
    return [for (final n in items) if (n.locationId == null || n.locationId == locationId) n].take(limit).toList();
  }

  @override
  Future<NewsItem?> byId(String id) async {
    if (error != null) throw error!;
    for (final n in items) {
      if (n.id == id) return n;
    }
    return null;
  }
}

final samplePromo = Campaign(
  id: promoId,
  kind: 'promotion',
  title: 'Patatine in omaggio',
  body: 'Questa settimana le patatine sono in omaggio con ogni Special Burger.',
  deepLink: 'hamburgeria://product/$bigBaconId',
  sentAt: DateTime.utc(2026, 12, 15, 17),
);

class FakeCampaignsRepository implements CampaignsRepository {
  FakeCampaignsRepository([List<Campaign>? items]) : items = items ?? [samplePromo];

  List<Campaign> items;
  Object? error;

  @override
  Future<List<Campaign>> recent() async {
    if (error != null) throw error!;
    return items;
  }

  @override
  Future<Campaign?> byId(String id) async {
    if (error != null) throw error!;
    for (final c in items) {
      if (c.id == id) return c;
    }
    return null;
  }
}

const sampleProgram = LoyaltyProgram(
  rule: LoyaltyRule(mode: 'per_euro', pointsPerUnit: 1),
  rewards: [
    Reward(id: 'r-bibita', name: 'Bibita omaggio', pointsCost: 30),
    Reward(id: 'r-panino', name: 'Panino omaggio', pointsCost: 100),
  ],
);

class FakeLoyaltyRepository implements LoyaltyRepository {
  FakeLoyaltyRepository({this.programValue = sampleProgram, this.balances = const {'u-1': 42}});

  LoyaltyProgram programValue;
  Map<String, int> balances;
  List<LoyaltyMovement> movementList = [
    LoyaltyMovement(id: 'm1', delta: 12, reason: 'order_earn', createdAt: DateTime.utc(2026, 12, 12, 20)),
    LoyaltyMovement(id: 'm2', delta: -30, reason: 'reward_redeem', createdAt: DateTime.utc(2026, 12, 10, 20)),
  ];
  Object? programError;
  Object? balanceError;
  final List<String> balanceCalls = [];

  @override
  Future<LoyaltyProgram> program() async {
    if (programError != null) throw programError!;
    return programValue;
  }

  @override
  Future<int> balance(String userId) async {
    balanceCalls.add(userId);
    if (balanceError != null) throw balanceError!;
    return balances[userId] ?? 0;
  }

  @override
  Future<List<LoyaltyMovement>> movements(String userId, {int limit = 50}) async => movementList;
}

Location copyLocation(Location l,
        {bool? ordersEnabled, bool? ordersSupported, Map<String, dynamic>? openingHours, String? phone}) =>
    Location(
      id: l.id,
      name: l.name,
      address: l.address,
      openingHours: openingHours ?? l.openingHours,
      deliveryHours: l.deliveryHours,
      ordersEnabled: ordersEnabled ?? l.ordersEnabled,
      ordersSupported: ordersSupported ?? l.ordersSupported,
      deliveryFeeCents: l.deliveryFeeCents,
      minLeadMinutes: l.minLeadMinutes,
      phone: phone ?? l.phone,
    );

// ignore: non_constant_identifier_names
MemoryKeyValueStore MemoryKeyValueStoreWith(Map<String, String> values) => MemoryKeyValueStore(values);
