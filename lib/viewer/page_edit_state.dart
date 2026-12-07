import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pdfrx/pdfrx.dart';

import '../engine/editing/pdfium_editor.dart';
import '../engine/editing/stamp.dart';
import '../engine/editing/text_lines.dart';
import 'annotation_state.dart';

/// 지운 객체는 바로 없애지 않고 쪽 밖 멀리 옮겨 둔다(되돌릴 수 있게). 저장할 때 [PageEditState.export]가 정말로 뺀다.
const _parkOffset = 100000.0;
const _parkedBeyond = 50000.0;

/// PDFium을 부르는 부분. 상태 로직을 PDFium 없이 시험할 수 있게 틈을 둔다.
abstract interface class PageEditBackend {
  Future<List<PageObjectInfo>> list(PdfDocument document, int pageIndex);
  Future<void> apply(PdfDocument document, List<PageEdit> edits);
}

class PdfiumPageEditBackend implements PageEditBackend {
  const PdfiumPageEditBackend();

  @override
  Future<List<PageObjectInfo>> list(PdfDocument document, int pageIndex) =>
      PdfiumEditor.listObjects(document, pageIndex);

  @override
  Future<void> apply(PdfDocument document, List<PageEdit> edits) => PdfiumEditor.apply(document, edits);
}

/// 고를 수 있는 객체 하나: 어느 쪽의 몇 번째인지.
typedef ObjectRef = ({int page, int index});

/// 그림 편집과 글자 상자 상태: 쪽마다 고를 수 있는 객체와 지금 고른 것. 고르는 대상은 **원래 있던 그림**과
/// **이번에 넣은 것**(글자 상자·그림)뿐이다. 기존 글자는 줄([TextLine]) 단위로 [replaceLine]으로만 고친다
/// (원래 조각을 치우고 새 글자를 얹는다 — 원래 글꼴에 직접 쓰면 깨진다).
///
/// 실행 취소·저장 안 됨·작업 중 표시는 주석과 한 줄기여야 하므로 [AnnotationState.perform]을 거친다.
class PageEditState extends ChangeNotifier {
  PageEditState(this.history, [this._backend = const PdfiumPageEditBackend()]);

  final AnnotationState history;
  final PageEditBackend _backend;

  final _objects = <int, List<PageObjectInfo>>{};
  final _added = <ObjectRef>{};
  final _parkedPages = <int>{};
  ObjectRef? _selected;

  ObjectRef? get selected => _selected;

  PageObjectInfo? get selectedObject => _selected == null ? null : _info(_selected!);

  /// 고른 것이 그림인지(원래 그림이면 "바꾸기"를 할 수 있다).
  bool get selectedIsImage => selectedObject?.kind == PageObjectKind.image;

  PageObjectInfo? _info(ObjectRef ref) {
    final objects = _objects[ref.page];
    return objects == null || ref.index >= objects.length ? null : objects[ref.index];
  }

  bool _selectable(int page, PageObjectInfo o) =>
      o.left < _parkedBeyond && (o.kind == PageObjectKind.image || _added.contains((page: page, index: o.index)));

  /// [page]쪽의 고를 수 있는 객체. 아직 읽지 않은 쪽은 비어 있다([load]).
  List<PageObjectInfo> selectable(int page) => [
    for (final o in _objects[page] ?? const <PageObjectInfo>[])
      if (_selectable(page, o)) o,
  ];

  bool loaded(int page) => _objects.containsKey(page);

  final _loading = <int>{};

  Future<void> load(PdfDocument document, int page) async {
    if (loaded(page) || !_loading.add(page)) return;
    try {
      _objects[page] = await _backend.list(document, page);
      notifyListeners();
    } finally {
      _loading.remove(page);
    }
  }

  /// [page]쪽에서 고칠 수 있는 기존 글자 줄 (치운 것·이번에 넣은 것은 빼고).
  List<TextLine> lines(int page) => textLines(
    page,
    _objects[page] ?? const [],
    skip: (o) => o.left >= _parkedBeyond || _added.contains((page: page, index: o.index)),
  );

  TextLine? lineAt(int page, double x, double y) {
    for (final line in lines(page)) {
      if (line.contains(x, y)) return line;
    }
    return null;
  }

  /// [line]의 조각들을 치우고 [stamp]를 그 기준선에 얹은 뒤, 새 글자를 고른다(옮길 수 있게). 한 번에 되돌린다.
  Future<void> replaceLine(PdfDocument document, TextLine line, LineStamp stamp) => history.perform(() async {
    final pieces = [for (final i in line.indices) (page: line.page, index: i)];
    _selected = null;
    _parkedPages.add(line.page);
    await _backend.apply(document, [
      for (final i in line.indices) TransformObjectEdit(line.page, i, dx: _parkOffset),
      StampEdit(line.page, stamp.pdf, stampOnBaseline(line.origin, stamp.baseline)),
    ]);
    final ref = await _appended(document, line.page);
    return () async {
      await _unadd(document, ref);
      await _backend.apply(document, [
        for (final piece in pieces) TransformObjectEdit(piece.page, piece.index, dx: -_parkOffset),
      ]);
      await _reload(document, line.page);
    };
  });

  /// PDF 좌표 ([x], [y])에 있는 맨 위의 객체를 고른다. 없으면 선택을 푼다.
  ObjectRef? selectAt(int page, double x, double y) {
    ObjectRef? found;
    for (final o in selectable(page)) {
      if (x >= o.left && x <= o.right && y >= o.bottom && y <= o.top) found = (page: page, index: o.index);
    }
    select(found);
    return found;
  }

  void select(ObjectRef? ref) {
    if (_selected == ref) return;
    _selected = ref;
    notifyListeners();
  }

  /// [stamp]를 화면에서 왼쪽 위가 ([x], [y])인 자리에 똑바로 얹고 고른다.
  Future<void> add(
    PdfDocument document,
    int page,
    Stamp stamp, {
    required double x,
    required double y,
    required int quarterTurns,
  }) => history.perform(() async {
    final matrix = uprightAt(x: x, y: y, height: stamp.height, quarterTurns: quarterTurns);
    await _backend.apply(document, [StampEdit(page, stamp.pdf, matrix)]);
    final ref = await _appended(document, page);
    return () => _unadd(document, ref);
  });

  Future<ObjectRef> _appended(PdfDocument document, int page) async {
    await _reload(document, page);
    final ref = (page: page, index: _objects[page]!.length - 1);
    _added.add(ref);
    _selected = ref;
    notifyListeners();
    return ref;
  }

  /// 실행 취소는 뒤에서부터라, 넣었던 객체는 그때 그 쪽의 맨 끝이다.
  Future<void> _unadd(PdfDocument document, ObjectRef ref) async {
    await _backend.apply(document, [RemoveObjectEdit(ref.page, ref.index)]);
    _added.remove(ref);
    _selected = null;
    await _reload(document, ref.page);
  }

  /// 고른 객체를 [scale]배(원점 기준) 한 뒤 [dx], [dy]만큼 옮긴다.
  Future<void> transform(PdfDocument document, {double scale = 1, double dx = 0, double dy = 0}) {
    final ref = _selected;
    if (ref == null || scale <= 0) return Future.value();
    return history.perform(() async {
      await _transform(document, ref, scale, dx, dy);
      return () => _transform(document, ref, 1 / scale, -dx / scale, -dy / scale);
    });
  }

  Future<void> _transform(PdfDocument document, ObjectRef ref, double scale, double dx, double dy) async {
    await _backend.apply(document, [TransformObjectEdit(ref.page, ref.index, scale: scale, dx: dx, dy: dy)]);
    await _reload(document, ref.page);
  }

  Future<void> deleteSelected(PdfDocument document) {
    final ref = _selected;
    if (ref == null) return Future.value();
    return history.perform(() async {
      await _park(document, ref);
      return () => _unpark(document, ref);
    });
  }

  Future<void> _park(PdfDocument document, ObjectRef ref) async {
    _selected = null;
    _parkedPages.add(ref.page);
    await _transform(document, ref, 1, _parkOffset, 0);
  }

  Future<void> _unpark(PdfDocument document, ObjectRef ref) async {
    await _transform(document, ref, 1, -_parkOffset, 0);
    select(ref);
  }

  /// 고른 객체를 지우고 [stamp]를 그 자리(화면 왼쪽 위 ([x], [y]))에 넣는다. 한 번에 되돌린다.
  Future<void> replaceSelected(
    PdfDocument document,
    Stamp stamp, {
    required double x,
    required double y,
    required int quarterTurns,
  }) {
    final old = _selected;
    if (old == null) return Future.value();
    return history.perform(() async {
      final matrix = uprightAt(x: x, y: y, height: stamp.height, quarterTurns: quarterTurns);
      await _park(document, old);
      await _backend.apply(document, [StampEdit(old.page, stamp.pdf, matrix)]);
      final ref = await _appended(document, old.page);
      return () async {
        await _unadd(document, ref);
        await _unpark(document, old);
      };
    });
  }

  Future<void> _reload(PdfDocument document, int page) async {
    _objects[page] = await _backend.list(document, page);
    notifyListeners();
  }

  /// 저장·인쇄할 PDF. 지운 객체가 있으면 사본을 만들어 정말로 뺀다(열린 문서는 그대로 두어 되돌릴 수 있다).
  Future<Uint8List> export(PdfDocument document, {String? password}) async {
    final bytes = await document.encodePdf();
    if (_parkedPages.isEmpty) return bytes;
    final copy = await PdfDocument.openData(
      bytes,
      sourceName: 'edit-export-${identityHashCode(bytes)}',
      maxSizeToCacheOnMemory: bytes.length + 1,
      passwordProvider: password == null ? null : () => password,
    );
    try {
      final removals = <PageEdit>[];
      for (final page in _parkedPages) {
        for (final o in await _backend.list(copy, page)) {
          if (o.left >= _parkedBeyond) removals.add(RemoveObjectEdit(page, o.index));
        }
      }
      if (removals.isEmpty) return bytes;
      await _backend.apply(copy, removals);
      return await copy.encodePdf();
    } finally {
      await copy.dispose();
    }
  }

  /// 파일을 다시 읽었다: 번호가 옛 문서의 것이라 모두 버린다.
  void reset() {
    _objects.clear();
    _added.clear();
    _parkedPages.clear();
    _selected = null;
    notifyListeners();
  }
}

/// 객체의 화면상 모서리 (PDF 좌표). [anchor]는 왼쪽 위(크기를 바꿀 때 고정), [handle]은 오른쪽 아래.
({double ax, double ay, double hx, double hy}) screenCorners(PageObjectInfo o, int quarterTurns) {
  final axes = screenAxes(quarterTurns);
  double pick(double direction, double low, double high) => direction > 0 ? high : low;
  // 왼쪽 위 = (위 - 오른쪽) 방향으로 가장 먼 모서리, 오른쪽 아래 = 그 반대.
  final dx = axes.ux - axes.rx, dy = axes.uy - axes.ry;
  return (
    ax: pick(dx, o.left, o.right),
    ay: pick(dy, o.bottom, o.top),
    hx: pick(-dx, o.left, o.right),
    hy: pick(-dy, o.bottom, o.top),
  );
}

/// 오른쪽 아래 손잡이를 ([x], [y])로 끌었을 때의 배율(가로세로 비율 유지).
double resizeScale(({double ax, double ay, double hx, double hy}) c, double x, double y) {
  final vx = c.hx - c.ax, vy = c.hy - c.ay;
  final length = vx * vx + vy * vy;
  if (length == 0) return 1;
  final s = ((x - c.ax) * vx + (y - c.ay) * vy) / length;
  // 너무 작아져 다시 잡을 수 없게 되지 않도록 대각선 12pt에서 멈춘다.
  return math.max(s, 12 / math.sqrt(length));
}
