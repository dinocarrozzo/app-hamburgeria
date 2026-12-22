import 'dart:async';
import 'dart:typed_data';

import 'package:admin/auth/role_provider.dart';
import 'package:admin/core/external_actions.dart';
import 'package:admin/news/news_dialogs.dart' show newsPickersProvider;
import 'package:admin/orders/order_format.dart' show clockProvider;
import 'package:admin/orders/order_models.dart';
import 'package:admin/promotions/campaign_models.dart';
import 'package:admin/promotions/campaigns_repository.dart';
import 'package:admin/promotions/promotions_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../news/news_fakes.dart' show FakePickers;
import '../support/fakes.dart';

const lequileId = '11111111-1111-4111-8111-111111111111';
const lecceId = '22222222-2222-4222-8222-222222222222';
const newsId = '33333333-3333-4333-8333-333333333333';
const productId = '44444444-4444-4444-8444-444444444444';

const lequile = LocationInfo(id: lequileId, name: 'Lequile', ordersEnabled: true, ordersSupported: true);
const lecce = LocationInfo(id: lecceId, name: 'Lecce', ordersEnabled: true, ordersSupported: true);

/// Sede che non prende ordini dall'app (come Lecce in produzione).
const lecceSoloMenu = LocationInfo(id: lecceId, name: 'Lecce', ordersEnabled: false, ordersSupported: false);

/// Ora fissa dei test (ora locale del dispositivo).
final fixedNow = DateTime(2026, 12, 10, 12, 0);

Campaign campaign(String id,
        {CampaignKind kind = CampaignKind.promotion,
        String title = 'Panino del mese',
        String body = 'Solo questo weekend',
        CampaignStatus status = CampaignStatus.draft,
        DateTime? scheduledAt,
        DateTime? createdAt,
        DateTime? sendStartedAt,
        DateTime? sentAt,
        String? deepLink,
        String? imageUrl,
        CampaignSegment segment = CampaignSegment.all,
        int recipients = 0,
        int skipped = 0,
        bool overridden = false}) =>
    Campaign(
      id: id,
      kind: kind,
      title: title,
      body: body,
      imageUrl: imageUrl,
      deepLink: deepLink,
      segment: segment,
      scheduledAt: scheduledAt,
      status: status,
      createdAt: createdAt ?? fixedNow.subtract(const Duration(hours: 1)),
      sendStartedAt: sendStartedAt,
      sentAt: sentAt,
      recipientsCount: recipients,
      skippedRecent: skipped,
      limitOverridden: overridden,
    );

class FakeCampaignsRepository implements CampaignsRepository {
  FakeCampaignsRepository({List<Campaign>? items}) : items = items ?? [];

  List<Campaign> items;
  final List<CampaignDraft> saved = [];
  final List<(String, bool)> sendCalls = [];
  final List<String> calls = [];
  final List<(Uint8List, String)> uploads = [];

  Audience previewResult = const Audience(recipients: 40, alreadyReceived24h: 0);

  /// Esiti di send, uno per chiamata (l'ultimo si ripete).
  List<SendOutcome> sendResults = [
    const SendStarted(recipients: 40, limitOverridden: false, status: CampaignStatus.sending)
  ];
  Object? loadError;
  Object? saveError;

  /// Errore solo per le bozze con foto.
  Object? imageSaveError;
  Object? previewError;
  Object? sendError;
  Object? uploadError;
  Completer<void>? uploadGate;
  int listCalls = 0;
  LinkTargets targets = LinkTargets(
    locations: [lequile, lecce],
    news: [LinkOption(newsId, 'Aperti a Natale')],
    products: [
      ProductOption(id: productId, name: 'Bacon Burger', category: 'Burger', locations: [lequile]),
    ],
  );

  @override
  Future<List<Campaign>> list() async {
    listCalls++;
    if (loadError != null) throw loadError!;
    return items;
  }

  @override
  Future<String> save(CampaignDraft draft) async {
    saved.add(draft);
    if (saveError != null) throw saveError!;
    if (imageSaveError != null && draft.imageUrl != null) throw imageSaveError!;
    return draft.id ?? 'c-new';
  }

  @override
  Future<void> delete(String id) async {
    calls.add('delete:$id');
    items = [for (final c in items) if (c.id != id) c];
  }

  @override
  Future<Audience> preview(String id) async {
    calls.add('preview:$id');
    if (previewError != null) throw previewError!;
    return previewResult;
  }

  /// Conteggio dell'editor per (tipo, segmento); [audienceGate] lo tiene in sospeso.
  Audience Function(CampaignKind, CampaignSegment) audienceFor =
      (_, _) => const Audience(recipients: 25, alreadyReceived24h: 0);
  final List<(CampaignKind, Map<String, dynamic>)> audienceCalls = [];
  Object? audienceError;
  List<Completer<void>> audienceGates = [];

  @override
  Future<Audience> previewAudience(CampaignKind kind, CampaignSegment segment) async {
    audienceCalls.add((kind, segment.toJson()));
    if (audienceGates.isNotEmpty) await audienceGates.removeAt(0).future;
    if (audienceError != null) throw audienceError!;
    return audienceFor(kind, segment);
  }

  @override
  Future<SendOutcome> send(String id, {required bool force}) async {
    sendCalls.add((id, force));
    if (sendError != null) throw sendError!;
    final i = sendCalls.length - 1;
    return sendResults[i < sendResults.length ? i : sendResults.length - 1];
  }

  @override
  Future<void> cancel(String id) async => calls.add('cancel:$id');

  @override
  Future<String> uploadImage(Uint8List bytes, String extension) async {
    uploads.add((bytes, extension));
    await uploadGate?.future;
    if (uploadError != null) throw uploadError!;
    return 'https://example.supabase.co/storage/v1/object/public/promo-images/campaigns/x.$extension';
  }

  @override
  Future<LinkTargets> linkTargets() async => targets;
}

class FakeImagePicker implements ImagePickerSource {
  FakeImagePicker([this.result]);

  PickedImage? result;

  /// Il selettore non si apre.
  Object? error;

  /// Galleria aperta finché non si completa.
  Completer<void>? gate;
  int calls = 0;

  @override
  Future<PickedImage?> pick() async {
    calls++;
    await gate?.future;
    if (error != null) throw error!;
    return result;
  }
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<FakeCampaignsRepository> pumpPromotions(WidgetTester tester,
    {Profile profile = adminProfile,
    FakeCampaignsRepository? repo,
    FakePickers? pickers,
    FakeImagePicker? images,
    DateTime Function()? clock,
    ValueNotifier<bool>? visible}) async {
  final r = repo ?? FakeCampaignsRepository();
  tester.view.physicalSize = const Size(1280, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      campaignsRepositoryProvider.overrideWithValue(r),
      currentProfileProvider.overrideWithValue(AsyncValue.data(profile)),
      clockProvider.overrideWithValue(clock ?? () => fixedNow),
      if (pickers != null) newsPickersProvider.overrideWithValue(pickers),
      imagePickerSourceProvider.overrideWithValue(images ?? FakeImagePicker()),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: visible == null
            ? const PromotionsPage()
            : ValueListenableBuilder<bool>(
                valueListenable: visible,
                builder: (_, v, _) => IndexedStack(index: v ? 0 : 1, children: const [PromotionsPage(), SizedBox()]),
              ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return r;
}

Future<void> tapAndSettle(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<void> enterKey(WidgetTester tester, String k, String text) async {
  await tester.enterText(key(k), text);
  await tester.pump();
}

bool enabled(WidgetTester tester, String k) {
  final w = tester.widget(key(k));
  return switch (w) {
    ButtonStyleButton b => b.onPressed != null,
    _ => throw StateError('non un pulsante: $w'),
  };
}
