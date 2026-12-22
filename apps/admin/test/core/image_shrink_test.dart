import 'dart:math';
import 'dart:typed_data';

import 'package:admin/core/image_shrink.dart';
import 'package:admin/promotions/campaign_models.dart' show maxImageBytes;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Foto sintetica rumorosa (poco comprimibile), come una foto da fotocamera.
img.Image noisy(int w, int h, {int seed = 1}) {
  final rnd = Random(seed);
  final image = img.Image(width: w, height: h);
  for (final p in image) {
    p
      ..r = rnd.nextInt(256)
      ..g = rnd.nextInt(256)
      ..b = rnd.nextInt(256);
  }
  return image;
}

void main() {
  test('foto grande (> 2 MB, 3000x2000): sotto 1,5 MB, lato lungo 1600, jpg', () async {
    final bytes = Uint8List.fromList(img.encodePng(noisy(3000, 2000)));
    expect(bytes.length, greaterThan(maxImageBytes));
    final out = await shrinkImage(bytes, 'png');
    expect(out.extension, 'jpg');
    expect(out.bytes.length, lessThanOrEqualTo(shrinkTargetBytes));
    final decoded = img.decodeJpg(out.bytes)!;
    expect(decoded.width, 1600);
    expect(decoded.height, 1067);
  });

  test('orientamento EXIF rispettato: una foto «orizzontale» con EXIF 6 esce verticale', () async {
    final src = noisy(2400, 1600);
    src.exif.imageIfd.orientation = 6; // ruotata di 90° in senso orario
    final bytes = Uint8List.fromList(img.encodeJpg(src, quality: 100));
    expect(bytes.length, greaterThan(maxImageBytes));
    final out = await shrinkImage(bytes, 'jpg');
    final decoded = img.decodeJpg(out.bytes)!;
    expect(decoded.height, 1600);
    expect(decoded.width, 1067);
    expect(decoded.exif.imageIfd.hasOrientation, isFalse);
  });

  test('già piccola: restituita identica, stessa estensione', () async {
    final bytes = Uint8List.fromList(img.encodePng(img.Image(width: 20, height: 10)));
    final out = await shrinkImage(bytes, 'png');
    expect(identical(out.bytes, bytes), isTrue);
    expect(out.extension, 'png');
  });

  test('piccola di peso ma oltre 1600 px: ridimensionata', () async {
    final big = img.Image(width: 2400, height: 800); // tinta unita: pesa pochissimo
    final bytes = Uint8List.fromList(img.encodePng(big));
    expect(bytes.length, lessThan(300 * 1024));
    final out = await shrinkImage(bytes, 'png', skipDecodeBelowBytes: 0);
    final decoded = img.decodeJpg(out.bytes)!;
    expect(decoded.width, 1600);
    expect(decoded.height, 533);
  });

  test('PNG con trasparenza: appiattito su bianco', () async {
    final src = img.Image(width: 2400, height: 1800, numChannels: 4); // trasparente
    final out = await shrinkImage(Uint8List.fromList(img.encodePng(src)), 'png', skipDecodeBelowBytes: 0);
    final px = img.decodeJpg(out.bytes)!.getPixel(5, 5);
    expect(px.r, greaterThan(240));
    expect(px.g, greaterThan(240));
  });

  test('byte che non sono un\'immagine: errore in italiano', () async {
    final junk = Uint8List(maxImageBytes + 10);
    await expectLater(
      shrinkImage(junk, 'jpg'),
      throwsA(isA<ImageShrinkException>().having((e) => e.message, 'message', contains('Non riesco a leggere la foto'))),
    );
  });
}
