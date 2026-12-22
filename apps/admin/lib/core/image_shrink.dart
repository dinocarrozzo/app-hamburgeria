import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;

/// Lato lungo massimo di una foto caricata e peso a cui si punta dopo la ricompressione
/// (sotto il limite finale di 2 MB, `maxImageBytes`).
const shrinkMaxSide = 1600;
const shrinkTargetBytes = 1536 * 1024;

/// Sotto questa soglia il file non si decodifica nemmeno: non può essere una foto da fotocamera
/// e si evita il lavoro (e l'attesa) per icone e grafiche piccole.
const shrinkSkipDecodeBelowBytes = 256 * 1024;

const imageUnreadableError =
    'Non riesco a leggere la foto: il file potrebbe essere danneggiato. Prova con un\'altra foto.';

class ImageShrinkException implements Exception {
  const ImageShrinkException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ShrunkImage {
  const ShrunkImage(this.bytes, this.extension);
  final Uint8List bytes;
  final String extension;
}

/// Prepara una foto per il caricamento. Tutto in un isolate (su web `compute` gira sul thread
/// principale, ma la logica è la stessa). Lancia [ImageShrinkException] se non è decodificabile.
Future<ShrunkImage> shrinkImage(Uint8List bytes, String extension,
        {int skipDecodeBelowBytes = shrinkSkipDecodeBelowBytes}) =>
    bytes.length <= skipDecodeBelowBytes && skipDecodeBelowBytes > 0
        ? Future.value(ShrunkImage(bytes, extension))
        : compute(_shrink, _Job(bytes, extension));

class _Job {
  const _Job(this.bytes, this.extension);
  final Uint8List bytes;
  final String extension;
}

ShrunkImage _shrink(_Job job) {
  final bytes = job.bytes;
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    decoded = null;
  }
  if (decoded == null) throw const ImageShrinkException(imageUnreadableError);

  // orientamento EXIF applicato ai pixel (le foto verticali restano dritte)
  var image = img.bakeOrientation(decoded);
  final longSide = image.width > image.height ? image.width : image.height;
  if (bytes.length <= shrinkTargetBytes && longSide <= shrinkMaxSide) {
    // già piccola: invariata (resta nel suo formato, EXIF compreso)
    return ShrunkImage(bytes, job.extension);
  }
  if (longSide > shrinkMaxSide) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? shrinkMaxSide : null,
      height: image.height > image.width ? shrinkMaxSide : null,
      interpolation: img.Interpolation.average,
    );
  }
  if (image.hasAlpha) {
    // JPEG non ha trasparenza: si appiattisce su bianco invece di diventare nero
    final flat = img.Image(width: image.width, height: image.height, numChannels: 3)
      ..clear(img.ColorRgb8(255, 255, 255));
    image = img.compositeImage(flat, image);
  }
  image.exif.clear();
  var quality = 85;
  Uint8List out = img.encodeJpg(image, quality: quality);
  while (out.length > shrinkTargetBytes && quality > 40) {
    quality -= 10;
    out = img.encodeJpg(image, quality: quality);
  }
  // ultimo ripiego (foto molto rumorosa): si riduce ancora la risoluzione
  while (out.length > shrinkTargetBytes && image.width > 400 && image.height > 400) {
    image = img.copyResize(image, width: image.width * 4 ~/ 5, interpolation: img.Interpolation.average);
    out = img.encodeJpg(image, quality: quality);
  }
  return ShrunkImage(out, 'jpg');
}
