import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../promotions/campaign_models.dart' show imageContentTypes;

/// Bucket Storage delle foto di promozioni, novità e prodotti (pubblico in lettura, scrittura
/// solo admin: migrazione 0015).
const promoImagesBucket = 'promo-images';

/// Cartelle del bucket: una per tipo di contenuto.
const campaignImagesFolder = 'campaigns';
const productImagesFolder = 'products';

String _two(int n) => n.toString().padLeft(2, '0');

/// `<cartella>/20261210-183005-1a2b3c4d5e6f.png`: solo caratteri ammessi dal database, nessun
/// nome originale del file (niente dati personali).
String imageUploadPath(String folder, DateTime now, String extension, Random random) {
  final u = now.toUtc();
  final rand = List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join();
  return '$folder/${u.year}${_two(u.month)}${_two(u.day)}-${_two(u.hour)}${_two(u.minute)}${_two(u.second)}'
      '-$rand.$extension';
}

/// Carica una foto già pronta e restituisce l'indirizzo pubblico.
abstract class ImageUploader {
  Future<String> upload(Uint8List bytes, String extension, {required String folder});
}

/// Sovrascritto in `main.dart` (e nei test).
final imageUploaderProvider = Provider<ImageUploader>(
  (ref) => throw UnimplementedError('imageUploaderProvider non sovrascritto'),
);

class SupabaseImageUploader implements ImageUploader {
  SupabaseImageUploader(this._client, {DateTime Function()? clock, Random? random})
      : _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  final SupabaseClient _client;
  final DateTime Function() _clock;
  final Random _random;

  @override
  Future<String> upload(Uint8List bytes, String extension, {required String folder}) async {
    final ext = extension.toLowerCase();
    final type = imageContentTypes[ext] ?? (throw ArgumentError('estensione non ammessa'));
    final path = imageUploadPath(folder, _clock(), ext, _random);
    final bucket = _client.storage.from(promoImagesBucket);
    await bucket.uploadBinary(path, bytes, fileOptions: FileOptions(contentType: type, upsert: false));
    return bucket.getPublicUrl(path);
  }
}
