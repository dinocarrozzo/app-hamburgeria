import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

enum ShareOutcome {
  /// Il rider ha scelto dove mandarlo (o il sistema non sa dirlo).
  shared,

  /// Il rider ha chiuso il foglio senza scegliere: non è un errore.
  dismissed,

  /// Il foglio non si è aperto.
  failed,
}

/// Consegna un testo all'utente con il foglio di condivisione di sistema (messaggi, email, ...).
/// Solo testo semplice, solo su richiesta del rider (decisions §35).
abstract class TextSharer {
  /// Non lancia mai.
  Future<ShareOutcome> share({required String subject, required String text});
}

class SharePlusTextSharer implements TextSharer {
  const SharePlusTextSharer();

  @override
  Future<ShareOutcome> share({
    required String subject,
    required String text,
  }) async {
    try {
      final result = await SharePlus.instance.share(
        ShareParams(text: text, subject: subject),
      );
      return result.status == ShareResultStatus.dismissed
          ? ShareOutcome.dismissed
          : ShareOutcome.shared;
    } catch (_) {
      return ShareOutcome.failed;
    }
  }
}

final textSharerProvider = Provider<TextSharer>(
  (ref) => const SharePlusTextSharer(),
);
