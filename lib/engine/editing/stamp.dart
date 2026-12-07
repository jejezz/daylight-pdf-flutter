// 새로 넣는 글자 상자와 그림은 `pdf` 패키지로 작은 한 쪽짜리 PDF("도장")를 만들어 쪽에 폼 객체로 얹는다.
// 글꼴은 쓴 글자만 추려 들어가고, JPEG는 다시 압축하지 않으며, 시스템 글꼴을 찾지 않는다.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// 한 쪽짜리 PDF와 그 크기(pt).
typedef Stamp = ({Uint8List pdf, double width, double height});

/// [text]를 [maxWidth]에서 줄 바꿈한 글자 상자. [font]는 TrueType, 거기 없는 라틴 문자(é 등)는 Helvetica로 쓴다.
Future<Stamp> textStamp(
  String text, {
  required Uint8List font,
  required double size,
  required int color,
  required double maxWidth,
}) async {
  final face = pw.Font.ttf(ByteData.sublistView(font));
  final style = pw.TextStyle(
    font: face,
    fontFallback: [pw.Font.helvetica()],
    fontSize: size,
    color: PdfColor.fromInt(color),
  );
  // 글자 폭을 재어 상자를 글자에 맞춘다(긴 줄은 maxWidth에서 바꾼다).
  final probe = pw.Document();
  final measured = face.getFont(pw.Context(document: probe.document));
  var widest = 0.0;
  for (final line in text.split('\n')) {
    final w = measured.stringMetrics(line).advanceWidth * size;
    if (w > widest) widest = w;
  }
  final width = (widest + size * 0.5).clamp(size, maxWidth < size ? size : maxWidth).toDouble();

  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(width, double.infinity),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Text(text, style: style),
    ),
  );
  final bytes = await doc.save();
  final page = doc.document.pdfPageList.pages.first.pageFormat;
  return (pdf: bytes, width: page.width, height: page.height);
}

/// [text]에서 [font]에 없어 빠질 문자들. 없으면 빈 문자열. [latinFallback]이면 Latin-1은 대체 글꼴(Helvetica)이 그리므로 괜찮다.
String Function(String text) missingCharacters(Uint8List font, {bool latinFallback = true}) {
  final glyphs = TtfParser(ByteData.sublistView(font)).charToGlyphIndexMap;
  bool drawable(int rune) =>
      rune == 0x0A || rune == 0x0D || latinFallback && rune >= 0x20 && rune <= 0xFF || glyphs.containsKey(rune);
  return (text) => String.fromCharCodes({
    for (final rune in text.runes)
      if (!drawable(rune)) rune,
  });
}

/// 한 줄 글자의 도장. 쪽의 바닥에서 [baseline]pt 위가 기준선이다(그 아래는 글꼴의 내림 부분).
typedef LineStamp = ({Uint8List pdf, double width, double height, double baseline});

/// 기존 글자 한 줄을 대신할 글자. 줄 바꿈 없이 [font]만 쓴다(대체 글꼴 없음 — [missingCharacters]로 먼저 막는다).
Future<LineStamp> lineStamp(String text, {required Uint8List font, required double size, required int color}) async {
  final doc = PdfDocument();
  final face = PdfTtfFont(doc, ByteData.sublistView(font));
  final width = math.max(face.stringMetrics(text).advanceWidth * size, size * 0.5);
  final baseline = -face.descent * size;
  final height = face.ascent * size + baseline;
  final page = PdfPage(doc, pageFormat: PdfPageFormat(width, height));
  page.getGraphics()
    ..setFillColor(PdfColor.fromInt(color))
    ..drawString(face, size, text, 0, baseline);
  return (pdf: await doc.save(), width: width, height: height, baseline: baseline);
}

/// 그림 파일의 픽셀 크기. 읽을 수 없으면 null.
({int width, int height})? imagePixelSize(Uint8List bytes) {
  try {
    final image = pw.MemoryImage(bytes);
    final width = image.width, height = image.height;
    return width == null || height == null || width == 0 || height == 0 ? null : (width: width, height: height);
  } on Object {
    return null;
  }
}

Future<Stamp> imageStamp(Uint8List bytes, {required double width, required double height}) async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat(width, height),
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Image(pw.MemoryImage(bytes), fit: pw.BoxFit.fill),
    ),
  );
  return (pdf: await doc.save(), width: width, height: height);
}

typedef Matrix = ({double a, double b, double c, double d, double e, double f});

/// 화면에서 쪽이 시계 방향으로 [quarterTurns]번(0~3, `/Rotate`) 돌아 보일 때, 화면의 오른쪽·위쪽이 PDF 좌표의 어느 방향인지.
({double rx, double ry, double ux, double uy}) screenAxes(int quarterTurns) => switch (quarterTurns % 4) {
  0 => (rx: 1, ry: 0, ux: 0, uy: 1),
  1 => (rx: 0, ry: 1, ux: -1, uy: 0),
  2 => (rx: -1, ry: 0, ux: 0, uy: -1),
  _ => (rx: 0, ry: -1, ux: 1, uy: 0),
};

/// 높이 [height]인 도장을, 화면에서 왼쪽 위가 ([x], [y]) (PDF 좌표)이고 똑바로 서 보이게 놓는 행렬.
Matrix uprightAt({required double x, required double y, required double height, required int quarterTurns}) {
  final axes = screenAxes(quarterTurns);
  return (a: axes.rx, b: axes.ry, c: axes.ux, d: axes.uy, e: x - axes.ux * height, f: y - axes.uy * height);
}
