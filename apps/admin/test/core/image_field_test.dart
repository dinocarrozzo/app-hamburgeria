import 'dart:async';
import 'dart:math';

import 'package:admin/core/external_actions.dart';
import 'package:admin/core/image_field.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../promotions/promotions_fakes.dart' show FakeImagePicker, key;

const uploadedUrl = 'https://example.supabase.co/x.png';

class _Host extends StatefulWidget {
  const _Host({this.initial, required this.upload});

  final String? initial;
  final Future<String> Function(Uint8List, String) upload;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late String? url = widget.initial;
  bool busy = false;

  @override
  Widget build(BuildContext context) => Column(children: [
        Text('url=$url busy=$busy'),
        ImageField(
          url: url,
          upload: widget.upload,
          onChanged: (u) => setState(() => url = u),
          onBusyChanged: (b) => setState(() => busy = b),
        ),
      ]);
}

void main() {
  late List<(Uint8List, String)> uploads;
  late FakeImagePicker images;

  Future<void> pump(WidgetTester tester, {String? initial, Future<String> Function(Uint8List, String)? upload}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [imagePickerSourceProvider.overrideWithValue(images)],
      child: MaterialApp(
        home: Scaffold(
          body: _Host(
            initial: initial,
            upload: upload ??
                (b, e) async {
                  uploads.add((b, e));
                  return uploadedUrl;
                },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.tap(key(k));
    await tester.pumpAndSettle();
  }

  setUp(() {
    uploads = [];
    images = FakeImagePicker(PickedImage(bytes: Uint8List.fromList([1, 2, 3]), name: 'Foto.PNG'));
  });

  testWidgets('foto scelta: caricata, anteprima e «Rimuovi»', (tester) async {
    await pump(tester);
    expect(find.text('Scegli foto'), findsOneWidget);
    await tap(tester, 'upload-image');
    expect(uploads.single.$2, 'png');
    expect(find.text('url=$uploadedUrl busy=false'), findsOneWidget);
    expect(key('image-preview'), findsOneWidget);
    await tap(tester, 'remove-image');
    expect(find.text('url=null busy=false'), findsOneWidget);
    expect(key('image-preview'), findsNothing);
  });

  testWidgets('riga e pulsanti: bersagli di tocco di almeno 48 px; tutta la riga apre la galleria', (tester) async {
    await pump(tester);
    final row = tester.getRect(key('upload-image'));
    expect(row.height, greaterThanOrEqualTo(72));
    expect(row.width, greaterThan(400));
    await tester.tapAt(row.topLeft + const Offset(12, 12));
    await tester.pumpAndSettle();
    expect(images.calls, 1);
    expect(tester.getSize(key('change-image')).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(key('remove-image')).height, greaterThanOrEqualTo(48));
  });

  testWidgets('toccando l\'anteprima o «Cambia foto» si sceglie un\'altra foto', (tester) async {
    await pump(tester, initial: 'https://altro.it/vecchia.jpg');
    await tap(tester, 'image-preview');
    expect(images.calls, 1);
    await tap(tester, 'change-image');
    expect(images.calls, 2);
    expect(uploads, hasLength(2));
  });

  testWidgets('annullato: resta la foto di prima, nessun messaggio', (tester) async {
    images.result = null;
    await pump(tester, initial: 'https://altro.it/vecchia.jpg');
    await tap(tester, 'change-image');
    expect(find.text('url=https://altro.it/vecchia.jpg busy=false'), findsOneWidget);
    expect(key('image-error'), findsNothing);
  });

  testWidgets('la galleria non si apre: messaggio chiaro, poi si può riprovare', (tester) async {
    images.error = PlatformException(code: 'explorer_not_found', message: 'No activity');
    await pump(tester);
    await tap(tester, 'upload-image');
    expect(find.textContaining('Impossibile aprire la galleria'), findsOneWidget);
    expect(find.textContaining('No activity'), findsNothing);
    images.error = null;
    await tap(tester, 'upload-image');
    expect(key('image-error'), findsNothing);
    expect(uploads, hasLength(1));
  });

  testWidgets('doppio tocco mentre la galleria è aperta: una sola apertura', (tester) async {
    images.gate = Completer();
    await pump(tester);
    await tester.tap(key('upload-image'));
    await tester.pump();
    await tester.tap(key('upload-image'));
    await tester.pump();
    expect(images.calls, 1);
    images.gate!.complete();
    await tester.pumpAndSettle();
    expect(uploads, hasLength(1));
  });

  testWidgets('formato errato e file troppo grande: messaggio, nessun caricamento', (tester) async {
    await pump(tester);
    images.result = PickedImage(bytes: Uint8List(10), name: 'a.heic');
    await tap(tester, 'upload-image');
    expect(find.text('Formato non ammesso: usa JPG, PNG o WEBP'), findsOneWidget);
    images.result = PickedImage.lazy(name: 'a.jpg', length: 41 * 1024 * 1024, read: () async => fail('letto'));
    await tap(tester, 'upload-image');
    expect(find.text('Foto troppo grande per essere elaborata (massimo 40 MB)'), findsOneWidget);
    expect(uploads, isEmpty);
  });

  testWidgets('nome senza estensione (alcune gallerie): il formato si ricava dal contenuto', (tester) async {
    await pump(tester);
    images.result = PickedImage(bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]), name: '1000012345');
    await tap(tester, 'upload-image');
    expect(uploads.single.$2, 'jpg');
    images.result = PickedImage(bytes: Uint8List.fromList([1, 2, 3, 4]), name: '1000012345');
    await tap(tester, 'change-image');
    expect(find.text('Formato non ammesso: usa JPG, PNG o WEBP'), findsOneWidget);
    expect(uploads, hasLength(1));
  });

  testWidgets('caricamento in corso segnalato; caricamento fallito: messaggio', (tester) async {
    final gate = Completer<String>();
    await pump(tester, upload: (_, _) => gate.future);
    await tester.tap(key('upload-image'));
    await tester.pump();
    await tester.pump();
    expect(find.text('url=null busy=true'), findsOneWidget);
    expect(find.text('Caricamento…'), findsOneWidget);
    gate.completeError(Exception('rete'));
    await tester.pumpAndSettle();
    expect(find.text('url=null busy=false'), findsOneWidget);
    expect(find.text('Operazione non riuscita. Riprova.'), findsOneWidget);
  });

  testWidgets('foto grande: «Sto preparando la foto…», poi caricata rimpicciolita in jpg', (tester) async {
    final big = img.Image(width: 3000, height: 2000);
    final rnd = Random(3);
    for (final p in big) {
      p
        ..r = rnd.nextInt(256)
        ..g = rnd.nextInt(256)
        ..b = rnd.nextInt(256);
    }
    final bytes = Uint8List.fromList(img.encodePng(big));
    expect(bytes.length, greaterThan(2 * 1024 * 1024));
    images.result = PickedImage(bytes: bytes, name: 'IMG_0001.png');
    await pump(tester);
    await tester.tap(key('upload-image'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Sto preparando la foto…'), findsOneWidget);
    // l'isolate gira fuori dal tempo finto dei test: si attende davvero
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 5)));
    await tester.pumpAndSettle();
    expect(uploads, hasLength(1));
    expect(uploads.single.$2, 'jpg');
    expect(uploads.single.$1.length, lessThanOrEqualTo(1536 * 1024));
    expect(key('image-error'), findsNothing);
  });

  testWidgets('file corrotto e grande: messaggio chiaro, nessun caricamento', (tester) async {
    images.result = PickedImage(bytes: Uint8List(3 * 1024 * 1024), name: 'rotta.jpg');
    await pump(tester);
    await tester.tap(key('upload-image'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 2)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Non riesco a leggere la foto'), findsOneWidget);
    expect(uploads, isEmpty);
    expect(find.text('Sto preparando la foto…'), findsNothing);
  });
}
