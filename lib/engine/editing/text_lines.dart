// 기존 글자를 "줄" 단위로 다룬다. PDF에는 줄이 없고 글자 객체가 조각나 있다(커닝마다 "quar"·"t"·"er").
// 같은 기준선·같은 방향·비슷한 크기로 가까이 붙은 조각을 한 줄로 묶고, 고칠 때는 그 조각들을 치우고
// 첫 조각의 기준선 시작점에 새 글자를 얹는다.
import 'dart:math' as math;

import 'pdfium_editor.dart';
import 'stamp.dart';

typedef Box = ({double left, double bottom, double right, double top});

class TextLine {
  const TextLine({
    required this.page,
    required this.indices,
    required this.text,
    required this.box,
    required this.fontName,
    required this.size,
    required this.color,
    required this.origin,
  });

  final int page;

  /// 이 줄을 이루는 글자 객체 번호들 (왼쪽부터).
  final List<int> indices;
  final String text;
  final Box box;

  /// 가장 긴 조각의 글꼴 (PDF의 BaseFont, 예: `BCDEEE+MalgunGothic`).
  final String fontName;

  /// 실제 글자 크기(pt, 행렬 배율 포함).
  final double size;
  final int color;

  /// 줄의 기준선 시작점과 방향(배율 없는 회전): 새 글자를 놓을 행렬.
  final Matrix origin;

  bool contains(double x, double y) => x >= box.left && x <= box.right && y >= box.bottom && y <= box.top;
}

/// 객체의 실제 글자 크기와 방향. PDFium의 글자 크기가 행렬 배율을 포함하는지는 PDF 만든 곳마다 달라서(Edge: 크기 32 × 행렬 0.75),
/// 두 후보 중 객체의 높이에 더 가까운 것을 고른다.
({double size, Matrix rotation}) textGeometry(PageObjectInfo o) {
  final m = o.matrix;
  final scale = math.sqrt((m.a * m.d - m.b * m.c).abs());
  final s = scale == 0 ? 1.0 : scale;
  final rotation = (a: m.a / s, b: m.b / s, c: m.c / s, d: m.d / s, e: m.e, f: m.f);
  // 글자의 위쪽 방향으로 잰 높이
  final height = (rotation.c.abs() * (o.right - o.left) + rotation.d.abs() * (o.top - o.bottom));
  final candidates = [o.fontSize, o.fontSize * s].where((c) => c > 0).toList();
  if (candidates.isEmpty) return (size: height, rotation: rotation);
  double distance(double c) => height <= 0 ? (c - o.fontSize).abs() : (math.log(height / c)).abs();
  candidates.sort((x, y) => distance(x).compareTo(distance(y)));
  return (size: candidates.first, rotation: rotation);
}

/// [objects]에서 고칠 수 있는 글자를 줄로 묶는다. [skip]이 참인 객체(치운 것)는 뺀다.
///
/// 글자만 든 폼 객체(이 앱이 고친 줄·한 줄 글자 상자)의 글자가 정확히 한 줄이면 그 폼 하나를 한 줄로 본다:
/// 다시 고칠 때 폼을 통째로 치운다. 여러 줄이거나 글자 밖의 것이 섞인 폼은 고치지 않는다(줄 하나만 치울 수 없다).
List<TextLine> textLines(int page, List<PageObjectInfo> objects, {bool Function(PageObjectInfo o)? skip}) {
  bool skipped(PageObjectInfo o) => skip?.call(o) ?? false;
  final lines = _group(page, [
    for (final o in objects)
      if (o.kind == PageObjectKind.text && !skipped(o)) o,
  ]);
  for (final form in objects) {
    if (form.kind != PageObjectKind.form || form.children.isEmpty || skipped(form)) continue;
    if (form.children.any((c) => c.kind != PageObjectKind.text)) continue;
    final inner = _group(page, form.children);
    if (inner.length != 1) continue;
    final line = inner.single;
    lines.add(
      TextLine(
        page: page,
        indices: [form.index],
        text: line.text,
        box: line.box,
        fontName: line.fontName,
        size: line.size,
        color: line.color,
        origin: line.origin,
      ),
    );
  }
  return lines;
}

List<TextLine> _group(int page, List<PageObjectInfo> pieces) {
  final items = [
    for (final o in pieces)
      if (o.kind == PageObjectKind.text && !o.invisible) (o: o, g: textGeometry(o)),
  ];
  double along(Matrix r, double x, double y) => r.a * x + r.b * y;
  double across(Matrix r, double x, double y) => r.c * x + r.d * y;
  ({double start, double end}) extent(Matrix r, PageObjectInfo o) {
    final xs = [o.left, o.right], ys = [o.bottom, o.top];
    final values = [
      for (final x in xs)
        for (final y in ys) along(r, x, y),
    ];
    return (start: values.reduce(math.min), end: values.reduce(math.max));
  }

  String orientation(Matrix r) => '${r.a.round()},${r.b.round()},${r.c.round()},${r.d.round()}';
  items.sort((x, y) {
    final ox = orientation(x.g.rotation), oy = orientation(y.g.rotation);
    if (ox != oy) return ox.compareTo(oy);
    final r = x.g.rotation;
    final bx = across(r, x.o.matrix.e, x.o.matrix.f), by = across(r, y.o.matrix.e, y.o.matrix.f);
    if ((bx - by).abs() > 0.3 * math.max(x.g.size, y.g.size)) return by.compareTo(bx); // 위 줄 먼저
    return extent(r, x.o).start.compareTo(extent(r, y.o).start);
  });

  final groups = <List<({PageObjectInfo o, ({double size, Matrix rotation}) g})>>[];
  for (final item in items) {
    final group = groups.isEmpty ? null : groups.last;
    final last = group?.last;
    var join = false;
    if (last != null && orientation(last.g.rotation) == orientation(item.g.rotation)) {
      final r = item.g.rotation;
      final size = math.max(last.g.size, item.g.size);
      final baseline = (across(r, last.o.matrix.e, last.o.matrix.f) - across(r, item.o.matrix.e, item.o.matrix.f))
          .abs();
      final gap = extent(r, item.o).start - extent(r, last.o).end;
      join = baseline <= 0.3 * size && (last.g.size - item.g.size).abs() <= 0.2 * size && gap <= 1.5 * size;
    }
    if (join) {
      group!.add(item);
    } else {
      groups.add([item]);
    }
  }

  final lines = <TextLine>[];
  for (final group in groups) {
    final buffer = StringBuffer();
    for (var i = 0; i < group.length; i++) {
      final text = group[i].o.text;
      if (i > 0) {
        final r = group[i].g.rotation;
        final gap = extent(r, group[i].o).start - extent(r, group[i - 1].o).end;
        final before = buffer.toString();
        if (gap > 0.2 * group[i].g.size &&
            before.isNotEmpty &&
            !before.endsWith(' ') &&
            text.isNotEmpty &&
            !text.startsWith(' ')) {
          buffer.write(' ');
        }
      }
      buffer.write(text);
    }
    final text = buffer.toString().replaceAll(RegExp(r'\s+$'), '');
    if (text.trim().isEmpty) continue;
    // 크기·글꼴·색은 가장 긴 조각에서, 시작점은 첫 조각의 시작을 대표 조각의 기준선에 맞춘 곳.
    final main = group.reduce((x, y) => y.o.text.trim().length > x.o.text.trim().length ? y : x);
    final r = main.g.rotation;
    final start = along(r, group.first.o.matrix.e, group.first.o.matrix.f);
    final baseline = across(r, main.o.matrix.e, main.o.matrix.f);
    // (along, across) → (x, y): 회전이 정규직교라 역변환은 전치다.
    final x = r.a * start + r.c * baseline, y = r.b * start + r.d * baseline;
    lines.add(
      TextLine(
        page: page,
        indices: [for (final item in group) item.o.index],
        text: text,
        box: (
          left: group.map((i) => i.o.left).reduce(math.min),
          bottom: group.map((i) => i.o.bottom).reduce(math.min),
          right: group.map((i) => i.o.right).reduce(math.max),
          top: group.map((i) => i.o.top).reduce(math.max),
        ),
        fontName: main.o.fontName,
        size: main.g.size,
        color: main.o.fillColor,
        origin: (a: r.a, b: r.b, c: r.c, d: r.d, e: x, f: y),
      ),
    );
  }
  return lines;
}

/// 기준선이 [baseline]pt 위에 있는 도장을 줄의 기준선 시작점([origin])에 놓는 행렬.
Matrix stampOnBaseline(Matrix origin, double baseline) => (
  a: origin.a,
  b: origin.b,
  c: origin.c,
  d: origin.d,
  e: origin.e - baseline * origin.c,
  f: origin.f - baseline * origin.d,
);
