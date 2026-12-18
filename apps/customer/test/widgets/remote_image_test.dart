// Le immagini (dati dal pannello) si caricano solo da https con un host, decodificate alla
// misura mostrata.
import 'package:customer/widgets/remote_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('isUsable: solo https con host', () {
    expect(RemoteImage.isUsable('https://cdn.esempio.it/a.jpg'), isTrue);
    expect(RemoteImage.isUsable('  https://cdn.esempio.it/a.jpg '), isTrue);
    for (final bad in [
      null,
      '',
      'http://cdn.esempio.it/a.jpg',
      'javascript:alert(1)',
      'file:///etc/passwd',
      'data:image/png;base64,AAAA',
      'https:///senza-host.jpg',
      'https:a.jpg',
      'ftp://cdn.esempio.it/a.jpg',
      '/storage/a.jpg',
    ]) {
      expect(RemoteImage.isUsable(bad), isFalse, reason: '$bad');
    }
  });

  testWidgets('indirizzo non ammesso: segnaposto, nessuna immagine di rete', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: RemoteImage(url: 'http://x.it/a.jpg', semanticLabel: 'Foto'),
      ),
    );
    expect(find.byKey(const Key('image-placeholder')), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('https: decodifica alla larghezza mostrata per la densità dello schermo', (t) async {
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      const MaterialApp(
        home: Center(
          child: RemoteImage(url: 'https://x.it/a.jpg', semanticLabel: 'Foto', width: 96, height: 96),
        ),
      ),
    );
    final image = t.widget<Image>(find.byType(Image));
    final provider = image.image as ResizeImage;
    expect(provider.width, 288);
  });
}
