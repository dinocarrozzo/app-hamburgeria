import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Salva un file scelto dall'utente.
///
/// Implementazione reale ([FilePickerFileSaver]): finestra di sistema "salva come".
/// - Web: il browser scarica il file (Blob).
/// - Android: Storage Access Framework (`ACTION_CREATE_DOCUMENT`): l'utente sceglie cartella e
///   nome (anche Drive o Download); nessun permesso di archiviazione nel manifest.
abstract class FileSaver {
  /// `true` se salvato, `false` se l'utente ha annullato.
  Future<bool> save({required String fileName, required Uint8List bytes, required String mimeType});
}

class FilePickerFileSaver implements FileSaver {
  const FilePickerFileSaver();

  @override
  Future<bool> save({required String fileName, required Uint8List bytes, required String mimeType}) async {
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Salva il report',
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
    );
    return uri != null;
  }
}

final fileSaverProvider = Provider<FileSaver>((ref) => const FilePickerFileSaver());

/// Apre un collegamento esterno (Google Maps) nel browser o nell'app predefinita.
abstract class LinkOpener {
  Future<bool> open(Uri uri);
}

class UrlLauncherLinkOpener implements LinkOpener {
  const UrlLauncherLinkOpener();

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}

final linkOpenerProvider = Provider<LinkOpener>((ref) => const UrlLauncherLinkOpener());

/// Immagine scelta dal dispositivo. La dimensione ([length]) è quella nota al selettore, se c'è:
/// si controlla PRIMA di leggere il file in memoria (§19, M2); i byte si leggono con
/// [readAsBytes] solo dopo.
class PickedImage {
  /// Immagine già in memoria.
  PickedImage({required Uint8List bytes, required this.name})
      : length = bytes.length,
        read = (() async => bytes);

  /// Immagine da leggere su richiesta; [length] null se il selettore non la conosce.
  PickedImage.lazy({required this.name, required this.length, required this.read});

  final String name;
  final int? length;
  final Future<Uint8List> Function() read;

  Future<Uint8List> readAsBytes() => read();
}

/// Sceglie un'immagine (galleria del tablet o file del computer).
abstract class ImagePickerSource {
  /// null se l'utente annulla; un errore del selettore si propaga (mai silenzioso).
  Future<PickedImage?> pick();
}

/// - Android: `FileType.image` = `ACTION_GET_CONTENT` con `image/*`, cioè la galleria o il
///   selettore foto di sistema. Il filtro per estensioni (`FileType.custom`) usa invece
///   `ACTION_OPEN_DOCUMENT`, cioè l'app «File», che su alcuni tablet manca o è disattivata.
///   Nessun permesso né voce nel manifest: si legge solo la foto scelta.
/// - Web e computer: finestra dei file con le sole estensioni ammesse.
///
/// Niente `compressionQuality`: su Android il plugin ricodifica la foto perdendo l'orientamento
/// EXIF (le foto verticali finirebbero ruotate).
class FilePickerImageSource implements ImagePickerSource {
  const FilePickerImageSource();

  @override
  Future<PickedImage?> pick() async {
    final gallery = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final file = await FilePicker.pickFile(
      dialogTitle: 'Scegli un\'immagine',
      type: gallery ? FileType.image : FileType.custom,
      allowedExtensions: gallery ? null : const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (file == null) return null;
    // dimensione dal risultato del selettore (nessuna lettura); i byte solo se serve
    return PickedImage.lazy(name: file.name, length: file.lengthSync(), read: file.readAsBytes);
  }
}

final imagePickerSourceProvider = Provider<ImagePickerSource>((ref) => const FilePickerImageSource());
