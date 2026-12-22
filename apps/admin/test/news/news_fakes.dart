import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/core/external_actions.dart';
import 'package:admin/news/news_dialogs.dart';
import 'package:admin/news/news_models.dart';
import 'package:admin/news/news_page.dart';
import 'package:admin/news/news_repository.dart';
import 'package:admin/orders/order_format.dart' show clockProvider;
import 'package:admin/orders/order_models.dart';
import 'package:admin/promotions/campaigns_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../promotions/promotions_fakes.dart' show FakeCampaignsRepository, FakeImagePicker;
import '../support/fakes.dart';

PostgrestException pgErr(String message, {String code = 'P0001'}) =>
    PostgrestException(message: message, code: code);

const lequile = LocationInfo(id: 'loc-1', name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: 'loc-2', name: 'Lecce', ordersEnabled: true, ordersSupported: true);

const newNewsId = '55555555-5555-4555-8555-555555555555';

/// Ora fissa dei test (ora locale del dispositivo).
final fixedNow = DateTime(2026, 12, 9, 12, 0);

NewsItem news(String id,
        {String title = 'Titolo',
        String body = 'Testo',
        String? image,
        String? location,
        DateTime? at}) =>
    NewsItem(
        id: id,
        title: title,
        body: body,
        imageUrl: image,
        locationId: location,
        publishedAt: at ?? fixedNow.subtract(const Duration(days: 1)));

class FakeNewsRepository implements NewsRepository {
  FakeNewsRepository({List<NewsItem>? items, List<LocationInfo>? locationList})
      : items = items ?? [],
        locationList = locationList ?? [lequile, lecce];

  List<NewsItem> items;
  List<LocationInfo> locationList;
  final List<String> calls = [];
  final List<NewsItem> saved = [];
  Object? saveError;
  Object? deleteError;
  Object? loadError;
  Completer<void>? saveGate;
  int listCalls = 0;

  @override
  Future<List<NewsItem>> list() async {
    listCalls++;
    if (loadError != null) throw loadError!;
    return items;
  }

  @override
  Future<String> save(NewsItem item) async {
    calls.add('save:${item.id}');
    saved.add(item);
    await saveGate?.future;
    if (saveError != null) throw saveError!;
    items = item.id == null
        ? [...items, NewsItem(id: newNewsId, title: item.title, body: item.body, imageUrl: item.imageUrl, locationId: item.locationId, publishedAt: item.publishedAt)]
        : [for (final x in items) x.id == item.id ? item : x];
    return item.id ?? newNewsId;
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete:$id');
    if (deleteError != null) throw deleteError!;
    items = [for (final x in items) if (x.id != id) x];
  }

  @override
  Future<List<LocationInfo>> locations() async => locationList;
}

/// Selettori che restituiscono valori prestabiliti (nessun dialogo di sistema).
class FakePickers extends NewsPickers {
  FakePickers({this.date, this.time});

  DateTime? date;
  TimeOfDay? time;
  int dateCalls = 0;
  ({DateTime initial, DateTime first, DateTime last})? lastDateArgs;

  @override
  Future<DateTime?> pickDate(BuildContext context,
      {required DateTime initial, required DateTime first, required DateTime last}) async {
    dateCalls++;
    lastDateArgs = (initial: initial, first: first, last: last);
    return date;
  }

  @override
  Future<TimeOfDay?> pickTime(BuildContext context, {required TimeOfDay initial}) async => time;
}

Future<FakeNewsRepository> pumpNews(WidgetTester tester,
    {Profile profile = adminProfile,
    FakeNewsRepository? repo,
    FakePickers? pickers,
    FakeCampaignsRepository? campaigns,
    FakeImagePicker? images,
    DateTime Function()? clock}) async {
  final r = repo ?? FakeNewsRepository();
  tester.view.physicalSize = const Size(1280, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      newsRepositoryProvider.overrideWithValue(r),
      campaignsRepositoryProvider.overrideWithValue(campaigns ?? FakeCampaignsRepository()),
      imagePickerSourceProvider.overrideWithValue(images ?? FakeImagePicker()),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
      clockProvider.overrideWithValue(clock ?? () => fixedNow),
      if (pickers != null) newsPickersProvider.overrideWithValue(pickers),
    ],
    child: const MaterialApp(home: Scaffold(body: NewsPage())),
  ));
  await tester.pumpAndSettle();
  return r;
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> enterKey(WidgetTester tester, String k, String text) async {
  await tester.enterText(key(k), text);
  await tester.pump();
}

bool saveEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(key('save-news')).onPressed != null;

Future<void> fillValid(WidgetTester tester) async {
  await enterKey(tester, 'news-title', 'Nuovo menu');
  await enterKey(tester, 'news-body', 'Da oggi in sala');
}
