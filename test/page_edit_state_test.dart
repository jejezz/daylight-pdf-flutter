// 그림 편집·글자 상자 상태 로직. PDFium 대신 가짜 백엔드가 객체 목록을 흉내 낸다.
import 'dart:typed_data';

import 'package:daylight_pdf/engine/editing/pdfium_editor.dart';
import 'package:daylight_pdf/engine/editing/stamp.dart';
import 'package:daylight_pdf/viewer/annotation_state.dart';
import 'package:daylight_pdf/viewer/page_edit_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';

class _Document implements PdfDocument {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Backend implements PageEditBackend {
  /// 0쪽: 글자 하나, 그림 하나(10,10 ~ 110,60).
  final objects = <PageObjectInfo>[
    const PageObjectInfo(index: 0, kind: PageObjectKind.text, left: 0, bottom: 0, right: 200, top: 100),
    const PageObjectInfo(index: 1, kind: PageObjectKind.image, left: 10, bottom: 10, right: 110, top: 60),
  ];

  PageObjectInfo _at(int i, PageObjectKind kind, double l, double b, double r, double t) =>
      PageObjectInfo(index: i, kind: kind, left: l, bottom: b, right: r, top: t);

  @override
  Future<List<PageObjectInfo>> list(PdfDocument document, int pageIndex) async => List.of(objects);

  @override
  Future<void> apply(PdfDocument document, List<PageEdit> edits) async {
    for (final edit in edits) {
      switch (edit) {
        case StampEdit(:final matrix):
          objects.add(_at(objects.length, PageObjectKind.form, matrix.e, matrix.f, matrix.e + 50, matrix.f + 20));
        case RemoveObjectEdit():
          objects.removeAt(edit.objectIndex);
        case TransformObjectEdit(:final scale, :final dx, :final dy):
          final o = objects[edit.objectIndex];
          objects[edit.objectIndex] = _at(
            o.index,
            o.kind,
            o.left * scale + dx,
            o.bottom * scale + dy,
            o.right * scale + dx,
            o.top * scale + dy,
          );
        default:
          throw StateError('unexpected $edit');
      }
    }
  }
}

void main() {
  final document = _Document();
  late _Backend backend;
  late AnnotationState history;
  late PageEditState state;
  final stamp = (pdf: Uint8List(0), width: 50.0, height: 20.0);

  setUp(() async {
    backend = _Backend();
    history = AnnotationState();
    state = PageEditState(history, backend);
    await state.load(document, 0);
  });

  List<double> box(int i) => [
    for (final o in [backend.objects[i]]) ...[o.left, o.bottom, o.right, o.top],
  ];

  test('only images and things added now can be picked — never existing text', () {
    expect(state.selectable(0).map((o) => o.index), [1]);
    expect(state.selectAt(0, 150, 80), isNull, reason: 'that spot only has the original text');
    expect(state.selectAt(0, 50, 30), (page: 0, index: 1));
    expect(state.selectedIsImage, isTrue);
  });

  test('move and resize, then undo restores the box', () async {
    state.selectAt(0, 50, 30);
    await state.transform(document, dx: 5, dy: -5);
    expect(box(1), [15, 5, 115, 55]);
    await state.transform(document, scale: 2, dx: -15, dy: -55); // 왼쪽 위(15,55)를 고정하고 두 배
    expect(box(1), [15, -45, 215, 55]);
    expect(history.dirty, isTrue);
    await history.undo(document);
    await history.undo(document);
    expect(box(1), [10, 10, 110, 60]);
    expect(history.canUndo, isFalse);
  });

  test('delete parks the object where it cannot be picked; undo brings it back', () async {
    state.selectAt(0, 50, 30);
    await state.deleteSelected(document);
    expect(state.selected, isNull);
    expect(state.selectable(0), isEmpty);
    await history.undo(document);
    expect(box(1), [10, 10, 110, 60]);
    expect(state.selected, (page: 0, index: 1));
  });

  test('an added box becomes selectable and undo removes it', () async {
    await state.add(document, 0, stamp, x: 20, y: 90, quarterTurns: 0);
    expect(state.selected, (page: 0, index: 2));
    expect(box(2), [20, 70, 70, 90]);
    expect(state.selectable(0).map((o) => o.index), [1, 2]);
    expect(state.selectedIsImage, isFalse);
    await history.undo(document);
    expect(backend.objects, hasLength(2));
    expect(state.selected, isNull);
  });

  test('replace is one undo step', () async {
    state.selectAt(0, 50, 30);
    await state.replaceSelected(document, stamp, x: 10, y: 60, quarterTurns: 0);
    expect(state.selectable(0).map((o) => o.index), [2]);
    await history.undo(document);
    expect(backend.objects, hasLength(2));
    expect(box(1), [10, 10, 110, 60]);
    expect(history.canUndo, isFalse);
  });

  test('the upright matrix and screen corners follow page rotation', () {
    expect(uprightAt(x: 10, y: 100, height: 20, quarterTurns: 0), (a: 1, b: 0, c: 0, d: 1, e: 10, f: 80));
    // 시계 방향 90도로 보이는 쪽: 화면의 위는 PDF의 -x.
    expect(uprightAt(x: 10, y: 100, height: 20, quarterTurns: 1), (a: 0, b: 1, c: -1, d: 0, e: 30, f: 100));
    const o = PageObjectInfo(index: 0, kind: PageObjectKind.image, left: 0, bottom: 0, right: 100, top: 50);
    expect(screenCorners(o, 0), (ax: 0, ay: 50, hx: 100, hy: 0));
    expect(screenCorners(o, 1), (ax: 0, ay: 0, hx: 100, hy: 50));
    expect(screenCorners(o, 2), (ax: 100, ay: 0, hx: 0, hy: 50));
    expect(screenCorners(o, 3), (ax: 100, ay: 50, hx: 0, hy: 0));
  });

  test('resizing keeps the aspect ratio and cannot collapse', () {
    const c = (ax: 0.0, ay: 50.0, hx: 100.0, hy: 0.0);
    expect(resizeScale(c, 200, -50), closeTo(2, 1e-9));
    expect(resizeScale(c, -500, 500), greaterThan(0.1));
  });
}
