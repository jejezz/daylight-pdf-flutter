import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import '../engine/editing/pdfium_editor.dart';
import '../engine/editing/text_lines.dart';
import 'page_edit_state.dart';

/// 끌고 있는 동안의 미리 보기: 어느 객체가 어디로 가는지 (PDF 좌표).
typedef EditPreview = ({ObjectRef ref, double scale, double dx, double dy});

/// 손잡이를 잡았다고 보는 화면 거리(px).
const _handleReach = 12.0;

/// 그림 편집 도구가 켜져 있을 때 뷰어 위에서 마우스 입력을 받는다: 눌러 고르고, 끌어 옮기고, 오른쪽 아래 손잡이로 크기를 바꾼다.
/// 테두리는 [editOutlines]가 쪽 위에 그린다.
class EditLayer extends StatefulWidget {
  const EditLayer({
    super.key,
    required this.controller,
    required this.state,
    required this.preview,
    required this.onTransform,
  });

  final PdfViewerController controller;
  final PageEditState state;
  final ValueNotifier<EditPreview?> preview;
  final void Function(double scale, double dx, double dy) onTransform;

  @override
  State<EditLayer> createState() => _EditLayerState();
}

class _EditLayerState extends State<EditLayer> {
  int? _pointer;
  Offset? _downLocal;
  PdfPoint? _downAt;
  PdfPage? _page;

  /// 크기를 바꾸는 중이면 시작할 때의 모서리, 옮기는 중이면 null.
  ({double ax, double ay, double hx, double hy})? _resize;

  PdfPageHitTestResult? _hit(Offset local) =>
      widget.controller.getPdfPageHitTestResult(local, useDocumentLayoutCoordinates: false);

  void _down(PointerDownEvent e) {
    if (_pointer != null || e.buttons != 1 && e.buttons != 0) return;
    final hit = _hit(e.localPosition);
    if (hit == null) {
      widget.state.select(null);
      return;
    }
    final page = hit.page.pageNumber - 1;
    final x = hit.offset.x, y = hit.offset.y;
    final turns = hit.page.rotation.index;
    // 고른 것의 손잡이를 잡았는지 먼저 본다.
    _resize = null;
    final selected = widget.state.selectedObject;
    if (selected != null && widget.state.selected!.page == page) {
      final c = screenCorners(selected, turns);
      final reach = _handleReach / widget.controller.currentZoom;
      if ((x - c.hx).abs() <= reach && (y - c.hy).abs() <= reach) _resize = c;
    }
    if (_resize == null && widget.state.selectAt(page, x, y) == null) return;
    _pointer = e.pointer;
    _downLocal = e.localPosition;
    _downAt = hit.offset;
    _page = hit.page;
  }

  ({double scale, double dx, double dy})? _change(Offset local) {
    final hit = _hit(local);
    if (hit == null || hit.page.pageNumber != _page!.pageNumber) return null; // 다른 쪽으로는 옮기지 않는다
    final resize = _resize;
    if (resize == null) return (scale: 1, dx: hit.offset.x - _downAt!.x, dy: hit.offset.y - _downAt!.y);
    final s = resizeScale(resize, hit.offset.x, hit.offset.y);
    return (scale: s, dx: resize.ax * (1 - s), dy: resize.ay * (1 - s));
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _pointer) return;
    final change = _change(e.localPosition);
    final ref = widget.state.selected;
    if (change == null || ref == null) return;
    widget.preview.value = (ref: ref, scale: change.scale, dx: change.dx, dy: change.dy);
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _pointer) return;
    final moved = (e.localPosition - _downLocal!).distance > 3;
    final preview = widget.preview.value;
    _pointer = null;
    widget.preview.value = null;
    if (moved && preview != null) widget.onTransform(preview.scale, preview.dx, preview.dy);
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent, // 휠 스크롤·확대는 아래 뷰어가 계속 받는다
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: (e) {
      if (e.pointer != _pointer) return;
      _pointer = null;
      widget.preview.value = null;
    },
    child: const MouseRegion(opaque: false, cursor: SystemMouseCursors.move, child: SizedBox.expand()),
  );
}

/// 쪽 위에 고를 수 있는 객체의 테두리를 그린다. 고른 것은 굵게 하고 오른쪽 아래에 손잡이를 단다.
List<Widget> editOutlines({
  required PageEditState state,
  required ValueNotifier<EditPreview?> preview,
  required PdfPage page,
  required Size size,
  required Color color,
}) {
  final pageIndex = page.pageNumber - 1;
  Rect rect(PageObjectInfo o, [EditPreview? change]) {
    final s = change?.scale ?? 1, dx = change?.dx ?? 0, dy = change?.dy ?? 0;
    return PdfRect(
      o.left * s + dx,
      o.top * s + dy,
      o.right * s + dx,
      o.bottom * s + dy,
    ).toRect(page: page, scaledPageSize: size);
  }

  return [
    Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder(
          valueListenable: preview,
          builder: (context, change, _) => CustomPaint(
            key: ValueKey('editOutlines$pageIndex'),
            painter: _OutlinePainter([
              for (final o in state.selectable(pageIndex))
                if (state.selected == (page: pageIndex, index: o.index))
                  (rect: rect(o, change), selected: true)
                else
                  (rect: rect(o), selected: false),
            ], color),
          ),
        ),
      ),
    ),
  ];
}

/// 글자 고치기 도구: 고칠 수 있는 줄마다 옅은 테두리.
List<Widget> lineOutlines({
  required List<TextLine> lines,
  required PdfPage page,
  required Size size,
  required Color color,
}) => [
  Positioned.fill(
    child: IgnorePointer(
      child: CustomPaint(
        key: ValueKey('lineOutlines${page.pageNumber - 1}'),
        painter: _OutlinePainter([
          for (final line in lines)
            (
              rect: PdfRect(
                line.box.left,
                line.box.top,
                line.box.right,
                line.box.bottom,
              ).toRect(page: page, scaledPageSize: size),
              selected: false,
            ),
        ], color),
      ),
    ),
  ),
];

class _OutlinePainter extends CustomPainter {
  _OutlinePainter(this.boxes, this.color);

  final List<({Rect rect, bool selected})> boxes;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (final box in boxes) {
      canvas.drawRect(
        box.rect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = box.selected ? 2 : 1
          ..color = box.selected ? color : color.withValues(alpha: 0.5),
      );
      if (!box.selected) continue;
      final handle = Rect.fromCircle(center: box.rect.bottomRight, radius: 5);
      canvas
        ..drawRect(handle, Paint()..color = Colors.white)
        ..drawRect(
          handle,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = color,
        );
    }
  }

  @override
  bool shouldRepaint(_OutlinePainter old) => true;
}
