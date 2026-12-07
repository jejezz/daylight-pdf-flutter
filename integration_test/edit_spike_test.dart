// 글자·그림 편집 시험 구현(lib/engine/editing/). 두 가지를 한다.
//   flutter test integration_test/edit_spike_test.dart -d windows
// 1) 시험 안에서 만든 PDF로 편집이 저장 뒤에도 남는지 확인한다.
// 2) 아래처럼 PDF를 주면 그 파일들을 고쳐 보고 보고서·전후 그림·고친 사본을 남긴다(원본은 건드리지 않는다).
//   flutter test integration_test/edit_spike_test.dart -d windows --dart-define=EDIT_PDFS=C:/a.pdf;C:/b.pdf --dart-define=EDIT_OUT=C:/out
import 'dart:io';
import 'dart:typed_data';

import 'package:daylight_pdf/engine/editing/pdfium_editor.dart';
import 'package:daylight_pdf/platform/pdf_fallback_fonts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

const _inputs = String.fromEnvironment('EDIT_PDFS');
const _outDir = String.fromEnvironment('EDIT_OUT');
const _scale = 2.0;

Uint8List _hangulFont() => File(r'C:\Windows\Fonts\malgun.ttf').existsSync()
    ? File(r'C:\Windows\Fonts\malgun.ttf').readAsBytesSync()
    : File('assets/fonts/GowunDodum-Regular.ttf').readAsBytesSync();

Uint8List _solid(int width, int height, int b, int g, int r) => Uint8List.fromList([
  for (var i = 0; i < width * height; i++) ...[b, g, r, 255],
]);

Future<PdfDocument> _open(Uint8List bytes) => PdfDocument.openData(
  bytes,
  sourceName: 'edit-${identityHashCode(bytes)}',
  maxSizeToCacheOnMemory: bytes.length + 1,
);

typedef _Bitmap = ({int width, int height, Uint8List pixels});

Future<_Bitmap> _render(PdfPage page) async {
  final image = await page.render(fullWidth: page.width * _scale, fullHeight: page.height * _scale);
  final _Bitmap out = (width: image!.width, height: image.height, pixels: Uint8List.fromList(image.pixels));
  image.dispose();
  return out;
}

/// 다른 픽셀 수를 [object] 영역(조금 넓힌) 안과 밖으로 나눠 센다. 밖이 0이 아니면 고치지 않은 곳이 달라진 것이다.
({int inside, int outside}) _diff(
  _Bitmap a,
  _Bitmap b,
  PageObjectInfo object,
  double pageHeight, {
  double extraRight = 0,
}) {
  var inside = 0, outside = 0;
  const pad = 6;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      final i = (y * a.width + x) * 4;
      var delta = 0;
      for (var c = 0; c < 3; c++) {
        delta += (a.pixels[i + c] - b.pixels[i + c]).abs();
      }
      if (delta <= 30) continue;
      final inBox =
          x >= object.left * _scale - pad &&
          x <= (object.right + extraRight) * _scale + pad &&
          y >= (pageHeight - object.top) * _scale - pad &&
          y <= (pageHeight - object.bottom) * _scale + pad;
      inBox ? inside++ : outside++;
    }
  }
  return (inside: inside, outside: outside);
}

void _savePng(_Bitmap bitmap, String path) {
  final image = img.Image.fromBytes(
    width: bitmap.width,
    height: bitmap.height,
    bytes: bitmap.pixels.buffer,
    order: img.ChannelOrder.bgra,
    numChannels: 4,
  );
  File(path).writeAsBytesSync(img.encodePng(image));
}

Future<Uint8List> _sample() async {
  final font = pw.Font.ttf(File('assets/fonts/GowunDodum-Regular.ttf').readAsBytesSync().buffer.asByteData());
  final picture = img.Image(width: 40, height: 40)..clear(img.ColorRgb8(30, 90, 200));
  final doc = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(400, 400),
        build: (_) => pw.Stack(
          children: [
            pw.Positioned(
              left: 0,
              top: 0,
              child: pw.Text('Hello report', style: pw.TextStyle(font: font, fontSize: 20)),
            ),
            pw.Positioned(
              left: 0,
              top: 60,
              child: pw.Text('Second line', style: pw.TextStyle(font: font, fontSize: 20)),
            ),
            pw.Positioned(left: 0, top: 120, child: pw.Image(pw.MemoryImage(img.encodePng(picture)), width: 80)),
          ],
        ),
      ),
    );
  return doc.save();
}

String _allText(List<PageObjectInfo> objects) => objects.map((o) => o.text).join(' ');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('text and image edits survive saving', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      await installPdfFallbackFonts();
      final doc = await _open(await _sample());
      expect(await PdfiumEditor.editability(doc), (modifyAllowed: true, signatures: 0));

      final before = await PdfiumEditor.listObjects(doc, 0);
      final texts = before.where((o) => o.kind == PageObjectKind.text).toList();
      final image = before.firstWhere((o) => o.kind == PageObjectKind.image);
      final first = texts.firstWhere((o) => o.text.contains('Hello'));
      final second = texts.firstWhere((o) => o.text.contains('Second') || o.text.contains('line'));

      await PdfiumEditor.apply(doc, [
        RefontTextEdit(0, first.index, '바뀐 제목 é 123', _hangulFont()),
        RemoveObjectEdit(0, second.index),
        MoveObjectEdit(0, image.index, dx: 100, scale: 2),
        AddImageEdit(0, _solid(10, 10, 0, 0, 255), 10, 10, x: 300, y: 20, boxWidth: 50, boxHeight: 50),
        AddTextEdit(0, '새 글자 상자', _hangulFont(), x: 20, y: 40, size: 18),
      ]);
      final saved = await doc.encodePdf();
      await doc.dispose();

      final reopened = await _open(saved);
      final after = await PdfiumEditor.listObjects(reopened, 0);
      expect(_allText(after), contains('바뀐 제목 é 123'));
      expect(_allText(after), contains('새 글자 상자'));
      expect(_allText(after), isNot(contains(second.text)));
      final images = after.where((o) => o.kind == PageObjectKind.image).toList();
      expect(images, hasLength(2));
      final moved = images.reduce((a, b) => a.left < b.left ? a : b);
      expect(moved.left, closeTo(image.left + 100, 0.5));
      expect(moved.right - moved.left, closeTo((image.right - image.left) * 2, 0.5));

      // 그림 내용 바꾸기: 화면에 새 색(초록)이 나온다.
      await PdfiumEditor.apply(reopened, [ReplaceImageEdit(0, moved.index, _solid(4, 4, 0, 255, 0), 4, 4)]);
      final bitmap = await _render(reopened.pages.first);
      final x = ((moved.left + moved.right) / 2 * _scale).round();
      final y = ((400 - (moved.bottom + moved.top) / 2) * _scale).round();
      final at = (y * bitmap.width + x) * 4;
      expect([bitmap.pixels[at], bitmap.pixels[at + 1], bitmap.pixels[at + 2]], [0, 255, 0]);
      await reopened.dispose();
    });
  });

  testWidgets('report on given PDFs', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      await installPdfFallbackFonts();
      final out = Directory(_outDir.isEmpty ? p.join(Directory.systemTemp.path, 'daylight_pdf_edit') : _outDir)
        ..createSync(recursive: true);
      final report = StringBuffer();
      for (final path in _inputs.split(';').where((s) => s.isNotEmpty)) {
        await _report(path, out.path, report);
      }
      File(p.join(out.path, 'report.txt')).writeAsStringSync(report.toString());
      // ignore: avoid_print
      print('$report\n-> ${out.path}');
    });
  }, skip: _inputs.isEmpty);
}

Future<void> _report(String path, String out, StringBuffer report) async {
  final name = p.basenameWithoutExtension(path);
  final bytes = File(path).readAsBytesSync();
  final font = _hangulFont();
  final doc = await _open(bytes);
  final rights = await PdfiumEditor.editability(doc);
  report
    ..writeln('=== $name: ${bytes.length} bytes, ${doc.pages.length} pages ===')
    ..writeln('modify allowed: ${rights.modifyAllowed}, signatures: ${rights.signatures}');

  final objects = await PdfiumEditor.listObjects(doc, 0);
  final counts = {for (final k in PageObjectKind.values) k.name: objects.where((o) => o.kind == k).length}
    ..removeWhere((_, n) => n == 0);
  report.writeln('page 1 objects: $counts');
  for (final o in objects.where((o) => o.kind == PageObjectKind.text).take(40)) {
    report.writeln(
      '  #${o.index} "${o.text}" ${o.fontName} ${o.fontSize.toStringAsFixed(1)}'
      '${o.fontEmbedded ? '' : ' (not embedded)'}${o.invisible ? ' (invisible)' : ''}',
    );
  }
  final original = await _render(doc.pages.first);
  _savePng(original, p.join(out, '$name-0-original.png'));
  await doc.dispose();

  final texts = objects.where((o) => o.kind == PageObjectKind.text && !o.invisible && o.text.trim().length > 1).toList()
    ..sort((a, b) => b.text.length.compareTo(a.text.length));
  final images = objects.where((o) => o.kind == PageObjectKind.image).toList();

  Future<void> attempt(String label, PageObjectInfo target, PageEdit edit, {String? expected}) async {
    final doc = await _open(bytes);
    try {
      await PdfiumEditor.apply(doc, [edit]);
      final saved = await doc.encodePdf();
      final reopened = await _open(saved);
      final after = await _render(reopened.pages.first);
      // 옮기기는 옮겨 간 자리도 "안"으로 친다.
      final moveX = edit is MoveObjectEdit ? edit.dx : 0.0;
      final diff = _diff(original, after, target, reopened.pages.first.height, extraRight: moveX);
      var line = '$label: size ${saved.length - bytes.length >= 0 ? '+' : ''}${saved.length - bytes.length}';
      line += ', changed pixels inside ${diff.inside} / outside ${diff.outside}';
      if (expected != null) {
        final objects = await PdfiumEditor.listObjects(reopened, 0);
        final at = objects.indexWhere((o) => o.text == expected);
        line += at < 0 ? ', text MISMATCH "${objects[target.index].text}"' : ', text ok';
        if (at >= 0 && at != target.index) line += ', draw order moved ${target.index} -> $at of ${objects.length}';
      }
      report.writeln(line);
      File(p.join(out, '$name-$label.pdf')).writeAsBytesSync(saved);
      _savePng(after, p.join(out, '$name-$label.png'));
      await reopened.dispose();
    } catch (e) {
      report.writeln('$label: FAILED $e');
    } finally {
      await doc.dispose();
    }
  }

  // 글자 객체마다 같은 글자를 다시 써 본다. 글자가 같게 읽혀도 모양이 깨질 수 있어 화면을 비교한다.
  final broken = <String, int>{}, total = <String, int>{};
  for (final target in objects.where((o) => o.kind == PageObjectKind.text && o.text.trim().isNotEmpty)) {
    final doc = await _open(bytes);
    await PdfiumEditor.apply(doc, [SetTextEdit(0, target.index, target.text)]);
    final reopened = await _open(await doc.encodePdf());
    final after = await _render(reopened.pages.first);
    final diff = _diff(original, after, target, reopened.pages.first.height);
    total.update(target.fontName, (n) => n + 1, ifAbsent: () => 1);
    if (diff.inside + diff.outside > 0) {
      broken.update(target.fontName, (n) => n + 1, ifAbsent: () => 1);
      report.writeln('  rewrite changes #${target.index} "${target.text}": ${diff.inside} / ${diff.outside}');
      _savePng(after, p.join(out, '$name-rewrite-${target.index}.png'));
    }
    await reopened.dispose();
    await doc.dispose();
  }
  for (final font in total.keys) {
    report.writeln('0-rewrite-each $font: ${broken[font] ?? 0} of ${total[font]} changed');
  }

  if (texts.isNotEmpty) {
    final target = texts.first;
    final reversed = String.fromCharCodes(target.text.runes.toList().reversed);
    const fresh = '새글 Zq7 홿';
    // 같은 글자를 다시 쓰기: 쪽 내용을 다시 쓰는 것만으로 무엇이 달라지는지 본다.
    await attempt('1-same-text', target, SetTextEdit(0, target.index, target.text), expected: target.text);
    await attempt('2-reorder', target, SetTextEdit(0, target.index, reversed), expected: reversed);
    await attempt('3-new-chars', target, SetTextEdit(0, target.index, fresh), expected: fresh);
    await attempt('4-refont', target, RefontTextEdit(0, target.index, fresh, font), expected: fresh);
  }
  if (images.isNotEmpty) {
    await attempt('5-image-move', images.first, MoveObjectEdit(0, images.first.index, dx: 20));
    await attempt('6-image-remove', images.first, RemoveObjectEdit(0, images.first.index));
  }
  report.writeln();
}
