import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

/// Nome del file con i dati del cliente (piano E4).
const exportFileName = 'i-miei-dati-hamburgeria.json';

/// JSON leggibile (rientrato) di `export_my_data`, in UTF-8.
Uint8List exportBytes(Map<String, dynamic> data) =>
    Uint8List.fromList(utf8.encode(const JsonEncoder.withIndent('  ').convert(data)));

/// Consegna un file all'utente: foglio di condivisione di sistema (Android, iOS), download
/// sul web.
abstract class DataSharer {
  /// false se l'utente ha chiuso il foglio senza scegliere (non è un errore).
  Future<bool> share({required String fileName, required Uint8List bytes, required String mimeType});
}

class SharePlusDataSharer implements DataSharer {
  const SharePlusDataSharer();

  @override
  Future<bool> share({required String fileName, required Uint8List bytes, required String mimeType}) async {
    final result = await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: mimeType, name: fileName)],
      fileNameOverrides: [fileName],
      subject: 'I miei dati',
      // web senza Web Share API: il browser scarica il file
      downloadFallbackEnabled: true,
    ));
    return result.status != ShareResultStatus.dismissed;
  }
}

final dataSharerProvider = Provider<DataSharer>((ref) => const SharePlusDataSharer());
