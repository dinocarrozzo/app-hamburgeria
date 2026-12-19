// Adattato da apps/customer/lib/core/link_opener.dart (piano Fase 3, C3): apre Google Maps e il
// telefono fuori dall'app, mai come condizione `canLaunchUrl` (Android 11: si prova e si gestisce il
// `false`).
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

abstract class LinkOpener {
  /// false se non si è aperto nulla. Non lancia mai.
  Future<bool> open(Uri uri);

  /// Copia un testo negli appunti. Non lancia mai.
  Future<void> copy(String text);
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

  @override
  Future<void> copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {}
  }
}

final linkOpenerProvider = Provider<LinkOpener>((ref) => const UrlLauncherLinkOpener());
