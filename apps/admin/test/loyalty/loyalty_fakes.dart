import 'dart:async';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/loyalty/loyalty_models.dart';
import 'package:admin/loyalty/loyalty_page.dart';
import 'package:admin/loyalty/loyalty_repository.dart';
import 'package:admin/menu/menu_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../support/fakes.dart';

PostgrestException pgErr(String message, {String code = 'P0001'}) =>
    PostgrestException(message: message, code: code);

final panini = Category.fromJson({'id': 'cat-1', 'name': 'Panini', 'sort_order': 1});
final bevande = Category.fromJson({'id': 'cat-2', 'name': 'Bevande', 'sort_order': 2});

const activeRule = LoyaltyRule(
    id: 'rule-1', mode: LoyaltyMode.perEuro, pointsPerUnit: 1, categoryIds: null, active: true);
const sconto = Reward(id: 'rw-1', name: 'Bibita gratis', pointsCost: 50, active: true);
const spento = Reward(id: 'rw-2', name: 'Panino gratis', pointsCost: 120, active: false);

class FakeLoyaltyRepository implements LoyaltyRepository {
  FakeLoyaltyRepository({this.rule, List<Reward>? rewardList, List<Category>? categoryList})
      : rewardList = rewardList ?? [sconto, spento],
        categoryList = categoryList ?? [panini, bevande];

  LoyaltyRule? rule;
  List<Reward> rewardList;
  List<Category> categoryList;

  final List<String> calls = [];
  final List<LoyaltyRule> savedRules = [];
  final List<Reward> savedRewards = [];
  Object? saveRuleError;
  Object? saveRewardError;
  Object? deleteRewardError;
  Object? loadError;
  /// Se valorizzato, activeRule() lancia dopo il primo caricamento riuscito (ricarica fallita).
  Object? reloadError;
  Completer<void>? ruleGate;
  int ruleLoads = 0;
  int rewardLoads = 0;

  /// Le letture impiegano un po' (come la rete): fra la richiesta e la risposta la pagina
  /// disegna dei frame, così una ricarica che smonta il modulo non passa inosservata.
  Future<void> _latency() => Future<void>.delayed(const Duration(milliseconds: 300));

  @override
  Future<LoyaltyRule?> activeRule() async {
    await _latency();
    ruleLoads++;
    if (loadError != null) throw loadError!;
    if (reloadError != null && ruleLoads > 1) throw reloadError!;
    return rule;
  }

  @override
  Future<String> saveRule(LoyaltyRule r) async {
    calls.add('saveRule:${r.id}');
    savedRules.add(r);
    await ruleGate?.future;
    if (saveRuleError != null) throw saveRuleError!;
    rule = LoyaltyRule(
        id: r.id ?? 'rule-new',
        mode: r.mode,
        pointsPerUnit: r.pointsPerUnit,
        categoryIds: r.categoryIds,
        active: r.active);
    return rule!.id!;
  }

  @override
  Future<List<Reward>> rewards() async {
    await _latency();
    rewardLoads++;
    return rewardList;
  }

  @override
  Future<void> saveReward(Reward r) async {
    calls.add('saveReward:${r.id}');
    savedRewards.add(r);
    if (saveRewardError != null) throw saveRewardError!;
    rewardList = r.id == null
        ? [...rewardList, Reward(id: 'rw-new', name: r.name, pointsCost: r.pointsCost, active: r.active)]
        : [for (final x in rewardList) x.id == r.id ? r : x];
  }

  @override
  Future<void> deleteReward(String id) async {
    calls.add('deleteReward:$id');
    if (deleteRewardError != null) throw deleteRewardError!;
    rewardList = [for (final x in rewardList) if (x.id != id) x];
  }

  @override
  Future<List<Category>> categories() async {
    await _latency();
    return categoryList;
  }
}

Future<FakeLoyaltyRepository> pumpLoyalty(WidgetTester tester,
    {Profile profile = adminProfile, FakeLoyaltyRepository? repo}) async {
  final r = repo ?? FakeLoyaltyRepository(rule: activeRule);
  tester.view.physicalSize = const Size(1280, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      loyaltyRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
    ],
    child: const MaterialApp(home: Scaffold(body: LoyaltyPage())),
  ));
  await settle(tester);
  return r;
}

/// Come `pumpAndSettle`, ma lascia scorrere anche le risposte ritardate del repository finto.
Future<void> settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> enterKey(WidgetTester tester, String k, String text) async {
  await tester.enterText(key(k), text);
  await tester.pump();
}

bool enabled(WidgetTester tester, String k) {
  final w = tester.widget(key(k));
  return switch (w) {
    FilledButton b => b.onPressed != null,
    _ => throw StateError('tipo non gestito: ${w.runtimeType}'),
  };
}
