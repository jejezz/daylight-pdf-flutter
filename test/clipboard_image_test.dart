import 'dart:io';
import 'dart:typed_data';

import 'package:daylight_pdf/viewer/clipboard_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Windows 클립보드처럼 알파 자리가 0인 32비트 BMP.
Uint8List windowsBitmap() {
  final image = img.Image(width: 4, height: 3, numChannels: 4)..clear(img.ColorRgba8(200, 30, 40, 0));
  return img.encodeBmp(image);
}

void main() {
  group('normalizeClipboardImage', () {
    test('PNG and JPEG pass through unchanged', () {
      final png = img.encodePng(img.Image(width: 2, height: 2));
      final jpg = img.encodeJpg(img.Image(width: 2, height: 2));
      expect(normalizeClipboardImage(png), same(png));
      expect(normalizeClipboardImage(jpg), same(jpg));
    });

    test('a Windows clipboard bitmap becomes an opaque PNG of the same colors', () {
      final out = normalizeClipboardImage(windowsBitmap())!;
      expect(out.sublist(1, 4), 'PNG'.codeUnits);
      final decoded = img.decodePng(out)!;
      expect((decoded.width, decoded.height), (4, 3));
      final pixel = decoded.getPixel(1, 1);
      expect((pixel.r, pixel.g, pixel.b), (200, 30, 40));
      expect(decoded.numChannels == 3 || pixel.a == 255, isTrue, reason: 'must not be transparent');
    });

    test('something that is not an image is refused', () {
      expect(normalizeClipboardImage(Uint8List.fromList('hello'.codeUnits)), isNull);
    });
  });

  group('readClipboardImage', () {
    test('image content comes first', () async {
      final png = img.encodePng(img.Image(width: 2, height: 2));
      final out = await readClipboardImage(image: () async => png, files: () async => fail('not asked'));
      expect(out, same(png));
    });

    test('without image content, the first copied image file is used', () async {
      final dir = Directory.systemTemp.createTempSync('clip');
      addTearDown(() => dir.deleteSync(recursive: true));
      final text = File(p.join(dir.path, 'notes.txt'))..writeAsStringSync('x');
      final png = File(p.join(dir.path, 'photo.PNG'))..writeAsBytesSync(img.encodePng(img.Image(width: 5, height: 5)));
      final out = await readClipboardImage(image: () async => null, files: () async => [text.path, png.path]);
      expect(img.decodePng(out!)!.width, 5);
    });

    test('nothing usable gives null', () async {
      expect(await readClipboardImage(image: () async => Uint8List(0), files: () async => ['a.txt']), isNull);
    });
  });
}
