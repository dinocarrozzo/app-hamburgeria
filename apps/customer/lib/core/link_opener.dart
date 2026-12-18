// Adattato da apps/admin/lib/core/external_actions.dart (LinkOpener; piano Fase 2, D1).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// Apre un collegamento esterno (attribuzione della mappa) nel browser o nell'app predefinita.
abstract class LinkOpener {
  /// false se non si è aperto nulla. Non lancia mai.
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
