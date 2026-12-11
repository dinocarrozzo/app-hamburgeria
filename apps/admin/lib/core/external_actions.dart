import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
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

/// Immagine scelta dal dispositivo.
class PickedImage {
  const PickedImage({required this.bytes, required this.name});

  final Uint8List bytes;
  final String name;
}

/// Sceglie un'immagine (galleria/file del tablet o del computer). Nessun permesso: su Android
/// usa il selettore di sistema.
abstract class ImagePickerSource {
  /// null se l'utente annulla.
  Future<PickedImage?> pick();
}

class FilePickerImageSource implements ImagePickerSource {
  const FilePickerImageSource();

  @override
  Future<PickedImage?> pick() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Scegli un\'immagine',
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
    );
    if (file == null) return null;
    return PickedImage(bytes: await file.readAsBytes(), name: file.name);
  }
}

final imagePickerSourceProvider = Provider<ImagePickerSource>((ref) => const FilePickerImageSource());
