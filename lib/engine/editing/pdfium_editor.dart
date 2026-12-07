// 시험 구현(스파이크): 열린 PDF의 글자·그림 객체를 PDFium FFI로 읽고 고친다. 아직 화면(UI)은 없다.
//
// 모든 PDFium 호출은 pdfrx의 작업 스레드(`BackgroundWorker`)에서 한다. 글꼴 대체·파일 읽기 콜백이 그 스레드에만
// 묶여 있어, 메인 스레드에서 쪽을 읽으면 앱이 죽을 수 있다(CLAUDE.md "PDFium 함정").
import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart';
// ignore: implementation_imports
import 'package:pdfrx_engine/src/native/pdfium.dart' as engine;
// ignore: implementation_imports
import 'package:pdfrx_engine/src/native/worker.dart';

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
}

/// 편집 한 건. 객체 번호는 편집 **전** [PdfiumEditor.listObjects]의 번호다.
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

class AddTextEdit extends PageEdit {
  const AddTextEdit(super.pageIndex, this.text, this.font, {required this.x, required this.y, this.size = 12});
  final String text;
  final Uint8List font;
  final double x, y, size;
}

class RemoveObjectEdit extends PageEdit {
  const RemoveObjectEdit(super.pageIndex, this.objectIndex);
  final int objectIndex;
}

/// 객체를 [scale]배(자기 왼쪽 아래 기준) 하고 [dx], [dy]pt 옮긴다.
class MoveObjectEdit extends PageEdit {
  const MoveObjectEdit(super.pageIndex, this.objectIndex, {this.dx = 0, this.dy = 0, this.scale = 1});
  final int objectIndex;
  final double dx, dy, scale;
}

/// 그림 객체의 내용을 바꾼다. 놓인 자리와 크기는 그대로다.
class ReplaceImageEdit extends PageEdit {
  const ReplaceImageEdit(super.pageIndex, this.objectIndex, this.bgra, this.width, this.height);
  final int objectIndex;
  final Uint8List bgra;
  final int width, height;
}

class AddImageEdit extends PageEdit {
  const AddImageEdit(
    super.pageIndex,
    this.bgra,
    this.width,
    this.height, {
    required this.x,
    required this.y,
    required this.boxWidth,
    required this.boxHeight,
  });
  final Uint8List bgra;
  final int width, height;
  final double x, y, boxWidth, boxHeight;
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
      final out = <PageObjectInfo>[];
      final count = pdfium.FPDFPage_CountObjects(page);
      for (var i = 0; i < count; i++) {
        final object = pdfium.FPDFPage_GetObject(page, i);
        final type = pdfium.FPDFPageObj_GetType(object);
        final kind = type >= 0 && type < PageObjectKind.values.length
            ? PageObjectKind.values[type]
            : PageObjectKind.unknown;
        final box = arena<ffi.Float>(4);
        pdfium.FPDFPageObj_GetBounds(object, box, box + 1, box + 2, box + 3);
        var text = '', fontName = '';
        var embedded = false, invisible = false;
        var size = 0.0;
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
          }
          final fontSize = arena<ffi.Float>();
          pdfium.FPDFTextObj_GetFontSize(object, fontSize);
          size = fontSize.value;
          invisible = pdfium.FPDFTextObj_GetTextRenderMode(object).value == 3;
        }
        out.add(
          PageObjectInfo(
            index: i,
            kind: kind,
            left: box[0],
            bottom: box[1],
            right: box[2],
            top: box[3],
            text: text,
            fontName: fontName,
            fontEmbedded: embedded,
            fontSize: size,
            invisible: invisible,
          ),
        );
      }
      return out;
    });
  } finally {
    pdfium.FPDFText_ClosePage(textPage);
    pdfium.FPDF_ClosePage(page);
  }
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
            case AddTextEdit():
              final object = _newText(arena, doc, edit.text, edit.font, edit.size);
              pdfium.FPDFPageObj_Transform(object, 1, 0, 0, 1, edit.x, edit.y);
              pdfium.FPDFPage_InsertObject(page, object);
            case RemoveObjectEdit():
              final object = objects[edit.objectIndex];
              _check(pdfium.FPDFPage_RemoveObject(page, object), 'RemoveObject');
              pdfium.FPDFPageObj_Destroy(object);
            case MoveObjectEdit(:final scale, :final dx, :final dy):
              final object = objects[edit.objectIndex];
              final box = arena<ffi.Float>(4);
              _check(pdfium.FPDFPageObj_GetBounds(object, box, box + 1, box + 2, box + 3), 'GetBounds');
              pdfium.FPDFPageObj_Transform(
                object,
                scale,
                0,
                0,
                scale,
                box[0] * (1 - scale) + dx,
                box[1] * (1 - scale) + dy,
              );
            case ReplaceImageEdit():
              _setBitmap(arena, objects[edit.objectIndex], edit.bgra, edit.width, edit.height);
            case AddImageEdit():
              final object = pdfium.FPDFPageObj_NewImageObj(doc);
              _setBitmap(arena, object, edit.bgra, edit.width, edit.height);
              final matrix = arena<FS_MATRIX>();
              matrix.ref
                ..a = edit.boxWidth
                ..b = 0
                ..c = 0
                ..d = edit.boxHeight
                ..e = edit.x
                ..f = edit.y;
              _check(pdfium.FPDFPageObj_SetMatrix(object, matrix), 'SetMatrix');
              pdfium.FPDFPage_InsertObject(page, object);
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

void _setBitmap(Arena arena, FPDF_PAGEOBJECT image, Uint8List bgra, int width, int height) {
  final pdfium = engine.pdfium;
  final data = arena<ffi.Uint8>(bgra.length)..asTypedList(bgra.length).setAll(0, bgra);
  // 4 = FPDFBitmap_BGRA
  final bitmap = pdfium.FPDFBitmap_CreateEx(width, height, 4, data.cast(), width * 4);
  if (bitmap == ffi.nullptr) throw StateError('PDFium CreateEx failed');
  try {
    _check(pdfium.FPDFImageObj_SetBitmap(ffi.nullptr, 0, image, bitmap), 'SetBitmap');
  } finally {
    pdfium.FPDFBitmap_Destroy(bitmap);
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
