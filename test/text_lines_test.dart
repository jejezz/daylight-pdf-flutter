import 'package:daylight_pdf/engine/editing/pdfium_editor.dart';
import 'package:daylight_pdf/engine/editing/text_lines.dart';
import 'package:daylight_pdf/platform/system_fonts.dart';
import 'package:flutter_test/flutter_test.dart';

PageObjectInfo piece(
  int index,
  String text,
  double x,
  double y,
  double width, {
  double size = 12,
  String font = 'ABCDEF+MalgunGothic',
}) => PageObjectInfo(
  index: index,
  kind: PageObjectKind.text,
  left: x,
  bottom: y - size * 0.2,
  right: x + width,
  top: y + size * 0.8,
  text: text,
  fontName: font,
  fontSize: size,
  matrix: (a: 1, b: 0, c: 0, d: 1, e: x, f: y),
);

SystemFont font(String family, String full, String ps) =>
    SystemFont(path: '$ps.ttf', offset: 0, collection: false, family: family, fullName: full, postScript: ps);

void main() {
  group('textLines', () {
    test('kerned pieces on one baseline become one line, other baselines stay apart', () {
      final lines = textLines(0, [
        piece(0, 'quar', 100, 700, 24),
        piece(1, 't', 124.5, 700, 4),
        piece(2, 'er', 129, 700, 10),
        piece(3, 'Next', 100, 680, 26),
      ]);
      expect(lines.map((l) => l.text), ['quarter', 'Next']);
      expect(lines.first.indices, [0, 1, 2]);
      expect(lines.first.origin.e, 100);
      expect(lines.first.origin.f, 700);
      expect(lines.first.size, 12);
    });

    test('a word gap inserts a space; a far gap splits the line', () {
      final lines = textLines(0, [
        piece(0, 'Hello', 100, 700, 30),
        piece(1, 'world', 134, 700, 30),
        piece(2, 'far', 300, 700, 18),
      ]);
      expect(lines.map((l) => l.text), ['Hello world', 'far']);
    });

    test('a different size is not joined, skipped objects are left out', () {
      final lines = textLines(0, [
        piece(0, 'Title', 100, 700, 30, size: 24),
        piece(1, 'small', 131, 700, 20),
        piece(2, 'gone', 160, 700, 20),
      ], skip: (o) => o.index == 2);
      expect(lines.map((l) => l.text), ['Title', 'small']);
    });

    PageObjectInfo form(int index, List<PageObjectInfo> children) => PageObjectInfo(
      index: index,
      kind: PageObjectKind.form,
      left: 0,
      bottom: 0,
      right: 500,
      top: 800,
      children: children,
    );

    test('a form holding one line of text (an edited line) is one line, removed as a whole', () {
      final lines = textLines(0, [
        piece(0, 'Body', 100, 600, 24),
        form(1, [piece(0, 'Edited', 100, 700, 36, font: 'MalgunGothic'), piece(1, 'line', 140, 700, 20)]),
      ]);
      expect(lines.map((l) => l.text), ['Body', 'Edited line']);
      expect(lines.last.indices, [1]);
      expect(lines.last.fontName, 'MalgunGothic');
      expect((lines.last.origin.e, lines.last.origin.f), (100, 700));
    });

    test('a form with several lines or with pictures is not editable as a line', () {
      final lines = textLines(0, [
        form(0, [piece(0, 'first', 100, 700, 24), piece(1, 'second', 100, 680, 30)]),
        form(1, [
          piece(0, 'caption', 100, 500, 40),
          const PageObjectInfo(index: 1, kind: PageObjectKind.image, left: 100, bottom: 400, right: 200, top: 480),
        ]),
        form(2, [piece(0, 'parked', 100100, 300, 30)]),
      ], skip: (o) => o.index == 2);
      expect(lines, isEmpty);
    });

    test('stampOnBaseline moves down by the descent along the line', () {
      final m = stampOnBaseline((a: 1, b: 0, c: 0, d: 1, e: 100, f: 700), 3);
      expect((m.e, m.f), (100, 697));
      final turned = stampOnBaseline((a: 0, b: 1, c: -1, d: 0, e: 100, f: 700), 3);
      expect((turned.e, turned.f), (103, 700));
    });
  });

  group('matchPdfFont', () {
    final fonts = [
      font('Malgun Gothic', 'Malgun Gothic', 'MalgunGothic'),
      font('Malgun Gothic', 'Malgun Gothic Bold', 'MalgunGothicBold'),
      font('Times New Roman', 'Times New Roman', 'TimesNewRomanPSMT'),
      font('Times New Roman', 'Times New Roman Bold', 'TimesNewRomanPS-BoldMT'),
    ];

    test('subset prefix is ignored and style picks the face', () {
      expect(matchPdfFont(fonts, 'BCDEEE+MalgunGothic')?.postScript, 'MalgunGothic');
      expect(matchPdfFont(fonts, 'BCDFEE+MalgunGothicBold')?.postScript, 'MalgunGothicBold');
      expect(matchPdfFont(fonts, 'TimesNewRomanPSMT')?.postScript, 'TimesNewRomanPSMT');
      expect(matchPdfFont(fonts, 'Times New Roman,Bold')?.postScript, 'TimesNewRomanPS-BoldMT');
    });

    test('an unknown font is not matched', () {
      expect(matchPdfFont(fonts, 'ABCDEF+HelveticaNeue'), isNull);
    });

    test('default system font prefers the Korean UI font', () {
      expect(defaultSystemFont(fonts)?.postScript, 'MalgunGothic');
    });
  });
}
