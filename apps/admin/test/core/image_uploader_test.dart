import 'dart:math';
import 'dart:typed_data';

import 'package:admin/core/image_uploader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../promotions/campaigns_repository_http_test.dart' show RoutedHttp;

void main() {
  test('upload: bucket promo-images, cartella products/, tipo, URL pubblico', () async {
    final fake = RoutedHttp({});
    final client = SupabaseClient('https://example.supabase.co', 'anon-key', httpClient: fake);
    addTearDown(client.dispose);
    final up = SupabaseImageUploader(client, clock: () => DateTime.utc(2026, 12, 10, 18, 30, 5), random: Random(1));
    final url = await up.upload(Uint8List.fromList([1, 2, 3]), 'JPG', folder: productImagesFolder);
    final req = fake.requests.single;
    expect(req.method, 'POST');
    expect(req.url.path, matches(RegExp(r'^/storage/v1/object/promo-images/products/20261210-183005-[0-9a-f]{12}\.jpg$')));
    expect(req.headers['x-upsert'], 'false');
    final file = req.url.path.substring('/storage/v1/object/promo-images/'.length);
    expect(url, 'https://example.supabase.co/storage/v1/object/public/promo-images/$file');
    await expectLater(up.upload(Uint8List(1), 'gif', folder: productImagesFolder), throwsArgumentError);
  });
}
