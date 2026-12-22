import 'package:admin/core/external_actions.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Registra le richieste al selettore senza aprire nulla.
class _RecordingPicker extends FilePickerPlatform {
  final List<(FileType, List<String>?)> requests = [];
  Object? error;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    requests.add((type, allowedExtensions));
    // La compressione del plugin su Android perde l'orientamento EXIF: mai attivarla.
    expect(compressionQuality, 0);
    if (error != null) throw error!;
    return null;
  }
}

void main() {
  late _RecordingPicker picker;

  setUp(() {
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = picker = _RecordingPicker();
    addTearDown(() => FilePickerPlatform.instance = previous);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  test('Android: galleria di sistema (FileType.image), nessuna estensione; null se annullato', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await const FilePickerImageSource().pick(), isNull);
    expect(picker.requests.single, (FileType.image, null));
  });

  test('computer: filtro per estensioni come prima', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await const FilePickerImageSource().pick();
    expect(picker.requests.single.$1, FileType.custom);
    expect(picker.requests.single.$2, ['jpg', 'jpeg', 'png', 'webp']);
  });

  test('un errore del selettore si propaga (lo mostra il campo foto)', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    picker.error = PlatformException(code: 'explorer_not_found');
    await expectLater(const FilePickerImageSource().pick(), throwsA(isA<PlatformException>()));
  });

  test('PickedImage in memoria: lunghezza e byte', () async {
    final p = PickedImage(bytes: Uint8List(3), name: 'a.jpg');
    expect((p.length, (await p.readAsBytes()).length), (3, 3));
  });
}
