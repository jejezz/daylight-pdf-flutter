// 기존 글자 고치기: PDF가 가리키는 글꼴을 이 컴퓨터에서 찾아 같은 글꼴로 줄을 다시 쓴다.
//   flutter test integration_test/text_edit_test.dart -d windows
// PDF를 주면 첫 쪽의 줄마다 "같은 글자를 같은 글꼴로 다시 쓰기"를 해 보고 보고서·전후 그림을 남긴다(원본은 그대로).
//   ... --dart-define=EDIT_PDFS=C:/a.pdf;C:/b.pdf --dart-define=EDIT_OUT=C:/out
import 'dart:io';
import 'dart:typed_data';

import 'package:daylight_pdf/engine/editing/pdfium_editor.dart';
import 'package:daylight_pdf/engine/editing/stamp.dart';
import 'package:daylight_pdf/engine/editing/text_lines.dart';
import 'package:daylight_pdf/platform/pdf_fallback_fonts.dart';
import 'package:daylight_pdf/platform/system_fonts.dart';
import 'package:daylight_pdf/viewer/annotation_state.dart';
import 'package:daylight_pdf/viewer/page_edit_state.dart';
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

Future<PdfDocument> _open(Uint8List bytes) =>
    PdfDocument.openData(bytes, sourceName: 't-${identityHashCode(bytes)}', maxSizeToCacheOnMemory: bytes.length + 1);

typedef _Bitmap = ({int width, int height, Uint8List pixels});

Future<_Bitmap> _render(PdfDocument doc) async {
  final page = doc.pages.first;
  final image = await page.render(fullWidth: page.width * _scale, fullHeight: page.height * _scale);
  final _Bitmap out = (width: image!.width, height: image.height, pixels: Uint8List.fromList(image.pixels));
  image.dispose();
  return out;
}

/// 바뀐 픽셀 수: [box](PDF 좌표, 조금 넓힘) 안과 밖.
({int inside, int outside}) _diff(_Bitmap a, _Bitmap b, Box box, double pageHeight) {
  var inside = 0, outside = 0;
  const pad = 4.0;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      final i = (y * a.width + x) * 4;
      var delta = 0;
      for (var c = 0; c < 3; c++) {
        delta += (a.pixels[i + c] - b.pixels[i + c]).abs();
      }
      if (delta <= 60) continue;
      final px = x / _scale, py = pageHeight - y / _scale;
      final inBox = px >= box.left - pad && px <= box.right + pad && py >= box.bottom - pad && py <= box.top + pad;
      inBox ? inside++ : outside++;
    }
  }
  return (inside: inside, outside: outside);
}

int _ink(_Bitmap a, Box box, double pageHeight) {
  var n = 0;
  for (var y = ((pageHeight - box.top) * _scale).floor(); y < (pageHeight - box.bottom) * _scale; y++) {
    for (var x = (box.left * _scale).floor(); x < box.right * _scale; x++) {
      if (x < 0 || y < 0 || x >= a.width || y >= a.height) continue;
      final i = (y * a.width + x) * 4;
      if (a.pixels[i] + a.pixels[i + 1] + a.pixels[i + 2] < 384) n++;
    }
  }
  return n;
}

/// 첫 줄(쪽 위 80pt 안)에서 글자가 찍힌 범위(픽셀).
({int left, int top, int bottom}) _extent(_Bitmap a) {
  var left = a.width, top = a.height, bottom = -1;
  for (var y = 0; y < 80 * _scale; y++) {
    for (var x = 0; x < a.width; x++) {
      final i = (y * a.width + x) * 4;
      if (a.pixels[i] + a.pixels[i + 1] + a.pixels[i + 2] >= 384) continue;
      if (x < left) left = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
    }
  }
  return (left: left, top: top, bottom: bottom);
}

void _savePng(_Bitmap bitmap, String path) => File(path).writeAsBytesSync(
  img.encodePng(
    img.Image.fromBytes(
      width: bitmap.width,
      height: bitmap.height,
      bytes: bitmap.pixels.buffer,
      order: img.ChannelOrder.bgra,
      numChannels: 4,
    ),
  ),
);

/// [line]을 [text]로 바꾼 PDF.
Future<Uint8List> _replace(Uint8List bytes, TextLine line, String text, Uint8List font) async {
  final stamp = await lineStamp(text, font: font, size: line.size, color: line.color);
  final doc = await _open(bytes);
  try {
    await PdfiumEditor.apply(doc, [
      for (final i in line.indices) RemoveObjectEdit(line.page, i),
      StampEdit(line.page, stamp.pdf, stampOnBaseline(line.origin, stamp.baseline)),
    ]);
    return await doc.encodePdf();
  } finally {
    await doc.dispose();
  }
}

Future<List<TextLine>> _lines(Uint8List bytes) async {
  final doc = await _open(bytes);
  try {
    return textLines(0, await PdfiumEditor.listObjects(doc, 0));
  } finally {
    await doc.dispose();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('installed fonts are found and PDF font names map to them', (tester) async {
    await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      final fonts = await systemFonts();
      // ignore: avoid_print
      print('${fonts.length} fonts in ${watch.elapsedMilliseconds} ms');
      expect(fonts, isNotEmpty);
      if (!Platform.isWindows) return;
      expect(matchPdfFont(fonts, 'BCDEEE+MalgunGothic')?.path.toLowerCase(), endsWith('malgun.ttf'));
      expect(matchPdfFont(fonts, 'AAAAAA+MalgunGothicBold')?.path.toLowerCase(), endsWith('malgunbd.ttf'));
      expect(matchPdfFont(fonts, 'BCDGEE+TimesNewRomanPSMT')?.path.toLowerCase(), endsWith('times.ttf'));
      expect(matchPdfFont(fonts, 'Arial,Bold')?.fullName, 'Arial Bold');
      // 모음(.ttc) 속 글꼴도 떼어 내 쓸 수 있다
      final inCollection = fonts.firstWhere((f) => f.collection && f.localName != null);
      final bytes = await loadFontBytes(inCollection);
      expect(missingCharacters(bytes, latinFallback: false)('가나다'), '', reason: '$inCollection');
    });
  });

  testWidgets('a line split into pieces is edited as one, in the same font, touching nothing else', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      await installPdfFallbackFonts();
      final malgun = File(r'C:\Windows\Fonts\malgun.ttf');
      if (!malgun.existsSync()) return;
      final face = pw.Font.ttf(malgun.readAsBytesSync().buffer.asByteData());
      final style = pw.TextStyle(font: face, fontSize: 16);
      final doc = pw.Document()
        ..addPage(
          pw.Page(
            pageFormat: const PdfPageFormat(500, 300),
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Stack(
              children: [
                pw.Positioned(left: 40, top: 40, child: pw.Text('분기 보고서 Quar', style: style)),
                pw.Positioned(left: 156.5, top: 40, child: pw.Text('terly', style: style)),
                pw.Positioned(left: 40, top: 100, child: pw.Text('Second line stays', style: style)),
              ],
            ),
          ),
        );
      final bytes = await doc.save();
      final lines = await _lines(bytes);
      expect(lines.map((l) => l.text), ['분기 보고서 Quarterly', 'Second line stays']);
      final line = lines.first;
      expect(line.indices.length, greaterThanOrEqualTo(2), reason: 'it was drawn in pieces');
      expect(line.size, closeTo(16, 0.5));

      final fonts = await systemFonts();
      final match = matchPdfFont(fonts, line.fontName);
      expect(match?.path.toLowerCase(), endsWith('malgun.ttf'), reason: line.fontName);
      final edited = await _replace(bytes, line, '수정한 제목 Edited', await loadFontBytes(match!));

      final before = await _open(bytes), after = await _open(edited);
      final diff = _diff(await _render(before), await _render(after), line.box, 300);
      expect(diff.outside, 0, reason: 'the second line must not change');
      expect(diff.inside, greaterThan(100));
      final text = (await after.pages.first.loadText())!.fullText;
      expect(text, contains('수정한 제목 Edited'));
      expect(text, isNot(contains('Quar')));
      expect(edited.length - bytes.length, lessThan(80000), reason: 'only the used glyphs are added');
      // 같은 글자를 다시 쓰면 같은 기준선·같은 높이·같은 시작점에 그려진다. 조각 사이 간격은 원래 문서의 배치라
      // 다를 수 있으므로(시험 문서도 조각을 손으로 놓았다) 글자가 찍힌 행과 왼쪽 끝만 비교한다.
      final same = await _open(await _replace(bytes, line, line.text, await loadFontBytes(match)));
      final a = _extent(await _render(before)), b = _extent(await _render(same));
      expect((b.top - a.top).abs(), lessThanOrEqualTo(1), reason: '$a / $b');
      expect((b.bottom - a.bottom).abs(), lessThanOrEqualTo(1), reason: '$a / $b');
      expect((b.left - a.left).abs(), lessThanOrEqualTo(1), reason: '$a / $b');
      for (final d in [before, after, same]) {
        await d.dispose();
      }
    });
  });

  testWidgets('an edited line can be edited again, and the file keeps only the latest version', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final malgun = File(r'C:\Windows\Fonts\malgun.ttf');
      if (!malgun.existsSync()) return;
      final font = malgun.readAsBytesSync();
      final style = pw.TextStyle(font: pw.Font.ttf(font.buffer.asByteData()), fontSize: 16);
      final original =
          await (pw.Document()..addPage(
                pw.Page(
                  pageFormat: const PdfPageFormat(500, 300),
                  margin: pw.EdgeInsets.zero,
                  build: (_) => pw.Stack(
                    children: [
                      pw.Positioned(left: 40, top: 40, child: pw.Text('분기 보고서 Quarterly', style: style)),
                      pw.Positioned(left: 40, top: 100, child: pw.Text('Second line stays', style: style)),
                    ],
                  ),
                ),
              ))
              .save();
      // 첫 줄 안의 한 점 (쪽 높이 300, 위에서 40pt, 16pt 글자)
      const x = 60.0, y = 300 - 40 - 8.0;

      /// [bytes]를 열어 첫 줄을 [times]번 고치고 저장한 결과.
      Future<Uint8List> edit(Uint8List bytes, String text, {int times = 1, void Function(TextLine)? check}) async {
        final doc = await _open(bytes);
        try {
          final edits = PageEditState(AnnotationState());
          await edits.load(doc, 0);
          for (var i = 0; i < times; i++) {
            final line = edits.lineAt(0, x, y);
            expect(line, isNotNull, reason: 'edit #$i: the line must be found again');
            check?.call(line!);
            final stamp = await lineStamp('$text $i', font: font, size: line!.size, color: line.color);
            await edits.replaceLine(doc, line, stamp);
          }
          expect(edits.lines(0), hasLength(2));
          return await edits.export(doc);
        } finally {
          await doc.dispose();
        }
      }

      final first = (await _lines(original)).first;
      void sameAsFirst(TextLine line) {
        expect(line.size, closeTo(first.size, 0.3));
        expect(line.origin.e, closeTo(first.origin.e, 0.5));
        expect(line.origin.f, closeTo(first.origin.f, 0.5), reason: 'same baseline');
        expect(
          matchPdfFont([
            const SystemFont(
              path: 'malgun.ttf',
              offset: 0,
              collection: false,
              family: 'Malgun Gothic',
              fullName: 'Malgun Gothic',
              postScript: 'MalgunGothic',
            ),
          ], line.fontName),
          isNotNull,
          reason: line.fontName,
        );
      }

      // 한 번 열어 같은 줄을 20번 고쳐도 저장 파일에는 마지막 것만 남는다
      final once = await edit(original, 'Edited');
      final twenty = await edit(
        original,
        'Edited',
        times: 20,
        check: (l) {
          if (l.indices.length == 1 && l.text.startsWith('Edited')) sameAsFirst(l);
        },
      );
      final twentyLines = await _lines(twenty);
      expect(twentyLines.map((l) => l.text), unorderedEquals(['Edited 19', 'Second line stays']));
      // 저장 → 다시 열기 → 고치기를 되풀이해도 늘지 않는다
      final sizes = [original.length, once.length];
      var bytes = once;
      for (var i = 0; i < 5; i++) {
        bytes = await edit(bytes, 'Cycle', check: sameAsFirst);
        sizes.add(bytes.length);
      }
      // ignore: avoid_print
      print(
        'sizes: original ${sizes[0]}, once ${sizes[1]}, twenty in one session ${twenty.length}, cycles ${sizes.skip(2)}',
      );
      expect((twenty.length - once.length).abs(), lessThan(3000), reason: 'old versions must not stay in the file');
      for (final size in sizes.skip(2)) {
        expect((size - once.length).abs(), lessThan(3000), reason: 'sizes $sizes');
      }
      final last = await _lines(bytes);
      expect(last.where((l) => l.text == 'Cycle 0'), hasLength(1));
      expect(last.any((l) => l.text.contains('Edited')), isFalse);
    });
  });

  testWidgets('report on given PDFs', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      await installPdfFallbackFonts();
      final out = Directory(_outDir.isEmpty ? p.join(Directory.systemTemp.path, 'daylight_pdf_text_edit') : _outDir)
        ..createSync(recursive: true);
      final fonts = await systemFonts();
      final report = StringBuffer();
      for (final path in _inputs.split(';').where((s) => s.isNotEmpty)) {
        final name = p.basenameWithoutExtension(path);
        final bytes = File(path).readAsBytesSync();
        final original = await _open(bytes);
        final before = await _render(original);
        final height = original.pages.first.height;
        await original.dispose();
        _savePng(before, p.join(out.path, '$name-0-original.png'));
        report.writeln('=== $name');
        var n = 0;
        for (final line in await _lines(bytes)) {
          n++;
          final match = matchPdfFont(fonts, line.fontName);
          var row =
              '#$n "${line.text}" ${line.fontName} ${line.size.toStringAsFixed(1)}pt '
              '${line.indices.length} pieces -> ${match?.fullName ?? 'NO MATCH'}';
          if (match != null) {
            final font = await loadFontBytes(match);
            final missing = missingCharacters(font, latinFallback: false)(line.text);
            if (missing.isNotEmpty) {
              row += ', missing "$missing"';
            } else {
              final edited = await _open(await _replace(bytes, line, line.text, font));
              final after = await _render(edited);
              await edited.dispose();
              final diff = _diff(before, after, line.box, height);
              final ink = _ink(before, line.box, height);
              row += ', rewrite changed ${diff.inside}/$ink inside, ${diff.outside} outside';
              if (diff.inside > ink ~/ 4 || diff.outside > 0) _savePng(after, p.join(out.path, '$name-line$n.png'));
            }
          }
          report.writeln(row);
        }
        // 한 줄을 새 글자로 바꿔 본 결과
        final lines = await _lines(bytes);
        final target = lines.firstWhere((l) => matchPdfFont(fonts, l.fontName) != null, orElse: () => lines.first);
        final match = matchPdfFont(fonts, target.fontName);
        if (match != null) {
          const text = '고친 문장 Edited line 123';
          final font = await loadFontBytes(match);
          if (missingCharacters(font, latinFallback: false)(text).isEmpty) {
            final edited = await _replace(bytes, target, text, font);
            File(p.join(out.path, '$name-edited.pdf')).writeAsBytesSync(edited);
            final doc = await _open(edited);
            _savePng(await _render(doc), p.join(out.path, '$name-edited.png'));
            report.writeln('edited "${target.text}" -> "$text": size +${edited.length - bytes.length}');
            await doc.dispose();
          }
        }
        report.writeln();
      }
      File(p.join(out.path, 'report.txt')).writeAsStringSync(report.toString());
      // ignore: avoid_print
      print('$report-> ${out.path}');
    });
  }, skip: _inputs.isEmpty);
}
