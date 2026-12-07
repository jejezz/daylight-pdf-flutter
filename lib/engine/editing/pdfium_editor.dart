// 열린 PDF의 글자·그림 객체를 PDFium FFI로 읽고 고친다(화면은 lib/viewer/page_edit_state.dart).
// 기존 글자를 고칠 때는 원래 글자 객체를 치우고 새 글자를 "도장"으로 얹는다(text_lines.dart). 원래 글꼴에 직접 쓰는
// SetText·Refont는 깨지거나(Word PDF) 글꼴 전체가 들어가(수 MB) 시험(edit_spike_test)에서만 쓴다.
//
// 모든 PDFium 호출은 pdfrx의 작업 스레드(`BackgroundWorker`)에서 한다. 글꼴 대체·파일 읽기 콜백이 그 스레드에만
// 묶여 있어, 메인 스레드에서 쪽을 읽으면 앱이 죽을 수 있다(CLAUDE.md "PDFium 함정").
import 'dart:ffi' as ffi;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart';
// ignore: implementation_imports
import 'package:pdfrx_engine/src/native/pdfium.dart' as engine;
// ignore: implementation_imports
import 'package:pdfrx_engine/src/native/worker.dart';

import 'stamp.dart';

/// PDFium `FPDF_PAGEOBJ_*` 순서(1부터)와 같다.
enum PageObjectKind { unknown, text, path, image, shading, form }

/// 쪽 위의 객체 하나. 좌표는 PDF 사용자 공간(원점 왼쪽 아래, pt).
class PageObjectInfo {
  const PageObjectInfo({
    required this.index,
    required this.kind,
    required this.left,
    required this.bottom,
    required this.right,
    required this.top,
    this.text = '',
    this.fontName = '',
    this.fontEmbedded = false,
    this.fontSize = 0,
    this.invisible = false,
    this.fontFamily = '',
    this.matrix = const (a: 1, b: 0, c: 0, d: 1, e: 0, f: 0),
    this.fillColor = 0xFF000000,
    this.children = const [],
  });

  /// 그 쪽 안에서 0부터. [PageEdit]가 가리키는 번호다.
  final int index;
  final PageObjectKind kind;
  final double left, bottom, right, top;
  final String text;
  final String fontName;
  final bool fontEmbedded;
  final double fontSize;

  /// 화면에 그려지지 않는 글자(스캔본 위의 OCR 층 등).
  final bool invisible;

  /// PDFium이 읽은 글꼴 가족 이름(없으면 빈 문자열).
  final String fontFamily;

  /// 객체의 행렬. 글자는 e, f가 첫 글자의 기준선 시작점이고, a~d는 글자 크기를 뺀 방향·배율이다.
  final Matrix matrix;

  /// 채우기 색 0xAARRGGBB (글자색).
  final int fillColor;

  /// 폼 객체([PageObjectKind.form]) 안의 객체(한 겹만). 좌표·행렬은 **쪽 좌표로 바꾼 것**이고, [index]는 폼 안의 번호다.
  /// 이 앱이 넣은 글자 도장도 폼 객체라서, 그 안의 글자를 읽어 다시 고칠 수 있다.
  final List<PageObjectInfo> children;
}

/// 편집 한 건. 객체 번호는 편집 **전** [PdfiumEditor.listObjects]의 번호다 (한 번에 여러 건을 줘도 밀리지 않는다).
sealed class PageEdit {
  const PageEdit(this.pageIndex);
  final int pageIndex;
}

/// 글꼴은 그대로 두고 글자만 바꾼다. 원래 글꼴에 없는 글자는 빠지거나 빈칸이 된다.
class SetTextEdit extends PageEdit {
  const SetTextEdit(super.pageIndex, this.objectIndex, this.text);
  final int objectIndex;
  final String text;
}

/// 글자 객체를 [font](TrueType)로 만든 새 객체로 갈아 끼운다. 위치·크기·색은 옮겨 온다.
class RefontTextEdit extends PageEdit {
  const RefontTextEdit(super.pageIndex, this.objectIndex, this.text, this.font);
  final int objectIndex;
  final String text;
  final Uint8List font;
}

/// 한 쪽짜리 PDF([pdf], [Stamp] 참고)를 폼 객체로 [matrix] 자리에 얹는다. 새 객체는 그 쪽의 맨 뒤(맨 위)가 된다.
class StampEdit extends PageEdit {
  const StampEdit(super.pageIndex, this.pdf, this.matrix);
  final Uint8List pdf;
  final Matrix matrix;
}

class RemoveObjectEdit extends PageEdit {
  const RemoveObjectEdit(super.pageIndex, this.objectIndex);
  final int objectIndex;
}

/// 객체를 PDF 원점 기준 [scale]배 한 뒤 [dx], [dy]pt 옮긴다. 객체의 자르기 경로도 함께 움직인다.
class TransformObjectEdit extends PageEdit {
  const TransformObjectEdit(super.pageIndex, this.objectIndex, {this.scale = 1, this.dx = 0, this.dy = 0});
  final int objectIndex;
  final double scale, dx, dy;
}

/// 문서가 편집해도 되는 것인지 판단할 재료.
typedef Editability = ({bool modifyAllowed, int signatures});

abstract final class PdfiumEditor {
  static Future<Editability> editability(PdfDocument document) async {
    final address = await document.useNativeDocumentHandle((h) => h);
    return BackgroundWorker.compute((address) {
      final doc = FPDF_DOCUMENT.fromAddress(address);
      return (
        // 권한 비트 4(값 8)가 "내용 수정". 암호화되지 않은 문서는 모든 비트가 켜져 있다.
        modifyAllowed: engine.pdfium.FPDF_GetDocPermissions(doc) & 8 != 0,
        signatures: engine.pdfium.FPDF_GetSignatureCount(doc),
      );
    }, address);
  }

  static Future<List<PageObjectInfo>> listObjects(PdfDocument document, int pageIndex) async {
    final address = await document.useNativeDocumentHandle((h) => h);
    return BackgroundWorker.compute(_list, (doc: address, page: pageIndex));
  }

  /// [edits]를 열린 문서에 적용한다. 저장은 `document.encodePdf()`.
  static Future<void> apply(PdfDocument document, List<PageEdit> edits) async {
    if (edits.isEmpty) return;
    final address = await document.useNativeDocumentHandle((h) => h);
    await BackgroundWorker.compute(_apply, (doc: address, edits: edits));
    await document.reloadPages(pageNumbersToReload: {for (final e in edits) e.pageIndex + 1}.toList());
  }
}

List<PageObjectInfo> _list(({int doc, int page}) params) {
  final pdfium = engine.pdfium;
  final page = pdfium.FPDF_LoadPage(FPDF_DOCUMENT.fromAddress(params.doc), params.page);
  if (page == ffi.nullptr) throw StateError('cannot load page ${params.page}');
  final textPage = pdfium.FPDFText_LoadPage(page);
  try {
    return using((arena) {
      final count = pdfium.FPDFPage_CountObjects(page);
      return [for (var i = 0; i < count; i++) _read(arena, pdfium.FPDFPage_GetObject(page, i), textPage, i)];
    });
  } finally {
    pdfium.FPDFText_ClosePage(textPage);
    pdfium.FPDF_ClosePage(page);
  }
}

/// 행렬 [inner] 다음에 [outer]를 적용한 것 (PDF의 `inner × outer`).
Matrix multiply(Matrix inner, Matrix outer) => (
  a: inner.a * outer.a + inner.b * outer.c,
  b: inner.a * outer.b + inner.b * outer.d,
  c: inner.c * outer.a + inner.d * outer.c,
  d: inner.c * outer.b + inner.d * outer.d,
  e: inner.e * outer.a + inner.f * outer.c + outer.e,
  f: inner.e * outer.b + inner.f * outer.d + outer.f,
);

/// [object]를 읽는다. [outer]가 있으면(폼 안의 객체) 위치·행렬을 그 행렬로 쪽 좌표로 바꾼다.
PageObjectInfo _read(Arena arena, FPDF_PAGEOBJECT object, FPDF_TEXTPAGE textPage, int index, {Matrix? outer}) {
  final pdfium = engine.pdfium;
  final type = pdfium.FPDFPageObj_GetType(object);
  final kind = type >= 0 && type < PageObjectKind.values.length ? PageObjectKind.values[type] : PageObjectKind.unknown;
  final box = arena<ffi.Float>(4);
  pdfium.FPDFPageObj_GetBounds(object, box, box + 1, box + 2, box + 3);
  var left = box[0], bottom = box[1], right = box[2], top = box[3];
  var text = '', fontName = '', family = '';
  final m = arena<FS_MATRIX>();
  var matrix = pdfium.FPDFPageObj_GetMatrix(object, m) != 0
      ? (a: m.ref.a, b: m.ref.b, c: m.ref.c, d: m.ref.d, e: m.ref.e, f: m.ref.f)
      : (a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0);
  if (outer != null) {
    matrix = multiply(matrix, outer);
    final xs = <double>[], ys = <double>[];
    for (final (x, y) in [(left, bottom), (left, top), (right, bottom), (right, top)]) {
      xs.add(outer.a * x + outer.c * y + outer.e);
      ys.add(outer.b * x + outer.d * y + outer.f);
    }
    left = xs.reduce(math.min);
    right = xs.reduce(math.max);
    bottom = ys.reduce(math.min);
    top = ys.reduce(math.max);
  }
  final rgba = arena<ffi.UnsignedInt>(4);
  final fill = pdfium.FPDFPageObj_GetFillColor(object, rgba, rgba + 1, rgba + 2, rgba + 3) != 0
      ? (rgba[3] << 24) | (rgba[0] << 16) | (rgba[1] << 8) | rgba[2]
      : 0xFF000000;
  var embedded = false, invisible = false;
  var size = 0.0;
  var children = const <PageObjectInfo>[];
  if (kind == PageObjectKind.text) {
    final bytes = pdfium.FPDFTextObj_GetText(object, textPage, ffi.nullptr, 0);
    if (bytes > 2) {
      final buffer = arena<FPDF_WCHAR>(bytes ~/ 2);
      pdfium.FPDFTextObj_GetText(object, textPage, buffer, bytes);
      text = String.fromCharCodes([for (var c = 0; c < bytes ~/ 2 - 1; c++) buffer[c]]);
    }
    final font = pdfium.FPDFTextObj_GetFont(object);
    if (font != ffi.nullptr) {
      final length = pdfium.FPDFFont_GetBaseFontName(font, ffi.nullptr, 0);
      if (length > 1) {
        final buffer = arena<ffi.Uint8>(length);
        pdfium.FPDFFont_GetBaseFontName(font, buffer.cast(), length);
        fontName = String.fromCharCodes(buffer.asTypedList(length - 1));
      }
      embedded = pdfium.FPDFFont_GetIsEmbedded(font) == 1;
      final familyLength = pdfium.FPDFFont_GetFamilyName(font, ffi.nullptr, 0);
      if (familyLength > 1) {
        final buffer = arena<ffi.Uint8>(familyLength);
        pdfium.FPDFFont_GetFamilyName(font, buffer.cast(), familyLength);
        family = String.fromCharCodes(buffer.asTypedList(familyLength - 1));
      }
    }
    final fontSize = arena<ffi.Float>();
    pdfium.FPDFTextObj_GetFontSize(object, fontSize);
    size = fontSize.value;
    invisible = pdfium.FPDFTextObj_GetTextRenderMode(object).value == 3;
  } else if (kind == PageObjectKind.form && outer == null) {
    final count = pdfium.FPDFFormObj_CountObjects(object);
    children = [
      for (var i = 0; i < count; i++) _read(arena, pdfium.FPDFFormObj_GetObject(object, i), textPage, i, outer: matrix),
    ];
  }
  return PageObjectInfo(
    index: index,
    kind: kind,
    left: left,
    bottom: bottom,
    right: right,
    top: top,
    text: text,
    fontName: fontName,
    fontEmbedded: embedded,
    fontSize: size,
    invisible: invisible,
    fontFamily: family,
    matrix: matrix,
    fillColor: fill,
    children: children,
  );
}

void _apply(({int doc, List<PageEdit> edits}) params) {
  final pdfium = engine.pdfium;
  final doc = FPDF_DOCUMENT.fromAddress(params.doc);
  for (final pageIndex in {for (final e in params.edits) e.pageIndex}) {
    final page = pdfium.FPDF_LoadPage(doc, pageIndex);
    if (page == ffi.nullptr) throw StateError('cannot load page $pageIndex');
    try {
      using((arena) {
        final edits = params.edits.where((e) => e.pageIndex == pageIndex).toList();
        // 지우거나 끼우면 번호가 밀리므로, 대상 객체를 먼저 모두 잡아 둔다.
        final count = pdfium.FPDFPage_CountObjects(page);
        final objects = [for (var i = 0; i < count; i++) pdfium.FPDFPage_GetObject(page, i)];
        for (final edit in edits) {
          switch (edit) {
            case SetTextEdit():
              _check(pdfium.FPDFText_SetText(objects[edit.objectIndex], _wide(arena, edit.text)), 'SetText');
            case RefontTextEdit():
              _refont(arena, doc, page, objects[edit.objectIndex], edit);
            case RemoveObjectEdit():
              final object = objects[edit.objectIndex];
              _check(pdfium.FPDFPage_RemoveObject(page, object), 'RemoveObject');
              pdfium.FPDFPageObj_Destroy(object);
            case TransformObjectEdit(:final scale, :final dx, :final dy):
              final object = objects[edit.objectIndex];
              pdfium.FPDFPageObj_Transform(object, scale, 0, 0, scale, dx, dy);
              pdfium.FPDFPageObj_TransformClipPath(object, scale, 0, 0, scale, dx, dy);
            case StampEdit():
              _stamp(arena, doc, page, edit);
          }
        }
        _check(pdfium.FPDFPage_GenerateContent(page), 'GenerateContent');
      });
    } finally {
      pdfium.FPDF_ClosePage(page);
    }
  }
}

FPDF_PAGEOBJECT _newText(Arena arena, FPDF_DOCUMENT doc, String text, Uint8List bytes, double size) {
  final pdfium = engine.pdfium;
  final data = arena<ffi.Uint8>(bytes.length)..asTypedList(bytes.length).setAll(0, bytes);
  // 2 = TrueType, cid = 1: 유니코드 전체를 쓸 수 있는 CID 글꼴로 넣는다. 글꼴 파일 전체가 문서에 들어간다.
  final font = pdfium.FPDFText_LoadFont(doc, data, bytes.length, 2, 1);
  if (font == ffi.nullptr) throw StateError('PDFium LoadFont failed');
  final object = pdfium.FPDFPageObj_CreateTextObj(doc, font, size);
  pdfium.FPDFFont_Close(font);
  if (object == ffi.nullptr) throw StateError('PDFium CreateTextObj failed');
  _check(pdfium.FPDFText_SetText(object, _wide(arena, text)), 'SetText');
  return object;
}

void _refont(Arena arena, FPDF_DOCUMENT doc, FPDF_PAGE page, FPDF_PAGEOBJECT old, RefontTextEdit edit) {
  final pdfium = engine.pdfium;
  final size = arena<ffi.Float>();
  _check(pdfium.FPDFTextObj_GetFontSize(old, size), 'GetFontSize');
  final object = _newText(arena, doc, edit.text, edit.font, size.value);
  final matrix = arena<FS_MATRIX>();
  _check(pdfium.FPDFPageObj_GetMatrix(old, matrix), 'GetMatrix');
  _check(pdfium.FPDFPageObj_SetMatrix(object, matrix), 'SetMatrix');
  final rgba = arena<ffi.UnsignedInt>(4);
  if (pdfium.FPDFPageObj_GetFillColor(old, rgba, rgba + 1, rgba + 2, rgba + 3) != 0) {
    pdfium.FPDFPageObj_SetFillColor(object, rgba[0], rgba[1], rgba[2], rgba[3]);
  }
  // 원래 자리 번호에 끼우지만, 저장하면 새 객체는 맨 뒤(맨 위)로 간다(시험으로 확인) — 위를 덮던 것이 있으면 글자가 그 위에 그려진다.
  var index = 0;
  while (pdfium.FPDFPage_GetObject(page, index) != old) {
    index++;
  }
  _check(pdfium.FPDFPage_InsertObjectAtIndex(page, object, index), 'InsertObjectAtIndex');
  _check(pdfium.FPDFPage_RemoveObject(page, old), 'RemoveObject');
  pdfium.FPDFPageObj_Destroy(old);
}

void _stamp(Arena arena, FPDF_DOCUMENT doc, FPDF_PAGE page, StampEdit edit) {
  final pdfium = engine.pdfium;
  // 메모리에서 연 문서라 파일 읽기 콜백이 없다. 버퍼는 문서를 닫을 때까지 살아 있어야 한다(arena가 맡는다).
  final data = arena<ffi.Uint8>(edit.pdf.length)..asTypedList(edit.pdf.length).setAll(0, edit.pdf);
  final source = pdfium.FPDF_LoadMemDocument(data.cast(), edit.pdf.length, ffi.nullptr);
  if (source == ffi.nullptr) throw StateError('PDFium cannot read the stamp');
  try {
    final xobject = pdfium.FPDF_NewXObjectFromPage(doc, source, 0);
    if (xobject == ffi.nullptr) throw StateError('PDFium NewXObjectFromPage failed');
    final form = pdfium.FPDF_NewFormObjectFromXObject(xobject);
    pdfium.FPDF_CloseXObject(xobject);
    if (form == ffi.nullptr) throw StateError('PDFium NewFormObjectFromXObject failed');
    final m = edit.matrix;
    pdfium.FPDFPageObj_Transform(form, m.a, m.b, m.c, m.d, m.e, m.f);
    pdfium.FPDFPage_InsertObject(page, form);
  } finally {
    pdfium.FPDF_CloseDocument(source);
  }
}

ffi.Pointer<FPDF_WCHAR> _wide(Arena arena, String value) {
  final units = value.codeUnits;
  final wide = arena<FPDF_WCHAR>(units.length + 1);
  for (var i = 0; i < units.length; i++) {
    wide[i] = units[i];
  }
  wide[units.length] = 0;
  return wide;
}

void _check(int ok, String what) {
  if (ok == 0) throw StateError('PDFium $what failed');
}
