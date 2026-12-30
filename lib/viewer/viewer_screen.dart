import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey, rootBundle;
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../convert/conversion_error.dart';
import '../convert/error_text.dart';
import '../convert/image_to_pdf.dart';
import '../engine/annotations/annotation_specs.dart';
import '../engine/annotations/pdfium_annotations.dart';
import '../engine/editing/pdfium_editor.dart';
import '../engine/editing/stamp.dart';
import '../engine/editing/text_lines.dart';
import '../l10n/app_localizations.dart';
import '../pages/page_tools_screen.dart';
import '../platform/platform_kind.dart';
import '../pages/pdf_dialogs.dart';
import '../pages/source_holder.dart';
import '../print/print_dialog.dart';
import '../theme/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/page_thumbnail.dart';
import '../widgets/status_pill.dart';
import '../window/window_title.dart';
import 'annotation_panel.dart';
import 'annotation_state.dart';
import 'annotation_toolbar.dart';
import 'bookmarks.dart';
import 'bookmarks_panel.dart';
import 'draw_layer.dart';
import 'edit_layer.dart';
import 'clipboard_image.dart';
import 'font_choice.dart';
import 'link_handler.dart';
import 'note_dialog.dart';
import 'outline_panel.dart';
import 'page_edit_state.dart';
import 'password_dialog.dart';
import 'search_bar.dart';
import 'text_box_dialog.dart';
import 'note_hit.dart';
import 'text_boxes.dart';

/// PDF 보기 화면: 본문 + 접을 수 있는 썸네일 사이드바, 쪽 번호와 확대/축소, 주석 도구와 주석 목록.
/// 주석은 열린 문서에 바로 쓰이고 [저장]으로 새 파일(또는 같은 이름)에 담긴다.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.path});

  final String path;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> implements SourceHolder {
  final _controller = PdfViewerController();

  /// 글자 찾기. 문서가 열린 뒤에야 만들 수 있다 (`onViewerReady`).
  PdfTextSearcher? _searcher;
  final _annotations = AnnotationState();
  late final _edits = PageEditState(_annotations);
  final _editPreview = ValueNotifier<EditPreview?>(null);

  /// 문서를 고쳐도 되는지 한 번 확인한 결과.
  bool? _editAllowed;

  /// 암호 PDF를 연 암호 (지운 객체를 빼고 저장하려면 사본을 다시 열어야 한다).
  String? _password;
  bool _showThumbnails = true;
  bool _showSearch = false;
  _Sidebar _sidebar = _Sidebar.pages;
  List<PdfOutlineNode> _outline = const [];
  final _bookmarkStore = BookmarkStore();
  List<int> _bookmarks = const [];

  /// 사용자가 끌어서 정한 왼쪽 사이드바 너비. 없으면 탭마다 기본 너비.
  double? _sidebarWidth;
  static const _sidebarWidthKey = 'viewer_sidebar_width';
  static const _sidebarMin = 148.0;
  static const _sidebarMax = 480.0;
  int _passwordAttempts = 0;
  bool _showList = false;
  bool _allowPop = false;

  /// 새 메모에 넣을 아이콘 SVG (PDF 안의 메모 모양이 된다). 읽기 전이거나 실패하면 null → 뷰어 기본 아이콘.
  String? _noteIconSvg;

  String get _name => p.basename(widget.path);

  /// 페이지 도구가 이 파일을 덮어쓰는 동안 문서를 놓아 둔 상태 (Windows는 열린 파일 위로 덮어쓸 수 없다).
  bool _released = false;

  @override
  String get path => widget.path;

  @override
  Future<bool> release() async {
    if (_annotations.dirty) return false; // 저장하지 않은 주석을 잃지 않는다
    _searcher?.dispose();
    _searcher = null;
    setState(() => _released = true);
    // 뷰어가 사라져 문서가 닫히고, 작업 스레드가 파일을 놓을 때까지 잠깐 기다린다.
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return true;
  }

  @override
  void reacquire() {
    if (!mounted) return;
    _annotations.resetHistory();
    _edits.reset();
    _editAllowed = null;
    setState(() => _released = false);
  }

  PdfDocument? get _document => _controller.isReady ? _controller.document : null;

  bool _sidebarDecided = false;

  @override
  void initState() {
    super.initState();
    _annotations.addListener(_onToolChanged);
    _syncWindowTitle();
    _loadNoteIcon();
    _loadSidebarWidth();
    _bookmarkStore.load(widget.path).then((pages) {
      if (mounted) setState(() => _bookmarks = pages);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_sidebarDecided) {
      _sidebarDecided = true;
      // 좁은 화면(세로로 든 태블릿, 폰)에서는 썸네일 사이드바가 쪽을 가리므로 처음엔 닫아 둔다.
      if (isMobilePlatform && MediaQuery.sizeOf(context).width < 900) _showThumbnails = false;
    }
  }

  Future<void> _loadSidebarWidth() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getDouble(_sidebarWidthKey);
      if (saved != null && mounted) setState(() => _sidebarWidth = saved.clamp(_sidebarMin, _sidebarMax));
    } on Object {
      // 못 읽으면 기본 너비
    }
  }

  Future<void> _saveSidebarWidth() async {
    final width = _sidebarWidth;
    if (width == null) return;
    try {
      await (await SharedPreferences.getInstance()).setDouble(_sidebarWidthKey, width);
    } on Object {
      // 저장 못 해도 이번에는 바뀐 채로 쓴다
    }
  }

  double get _effectiveSidebarWidth => _sidebarWidth ?? (_sidebar == _Sidebar.pages ? 148.0 : 248.0);

  Future<void> _loadNoteIcon() async {
    try {
      _noteIconSvg = await rootBundle.loadString('assets/annotations/note_icon.svg');
    } on Object {
      _noteIconSvg = null; // 아이콘을 못 읽어도 메모는 달 수 있다 (뷰어 기본 아이콘)
    }
  }

  @override
  void dispose() {
    _searcher?.dispose();
    _annotations.removeListener(_onToolChanged);
    _edits.dispose();
    _editPreview.dispose();
    _annotations.dispose();
    unawaited(setWindowTitle());
    super.dispose();
  }

  /// 암호로 보호된 PDF의 암호를 묻는다. pdfrx는 null(취소)이나 맞는 암호가 나올 때까지 이 함수를 되풀이해서 부른다.
  Future<String?> _askPassword() async {
    if (!mounted) return null;
    return _password = await showPasswordDialog(context, fileName: _name, wrong: _passwordAttempts++ > 0);
  }

  Future<void> _loadOutline(PdfDocument document) async {
    try {
      final nodes = await document.loadOutline();
      if (mounted) setState(() => _outline = nodes);
    } on Object {
      // 목차를 못 읽어도 문서는 볼 수 있다
    }
  }

  /// 지금 보는 쪽에 북마크를 달거나 지운다.
  Future<void> _toggleBookmark() async {
    if (!_controller.isReady) return;
    final pages = await _bookmarkStore.toggle(widget.path, _controller.pageNumber ?? 1);
    if (mounted) setState(() => _bookmarks = pages);
  }

  Future<void> _removeBookmark(int page) async {
    final pages = await _bookmarkStore.remove(widget.path, page);
    if (mounted) setState(() => _bookmarks = pages);
  }

  void _toggleSearch() {
    if (_searcher == null) return; // 문서가 아직 안 열렸다
    setState(() => _showSearch = !_showSearch);
    if (!_showSearch) _searcher?.resetTextSearch();
  }

  /// 보기 맞춤: 너비에 맞춤, 쪽에 맞춤, 실제 크기.
  Future<void> _fit(_Fit fit) async {
    if (!_controller.isReady) return;
    final page = _controller.pageNumber ?? 1;
    switch (fit) {
      case _Fit.width:
        final m = _controller.calcMatrixFitWidthForPage(pageNumber: page);
        if (m != null) await _controller.goTo(m);
      case _Fit.page:
        final m = _controller.calcMatrixForFit(pageNumber: page);
        if (m != null) await _controller.goTo(m);
      case _Fit.actual:
        final view = _controller.viewSize;
        final center = _controller.localToDocument(Offset(view.width / 2, view.height / 2));
        await _controller.goTo(_controller.calcMatrixFor(center, zoom: 1.0));
    }
  }

  /// 글자를 고르면(터치는 길게 눌러서) 그 자리에 뜨는 도구줄: 형광펜, 밑줄, 복사, 모두 선택.
  /// pdfrx 기본 도구줄은 Material 문구가 없으면 오류 화면이 뜨고(Android에서 확인), 우리 문구로 쓰고 싶어서 직접 만든다.
  Widget? _selectionMenu(BuildContext context, PdfViewerContextMenuBuilderParams params) {
    if (!params.isTextSelectionEnabled) return null;
    final l10n = AppLocalizations.of(context);
    final delegate = params.textSelectionDelegate;
    final entries = <(String, VoidCallback)>[
      if (delegate.hasSelectedText) ...[
        (l10n.annotTypeHighlight, () => _applyToSelection(underline: false)),
        (l10n.annotTypeUnderline, () => _applyToSelection(underline: true)),
        if (delegate.isCopyAllowed) (l10n.viewerCopy, delegate.copyTextSelection),
      ],
      if (!delegate.isSelectingAllText) (l10n.pagesSelectAll, delegate.selectAllText),
    ];
    if (entries.isEmpty) return null;
    final size = MediaQuery.sizeOf(context);
    final left = (params.anchorA.dx - 110).clamp(8.0, math.max(8.0, size.width - 330)).toDouble();
    return Positioned(
      left: left,
      top: params.anchorA.dy + 14,
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(AppRadius.chip),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (label, action) in entries)
              TextButton(
                onPressed: () {
                  params.dismissContextMenu();
                  action();
                },
                child: Text(label),
              ),
          ],
        ),
      ),
    );
  }

  /// 그 쪽의 위에 맞춰 이동한다. 기본값은 마지막 쪽만 아래에 맞춰(pdfrx `pageAnchorEnd`) 3쪽짜리 문서의 3쪽을 누르면
  /// 쪽 맨 아래가 보였다. 우리는 항상 쪽의 처음부터 보여 준다.
  Future<void> _goToPage(int pageNumber) => _controller.goToPage(pageNumber: pageNumber, anchor: PdfPageAnchor.top);

  /// 선택한 글자에 형광펜/밑줄을 단다.
  Future<void> _applyToSelection({required bool underline}) async {
    final l10n = AppLocalizations.of(context);
    final document = _document;
    if (document == null) return;
    final ranges = await _controller.textSelectionDelegate.getSelectedTextRanges();
    final specs = <PdfAnnotationSpec>[];
    for (final range in ranges) {
      final boxes = lineBoxes(range.pageText.charRects, range.start, range.end);
      if (boxes.isEmpty) continue;
      final pageIndex = range.pageNumber - 1;
      specs.add(
        underline
            ? UnderlineSpec(pageIndex: pageIndex, color: _annotations.color, boxes: boxes)
            : HighlightSpec(pageIndex: pageIndex, color: _annotations.color, boxes: boxes),
      );
    }
    if (specs.isEmpty) {
      if (mounted) showMessage(context, l10n.annotSelectTextFirst);
      return;
    }
    await _add(specs);
    await _controller.textSelectionDelegate.clearTextSelection();
  }

  Future<void> _add(List<PdfAnnotationSpec> specs) async {
    final document = _document;
    if (document == null) return;
    try {
      await _annotations.add(document, specs);
    } on Object {
      if (mounted) showMessage(context, AppLocalizations.of(context).annotFailed);
    }
  }

  DrawTool _lastTool = DrawTool.none;

  bool get _editing => const {DrawTool.textBox, DrawTool.objects, DrawTool.editText}.contains(_annotations.tool);

  /// 편집 도구를 켜면 고쳐도 되는 문서인지 확인하고, 그림 편집을 벗어나면 선택을 푼다.
  bool? _titleDirty;

  /// 창 제목의 파일 이름과 저장 안 됨 표시. 알림이 잦으므로 바뀔 때만 보낸다.
  void _syncWindowTitle() {
    final dirty = _annotations.dirty;
    if (dirty == _titleDirty) return;
    _titleDirty = dirty;
    unawaited(setWindowTitle(file: _name, dirty: dirty));
  }

  void _onToolChanged() {
    _syncWindowTitle();
    final tool = _annotations.tool;
    if (tool == _lastTool) return;
    _lastTool = tool;
    if (tool != DrawTool.objects) _edits.select(null);
    if (_editing) _checkEditable();
  }

  Future<void> _checkEditable() async {
    final document = _document;
    if (document == null) return;
    if (_editAllowed == null) {
      final l10n = AppLocalizations.of(context);
      final rights = await PdfiumEditor.editability(document);
      if (!mounted) return;
      _editAllowed = rights.modifyAllowed;
      if (rights.modifyAllowed && rights.signatures > 0) showMessage(context, l10n.editSignedWarning);
    }
    if (_editAllowed == false && _editing) {
      showMessage(context, AppLocalizations.of(context).editNotAllowed);
      _annotations.toggleTool(_annotations.tool);
    }
  }

  /// 편집 한 건을 하고, 실패하면 알린다.
  Future<void> _edit(Future<void> Function(PdfDocument document) action) async {
    final document = _document;
    if (document == null || _editAllowed == false || _annotations.busy) return;
    try {
      await action(document);
    } on Object catch (error, stack) {
      debugPrint('page edit failed: $error\n$stack');
      if (mounted) showMessage(context, AppLocalizations.of(context).annotFailed);
    }
  }

  bool _textDialogOpen = false;

  /// 글자 상자 도구로 쪽을 클릭했다: 글자를 묻고, 클릭한 곳이 왼쪽 위가 되게 놓은 뒤 옮길 수 있게 고른다.
  bool get _korean => Localizations.localeOf(context).languageCode == 'ko';

  Future<FontPlan> _fonts({String? pdfFont}) =>
      fontPlan(pdfFont: pdfFont, korean: _korean, builtInLabel: AppLocalizations.of(context).editFontBuiltIn);

  /// 글자 상자 도구로 쪽을 클릭했다: 글자를 묻고, 클릭한 곳이 왼쪽 위가 되게 놓은 뒤 옮길 수 있게 고른다.
  Future<void> _addTextBox(int pageIndex, PdfPoint at) async {
    final document = _document;
    if (document == null || _textDialogOpen || _editAllowed == false) return;
    final l10n = AppLocalizations.of(context);
    _textDialogOpen = true;
    final TextInput? input;
    try {
      final fonts = await _fonts();
      if (!mounted) return;
      input = await showTextDialog(context, title: l10n.editTextTitle, actionLabel: l10n.annotNoteAdd, fonts: fonts);
    } finally {
      _textDialogOpen = false;
    }
    if (input == null || !mounted) return;
    final page = document.pages[pageIndex];
    final turns = page.rotation.index;
    await _edit((document) async {
      // 화면 오른쪽 끝까지 남은 폭에서 줄을 바꾼다.
      final axes = screenAxes(turns);
      final fromLeft = axes.rx > 0
          ? at.x
          : axes.rx < 0
          ? page.width - at.x
          : axes.ry > 0
          ? at.y
          : page.width - at.y;
      final stamp = await textStamp(
        input!.text,
        font: input.fontBytes,
        size: input.size,
        color: input.color,
        maxWidth: math.max(page.width - fromLeft - 8, input.size * 4),
      );
      await _edits.add(document, pageIndex, stamp, x: at.x, y: at.y, quarterTurns: turns);
    });
    _selectAdded(DrawTool.textBox);
  }

  /// 방금 넣은 것을 옮길 수 있게 그림 편집 도구로 바꾸고 고른 채로 둔다.
  void _selectAdded(DrawTool from) {
    if (!mounted || _annotations.tool != from) return;
    final added = _edits.selected;
    _annotations.toggleTool(DrawTool.objects);
    _edits.select(added);
  }

  /// 글자 고치기 도구로 쪽을 클릭했다: 그 줄의 글자를 같은 글꼴(이 컴퓨터에 있으면)·크기·색으로 고치는 창을 연다.
  Future<void> _editLine(int pageIndex, PdfPoint at) async {
    final document = _document;
    if (document == null || _textDialogOpen || _editAllowed == false) return;
    final l10n = AppLocalizations.of(context);
    _textDialogOpen = true;
    final TextInput? input;
    final TextLine? line;
    try {
      await _edits.load(document, pageIndex);
      line = _edits.lineAt(pageIndex, at.x, at.y);
      if (line == null) {
        if (mounted) showMessage(context, l10n.editNoLine);
        return;
      }
      final fonts = await _fonts(pdfFont: line.fontName);
      if (!mounted) return;
      input = await showTextDialog(
        context,
        title: l10n.editLineTitle,
        actionLabel: l10n.editApply,
        fonts: fonts,
        initialText: line.text,
        initialSize: line.size,
        initialColor: line.color | 0xFF000000,
        multiline: false,
        note: l10n.editLineNote,
      );
    } finally {
      _textDialogOpen = false;
    }
    if (input == null || !mounted) return;
    await _edit((document) async {
      final stamp = await lineStamp(input!.text, font: input.fontBytes, size: input.size, color: input.color);
      await _edits.replaceLine(document, line!, stamp);
    });
    _selectAdded(DrawTool.editText);
  }

  /// 그림 파일을 고르게 한다. 읽을 수 없으면 알리고 null.
  Future<({Uint8List bytes, int width, int height})?> _pickImage() async {
    final l10n = AppLocalizations.of(context);
    final file = await openFile(
      acceptedTypeGroups: [XTypeGroup(label: l10n.editImageTypes, extensions: ImageToPdf.extensions.toList())],
    );
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    final size = imagePixelSize(bytes);
    if (size == null) {
      if (mounted) showMessage(context, l10n.editImageFailed);
      return null;
    }
    return (bytes: bytes, width: size.width, height: size.height);
  }

  /// 지금 보는 쪽 가운데에 그림을 넣는다.
  Future<void> _insertImage() async => _placeImage(await _pickImage());

  /// 클립보드의 그림(화면 캡처·복사한 그림 파일)을 지금 쪽 가운데에 넣는다.
  Future<void> _pasteImage() async {
    if (_document == null) return;
    final l10n = AppLocalizations.of(context);
    Uint8List? bytes;
    try {
      bytes = await readClipboardImage();
    } on Object {
      bytes = null;
    }
    if (!mounted) return;
    final size = bytes == null ? null : imagePixelSize(bytes);
    if (bytes == null || size == null) {
      showMessage(context, l10n.editPasteEmpty);
      return;
    }
    await _placeImage((bytes: bytes, width: size.width, height: size.height));
  }

  Future<void> _placeImage(({Uint8List bytes, int width, int height})? image) async {
    final document = _document;
    if (image == null || document == null || !mounted) return;
    final pageIndex = (_controller.pageNumber ?? 1) - 1;
    final page = document.pages[pageIndex];
    final turns = page.rotation.index;
    // 1px = 1pt에서 시작해 쪽의 60%를 넘으면 줄인다. (page.width/height는 화면에 보이는 방향의 크기)
    final scale = [1.0, page.width * 0.6 / image.width, page.height * 0.6 / image.height].reduce(math.min);
    final width = image.width * scale, height = image.height * scale;
    // 쪽의 PDF 좌표 가운데에 놓는다: 왼쪽 위 = 가운데 - 오른쪽*폭/2 + 위*높이/2.
    final odd = turns.isOdd;
    final cx = (odd ? page.height : page.width) / 2, cy = (odd ? page.width : page.height) / 2;
    final axes = screenAxes(turns);
    await _edit((document) async {
      final stamp = await imageStamp(image.bytes, width: width, height: height);
      await _edits.add(
        document,
        pageIndex,
        stamp,
        x: cx - axes.rx * width / 2 + axes.ux * height / 2,
        y: cy - axes.ry * width / 2 + axes.uy * height / 2,
        quarterTurns: turns,
      );
    });
  }

  /// 고른 그림을 다른 파일로 바꾼다: 같은 왼쪽 위에서, 원래 자리에 들어가는 크기로.
  Future<void> _replaceImage() async {
    final old = _edits.selectedObject;
    final ref = _edits.selected;
    if (old == null || ref == null) return;
    final image = await _pickImage();
    final document = _document;
    if (image == null || document == null || !mounted) return;
    final turns = document.pages[ref.page].rotation.index;
    final boxWidth = turns.isOdd ? old.top - old.bottom : old.right - old.left;
    final boxHeight = turns.isOdd ? old.right - old.left : old.top - old.bottom;
    final scale = math.min(boxWidth / image.width, boxHeight / image.height);
    final corner = screenCorners(old, turns);
    await _edit((document) async {
      final stamp = await imageStamp(image.bytes, width: image.width * scale, height: image.height * scale);
      _edits.select(ref);
      await _edits.replaceSelected(document, stamp, x: corner.ax, y: corner.ay, quarterTurns: turns);
    });
  }

  Future<void> _deleteSelected() => _edit(_edits.deleteSelected);

  /// 저장·인쇄할 PDF (지운 객체는 빠진다).
  Future<Uint8List> _exportBytes(PdfDocument document) => _edits.export(document, password: _password);

  /// 메모 도구가 켜진 채 쓰는 도구는 끈다. 메모는 하나씩 입력하는 것이라, 놓고 나면 곧바로 아이콘에 마우스를 올리거나
  /// 눌러 내용을 볼 수 있어야 한다 (도구가 켜져 있으면 입력 층이 아이콘을 덮는다).
  void _endNotePlacement() {
    if (_annotations.tool == DrawTool.note) _annotations.toggleTool(DrawTool.note);
  }

  /// 메모 창이 열려 있는 동안 같은 누르기가 한 번 더 들어와도 창을 또 열지 않는다.
  /// (입력이 뷰어와 그리기 층 양쪽에 전달되므로, 타이밍에 따라 두 처리기가 모두 불릴 수 있다.)
  bool _noteDialogOpen = false;

  Future<void> _addNote(int pageIndex, PdfPoint at) async {
    if (_noteDialogOpen) return;
    // 기존 메모 아이콘을 누른 것이면 새 메모를 놓는 대신 그 메모를 연다.
    final existing = noteAt(_annotations.items, pageIndex, at);
    if (existing != null) {
      _endNotePlacement();
      await _openNote(existing);
      return;
    }
    final l10n = AppLocalizations.of(context);
    _noteDialogOpen = true;
    final text = await showDialog<String>(
      context: context,
      builder: (context) {
        final field = TextEditingController();
        return AlertDialog(
          title: Text(l10n.annotNoteTitle),
          content: TextField(
            controller: field,
            autofocus: true,
            maxLines: 5,
            minLines: 2,
            decoration: InputDecoration(hintText: l10n.annotNoteHint),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: () => Navigator.pop(context, field.text.trim()), child: Text(l10n.annotNoteAdd)),
          ],
        );
      },
    );
    _noteDialogOpen = false;
    if (text == null || text.isEmpty) return;
    _endNotePlacement();
    await _add([
      NoteSpec(
        pageIndex: pageIndex,
        color: _annotations.color,
        x: at.x,
        y: (at.y - NoteSpec.iconSize).clamp(0, double.infinity),
        text: text,
        iconSvg: _noteIconSvg,
      ),
    ]);
  }

  bool get _isMac => defaultTargetPlatform == TargetPlatform.macOS;

  /// 마지막으로 한 주석 일을 되돌린다 (⌘Z / Ctrl+Z).
  Future<void> _undo() async {
    final document = _document;
    if (document == null || !_annotations.canUndo || _annotations.busy) return;
    try {
      await _annotations.undo(document);
    } on Object {
      if (mounted) showMessage(context, AppLocalizations.of(context).annotFailed);
    }
  }

  /// 메모를 열어 내용을 읽고, 고치고, 지운다 (쪽의 메모 아이콘이나 주석 목록의 메모 행에서).
  Future<void> _openNote(ReadAnnotation note) async {
    final document = _document;
    if (document == null || _noteDialogOpen) return;
    _noteDialogOpen = true;
    final NoteDialogResult? result;
    try {
      result = await showNoteDialog(context, initialText: note.contents, pageNumber: note.pageIndex + 1);
    } finally {
      _noteDialogOpen = false;
    }
    if (result == null || !mounted) return;
    try {
      switch (result.action) {
        case NoteDialogAction.save:
          await _annotations.editNote(document, note, result.text);
        case NoteDialogAction.delete:
          await _annotations.remove(document, note);
      }
    } on Object {
      if (mounted) showMessage(context, AppLocalizations.of(context).annotFailed);
    }
  }

  /// 쪽 위의 메모 아이콘 자리에 얹는 투명한 영역: 마우스를 올리면 내용이 툴팁으로 보이고, 누르면 메모 창이 열린다.
  /// 누르기는 pdfrx가 권하는 [PdfOverlayInteractionRegion]으로 받아 뷰어의 끌기·글자 선택을 방해하지 않는다.
  List<Widget> _noteHotspots(Rect pageRect, PdfPage page) {
    // 그리는 도구가 켜져 있는 동안은 그리기 층이 메모 아이콘 누르기(기존 메모 열기)를 처리한다. 입력이 아래 뷰어에도 전달되므로
    // 여기서도 처리하면 메모 창이 두 번 뜬다.
    if (_annotations.drawing) return const [];
    final notes = _annotations.items.where((a) => a.subtype == 1 && a.pageIndex == page.pageNumber - 1);
    return [
      for (final note in notes)
        if (note.rect.right > note.rect.left && note.rect.top > note.rect.bottom)
          Positioned.fromRect(
            rect: PdfRect(
              note.rect.left,
              note.rect.top,
              note.rect.right,
              note.rect.bottom,
            ).toRect(page: page, scaledPageSize: pageRect.size),
            child: _NoteHotspot(note: note, onOpen: () => _openNote(note)),
          ),
    ];
  }

  Future<void> _delete(ReadAnnotation annotation) async {
    final document = _document;
    if (document == null) return;
    try {
      await _annotations.remove(document, annotation);
    } on Object {
      if (mounted) showMessage(context, AppLocalizations.of(context).annotFailed);
    }
  }

  /// 지금 문서(저장 안 한 주석 포함)를 인쇄 설정 창에 넘긴다.
  Future<void> _print() async {
    final document = _document;
    if (document == null || _annotations.busy) return;
    final l10n = AppLocalizations.of(context);
    try {
      final bytes = await _exportBytes(document);
      if (!mounted) return;
      await showPrintDialog(
        context,
        pdfBytes: bytes,
        pageCount: document.pages.length,
        currentPage: _controller.pageNumber ?? 1,
        jobName: _name,
      );
    } on Object {
      if (mounted) showMessage(context, l10n.printFailed);
    }
  }

  /// 모바일 저장: 경로를 고르는 저장 창(`getSaveLocation`)이 Android에 없어서, 시스템 "문서 만들기" 창에 바이트를 넘겨 사본으로 저장한다.
  Future<bool> _saveMobile(PdfDocument document) async {
    final l10n = AppLocalizations.of(context);
    try {
      final bytes = await _exportBytes(document);
      final fileName = '${p.basenameWithoutExtension(widget.path)}-annotated.pdf';
      final saved = await FilePicker.saveFile(
        dialogTitle: l10n.annotSave,
        fileName: fileName,
        mimeType: 'application/pdf',
        bytes: bytes,
      );
      if (saved == null || !mounted) return false; // 사용자가 취소했다
      _annotations.markSaved();
      showMessage(context, l10n.pagesSaved(fileName)); // 저장 위치의 이름은 내부 번호라, 제안한 이름을 보여 준다
      return true;
    } on Object {
      if (mounted) showMessage(context, l10n.annotFailed);
      return false;
    }
  }

  /// 주석이 든 PDF를 저장한다. 저장했으면 true.
  Future<bool> _save() async {
    final l10n = AppLocalizations.of(context);
    final document = _document;
    if (document == null) return false;
    if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) {
      return _saveMobile(document);
    }
    final target = await pickPdfSavePath(
      l10n,
      suggestedName: '${p.basenameWithoutExtension(widget.path)}-annotated.pdf',
      initialDirectory: p.dirname(widget.path),
    );
    if (target == null || !mounted) return false;
    try {
      final bytes = await _exportBytes(document);
      final temp = File('$target.tmp')..writeAsBytesSync(bytes, flush: true);
      temp.renameSync(target);
    } on FileSystemException {
      if (mounted) {
        showMessage(
          context,
          conversionErrorText(l10n, ConversionException(ConversionErrorKind.writeFailed, fileName: p.basename(target))),
        );
      }
      return false;
    }
    _annotations.markSaved();
    if (mounted) showSavedMessage(context, l10n.pagesSaved(p.basename(target)), path: target);
    return true;
  }

  /// 저장하지 않은 주석이 있으면 나가기 전에 묻는다.
  Future<void> _confirmLeave() async {
    final l10n = AppLocalizations.of(context);
    final choice = await showDialog<_Leave>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.annotUnsavedTitle),
        content: Text(l10n.annotUnsavedBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, _Leave.stay), child: Text(l10n.commonCancel)),
          TextButton(onPressed: () => Navigator.pop(context, _Leave.discard), child: Text(l10n.annotDiscard)),
          FilledButton(onPressed: () => Navigator.pop(context, _Leave.save), child: Text(l10n.annotSave)),
        ],
      ),
    );
    if (!mounted || choice == null || choice == _Leave.stay) return;
    if (choice == _Leave.save && !await _save()) return;
    if (!mounted) return;
    setState(() => _allowPop = true);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_annotations, _edits]),
      builder: (context, _) => PopScope(
        canPop: _allowPop || !_annotations.dirty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmLeave();
        },
        child: CallbackShortcuts(
          bindings: {
            SingleActivator(LogicalKeyboardKey.keyZ, meta: _isMac, control: !_isMac): _undo,
            SingleActivator(LogicalKeyboardKey.keyP, meta: _isMac, control: !_isMac): _print,
            SingleActivator(LogicalKeyboardKey.keyF, meta: _isMac, control: !_isMac): _toggleSearch,
            SingleActivator(LogicalKeyboardKey.keyD, meta: _isMac, control: !_isMac): _toggleBookmark,
            // 고른 것이 있을 때만 잡는다 (검색칸의 지우기 키를 빼앗지 않게).
            if (_edits.selected != null) ...{
              const SingleActivator(LogicalKeyboardKey.delete): _deleteSelected,
              const SingleActivator(LogicalKeyboardKey.backspace): _deleteSelected,
              const SingleActivator(LogicalKeyboardKey.escape): () => _edits.select(null),
            },
            if (_annotations.tool == DrawTool.objects)
              SingleActivator(LogicalKeyboardKey.keyV, meta: _isMac, control: !_isMac): _pasteImage,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              appBar: AppBar(
                title: Text(_name, overflow: TextOverflow.ellipsis),
                actions: [
                  ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) {
                      if (!_controller.isReady) return const SizedBox.shrink();
                      return StatusPill(label: l10n.viewerPageOf(_controller.pageNumber ?? 1, _controller.pageCount));
                    },
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  _ZoomButtons(
                    controller: _controller,
                    zoomIn: l10n.viewerZoomIn,
                    zoomOut: l10n.viewerZoomOut,
                    fitLabel: l10n.viewerFit,
                    fitWidth: l10n.viewerFitWidth,
                    fitPage: l10n.viewerFitPage,
                    actualSize: l10n.viewerActualSize,
                    onFit: _fit,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  if (_annotations.dirty) ...[
                    StatusPill(label: l10n.annotUnsavedShort, tone: PillTone.warning),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  FilledButton.tonalIcon(
                    onPressed: _annotations.busy ? null : _save,
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: Text(l10n.annotSave),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  ListenableBuilder(
                    listenable: _controller,
                    builder: (context, _) {
                      final marked = _controller.isReady && _bookmarks.contains(_controller.pageNumber ?? 1);
                      final shortcut = _isMac ? '⌘D' : 'Ctrl+D';
                      return IconButton(
                        tooltip: marked ? l10n.bookmarkRemoveTip(shortcut) : l10n.bookmarkAddTip(shortcut),
                        isSelected: marked,
                        icon: const Icon(Icons.bookmark_border_rounded),
                        selectedIcon: const Icon(Icons.bookmark_rounded),
                        onPressed: _toggleBookmark,
                      );
                    },
                  ),
                  IconButton(
                    tooltip: l10n.viewerSearchTip(_isMac ? '⌘F' : 'Ctrl+F'),
                    isSelected: _showSearch,
                    icon: const Icon(Icons.search_rounded),
                    selectedIcon: const Icon(Icons.search_rounded),
                    onPressed: _toggleSearch,
                  ),
                  // 인쇄와 페이지 도구는 데스크톱 기능이다 (폰·태블릿 앱은 읽기와 메모에 집중한다).
                  if (!isMobilePlatform) ...[
                    IconButton(
                      tooltip: l10n.printTip(_isMac ? '⌘P' : 'Ctrl+P'),
                      icon: const Icon(Icons.print_outlined),
                      onPressed: _print,
                    ),
                    IconButton(
                      tooltip: l10n.viewerEditPages,
                      icon: const Icon(Icons.dashboard_customize_outlined),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PageToolsScreen(initialPath: widget.path, holder: this),
                        ),
                      ),
                    ),
                  ],
                  IconButton(
                    tooltip: l10n.viewerThumbnails,
                    isSelected: _showThumbnails,
                    icon: const Icon(Icons.view_sidebar_outlined),
                    selectedIcon: const Icon(Icons.view_sidebar_rounded),
                    onPressed: () => setState(() => _showThumbnails = !_showThumbnails),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                ],
              ),
              body: Column(
                children: [
                  Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: Column(
                      children: [
                        AnnotationToolbar(
                          state: _annotations,
                          onHighlight: () => _applyToSelection(underline: false),
                          onUnderline: () => _applyToSelection(underline: true),
                          showList: _showList,
                          onToggleList: () => setState(() => _showList = !_showList),
                          onUndo: _undo,
                          undoShortcut: _isMac ? '⌘Z' : 'Ctrl+Z',
                          // 쪽 내용 편집은 데스크톱에서만 한다.
                          editTools: !isMobilePlatform,
                        ),
                        const Divider(height: 1),
                        if (_showSearch && _searcher != null)
                          ViewerSearchBar(searcher: _searcher!, onClose: _toggleSearch),
                      ],
                    ),
                  ),
                  Expanded(child: _released ? const SizedBox.expand() : _content(l10n)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 쪽 썸네일 목록. 보기 본문과 같은 문서를 쓴다 (따로 열면 암호 PDF는 암호를 두 번 묻고 주석도 안 보인다).
  Widget _thumbnails() => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      if (!_controller.isReady) return const SizedBox.shrink();
      final document = _controller.document;
      final current = _controller.pageNumber;
      return ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.md),
        itemCount: document.pages.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.md),
        itemBuilder: (context, index) => _Thumbnail(
          height: ((_effectiveSidebarWidth - 40) * 1.04).clamp(80.0, 420.0),
          document: document,
          pageNumber: index + 1,
          selected: current == index + 1,
          onTap: () => _goToPage(index + 1),
        ),
      );
    },
  );

  Widget _content(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    return Row(
      children: [
        if (_showThumbnails)
          SizedBox(
            width: _effectiveSidebarWidth,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      border: Border(right: BorderSide(color: scheme.outlineVariant)),
                    ),
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.sm, 0),
                          child: SegmentedButton<_Sidebar>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(visualDensity: VisualDensity.compact),
                            segments: [
                              ButtonSegment(value: _Sidebar.pages, label: Text(l10n.sidebarPages)),
                              if (_outline.isNotEmpty)
                                ButtonSegment(value: _Sidebar.outline, label: Text(l10n.sidebarOutline)),
                              ButtonSegment(value: _Sidebar.bookmarks, label: Text(l10n.sidebarBookmarks)),
                            ],
                            selected: {_sidebar},
                            onSelectionChanged: (v) => setState(() => _sidebar = v.first),
                          ),
                        ),
                        // 오른쪽 가장자리의 크기 조절 끌개(10px)가 스크롤바를 덮지 않도록 그 폭만큼 비우고,
                        // 마우스로 잡기 쉽게 스크롤바를 굵게 한다.
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(right: isMobilePlatform ? 0 : 10),
                            child: Theme(
                              data: Theme.of(context).copyWith(
                                scrollbarTheme: const ScrollbarThemeData(
                                  thickness: WidgetStatePropertyAll(14),
                                  radius: Radius.circular(7),
                                  thumbVisibility: WidgetStatePropertyAll(true),
                                  minThumbLength: 48,
                                ),
                              ),
                              child: switch (_sidebar) {
                                _Sidebar.outline when _outline.isNotEmpty => OutlinePanel(
                                  nodes: _outline,
                                  onTap: (node) => _controller.goToDest(node.dest),
                                ),
                                _Sidebar.bookmarks => ListenableBuilder(
                                  listenable: _controller,
                                  builder: (context, _) => BookmarksPanel(
                                    pages: _bookmarks,
                                    current: _controller.isReady ? _controller.pageNumber ?? 1 : 1,
                                    onTap: _goToPage,
                                    onDelete: _removeBookmark,
                                  ),
                                ),
                                _ => _thumbnails(),
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: _SidebarResizeHandle(
                    width: isMobilePlatform ? 24 : 10,
                    onDrag: (dx) => setState(() {
                      final max = math.min(_sidebarMax, MediaQuery.sizeOf(context).width * 0.5);
                      _sidebarWidth = (_effectiveSidebarWidth + dx).clamp(_sidebarMin, math.max(_sidebarMin, max));
                    }),
                    onEnd: _saveSidebarWidth,
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: Stack(
            children: [
              PdfViewer.file(
                widget.path,
                controller: _controller,
                passwordProvider: _askPassword,
                params: PdfViewerParams(
                  backgroundColor: dark ? const Color(0xFF0F151C) : const Color(0xFFE8ECF2),
                  margin: 16,
                  pageDropShadow: BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.5 : 0.18),
                    blurRadius: 14,
                    offset: const Offset(0, 3),
                  ),
                  // 그리는 도구가 켜져 있으면 끌기는 그리기에 쓰이므로 화면 끌기를 끈다 (휠 스크롤·확대는 그대로).
                  // 그리는 도구가 켜져 있으면 손가락 하나는 그리기에 쓰이므로 화면 끌기를 끈다(두 손가락 이동·확대는 그대로).
                  // 펜 전용이면(펜이 그리고 손가락이 쪽을 옮긴다) 끌기를 켜되 펜·마우스는 쪽을 옮기지 못하게 한다.
                  panEnabled: !(_annotations.drawing && _annotations.fingerDraws),
                  interactionDevices: _annotations.drawing && !_annotations.fingerDraws
                      ? {PointerDeviceKind.touch}
                      : null,
                  textSelectionParams: PdfTextSelectionParams(enabled: !_annotations.drawing),
                  pageOverlaysBuilder: (context, pageRect, page) {
                    final tool = _annotations.tool;
                    if (tool != DrawTool.objects && tool != DrawTool.editText) return _noteHotspots(pageRect, page);
                    final document = _document;
                    if (document != null && !_edits.loaded(page.pageNumber - 1)) {
                      // 그리는 중에는 상태를 바꿀 수 없으니 프레임이 끝난 뒤에 읽는다.
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) _edits.load(document, page.pageNumber - 1);
                      });
                    }
                    if (tool == DrawTool.editText) {
                      return lineOutlines(
                        lines: _edits.lines(page.pageNumber - 1),
                        page: page,
                        size: pageRect.size,
                        color: scheme.primary,
                      );
                    }
                    return editOutlines(
                      state: _edits,
                      preview: _editPreview,
                      page: page,
                      size: pageRect.size,
                      color: scheme.primary,
                    );
                  },
                  // 링크: 위에 올리면 손가락 커서, 누르면 이동·열기. 그리는 도구가 켜져 있으면 끈다
                  // (그리기 층이 입력을 아래로도 흘려보내므로, 그리다가 링크가 눌리지 않게).
                  linkHandlerParams: _annotations.drawing
                      ? null
                      : PdfLinkHandlerParams(
                          onLinkTap: (link) => handlePdfLink(context, link, goToDest: _controller.goToDest),
                        ),
                  buildContextMenu: _selectionMenu,
                  pagePaintCallbacks: [
                    (canvas, pageRect, page) => _searcher?.pageTextMatchPaintCallback(canvas, pageRect, page),
                  ],
                  onViewerReady: (document, controller) {
                    _searcher ??= PdfTextSearcher(controller);
                    _annotations.refresh(document);
                    _loadOutline(document);
                  },
                  errorBannerBuilder: (context, error, stackTrace, documentRef) {
                    debugPrint('PDF open failed for $_name: $error\n$stackTrace');
                    return Center(
                      child: Text(error is PdfPasswordException ? l10n.errPasswordProtected(_name) : l10n.openFailed),
                    );
                  },
                ),
              ),
              if (_annotations.tool == DrawTool.objects)
                Positioned.fill(
                  child: EditLayer(
                    controller: _controller,
                    state: _edits,
                    preview: _editPreview,
                    onTransform: (scale, dx, dy) =>
                        _edit((document) => _edits.transform(document, scale: scale, dx: dx, dy: dy)),
                  ),
                )
              else if (_annotations.drawing)
                Positioned.fill(
                  child: DrawLayer(
                    controller: _controller,
                    state: _annotations,
                    onAdd: (spec) => _add([spec]),
                    // 글자 상자는 메모처럼 클릭한 자리만 받는다.
                    onNote: switch (_annotations.tool) {
                      DrawTool.textBox => _addTextBox,
                      DrawTool.editText => _editLine,
                      _ => _addNote,
                    },
                  ),
                ),
              if (!isMobilePlatform)
                Positioned(
                  top: AppSpacing.sm,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: ToolOverlay(
                      state: _annotations,
                      editActions: EditActions(
                        insertImage: _insertImage,
                        pasteImage: _pasteImage,
                        replaceImage: _edits.selectedIsImage ? _replaceImage : null,
                        delete: _edits.selected == null ? null : _deleteSelected,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_showList)
          Container(
            width: 280,
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(left: BorderSide(color: scheme.outlineVariant)),
            ),
            child: AnnotationPanel(
              state: _annotations,
              onJump: _goToPage,
              onOpenNote: (note) {
                _goToPage(note.pageIndex + 1);
                _openNote(note);
              },
              onDelete: _delete,
            ),
          ),
      ],
    );
  }
}

/// 쪽 위 메모 아이콘 자리의 투명한 영역. 마우스를 올리면 내용이 툴팁으로 뜨고, 누르면 [onOpen]이 불린다.
///
/// 이 영역이 뷰어로 가는 입력을 막으면 안 된다(뷰어가 끌기·글자 선택·누르기를 모두 받아야 한다):
/// - 올리기는 `opaque: false`인 [MouseRegion]으로만 받는다 (기본값은 아래 위젯으로 가는 입력을 막는다).
/// - 툴팁은 직접 띄우고 [IgnorePointer]로 감싸 입력을 받지 않게 한다 (Tooltip 안의 영역도 입력을 막는다).
/// - 누르기는 pdfrx가 권하는 [PdfOverlayInteractionRegion]으로 받는다.
class _NoteHotspot extends StatefulWidget {
  const _NoteHotspot({required this.note, required this.onOpen});

  final ReadAnnotation note;
  final VoidCallback onOpen;

  @override
  State<_NoteHotspot> createState() => _NoteHotspotState();
}

class _NoteHotspotState extends State<_NoteHotspot> {
  final _tooltip = GlobalKey<TooltipState>();

  // 이 아이콘 위에서 시작해 거의 움직이지 않고 짧게 끝난 누르기만 "열기"로 본다.
  // 뷰어의 누르기 처리(더블탭과 구분하려고 0.3초 늦게 온다)를 쓰지 않는 이유: 메모를 막 놓은 자리에 새로 생긴 이 아이콘이
  // 놓기 위해 누른 그 누르기를 늦게 받아 메모를 곧바로 다시 여는 일이 생겼다.
  int? _pointer;
  Offset? _downAt;
  Duration? _downTime;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      opaque: false,
      cursor: SystemMouseCursors.click,
      onEnter: (_) => _tooltip.currentState?.ensureTooltipVisible(),
      onExit: (_) => Tooltip.dismissAllToolTips(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: Tooltip(
              key: _tooltip,
              message: widget.note.contents,
              triggerMode: TooltipTriggerMode.manual,
              constraints: const BoxConstraints(maxWidth: 320),
              child: const SizedBox.expand(),
            ),
          ),
          Listener(
            behavior: HitTestBehavior.translucent, // 뷰어의 끌기·확대는 그대로 아래에서 받는다
            onPointerDown: (e) {
              _pointer = e.pointer;
              _downAt = e.position;
              _downTime = e.timeStamp;
            },
            onPointerUp: (e) {
              final isTap =
                  e.pointer == _pointer &&
                  _downAt != null &&
                  (e.position - _downAt!).distance <= 10 &&
                  e.timeStamp - _downTime! <= const Duration(milliseconds: 600);
              _pointer = null;
              if (isTap) widget.onOpen();
            },
            onPointerCancel: (_) => _pointer = null,
            child: const SizedBox.expand(),
          ),
        ],
      ),
    );
  }
}

/// 사이드바 썸네일: 지금 보는 쪽은 강조 테두리, 아래에 쪽 번호.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.height,
    required this.document,
    required this.pageNumber,
    required this.selected,
    required this.onTap,
  });

  final double height;
  final PdfDocument document;
  final int pageNumber;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassCard(
      radius: AppRadius.button + 4,
      padding: const EdgeInsets.all(AppSpacing.sm),
      selected: selected,
      onTap: onTap,
      child: Column(
        children: [
          SizedBox(
            height: height,
            child: PageThumbnail(document: document, pageNumber: pageNumber),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '$pageNumber',
            style: theme.textTheme.labelMedium?.copyWith(
              color: selected ? theme.colorScheme.primary : null,
              fontWeight: selected ? FontWeight.w800 : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// 사이드바 오른쪽 가장자리의 끌개: 좌우로 끌어 너비를 바꾼다 (마우스를 올리면 커서가 바뀌고 선이 진해진다).
class _SidebarResizeHandle extends StatefulWidget {
  const _SidebarResizeHandle({required this.width, required this.onDrag, required this.onEnd});

  final double width;
  final void Function(double dx) onDrag;
  final VoidCallback onEnd;

  @override
  State<_SidebarResizeHandle> createState() => _SidebarResizeHandleState();
}

class _SidebarResizeHandleState extends State<_SidebarResizeHandle> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _active = true),
      onExit: (_) => setState(() => _active = false),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: (_) => setState(() => _active = true),
        onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) {
          setState(() => _active = false);
          widget.onEnd();
        },
        child: SizedBox(
          width: widget.width,
          child: Align(
            alignment: Alignment.centerRight,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: _active ? 3 : 1,
              color: _active ? scheme.primary : Colors.transparent,
            ),
          ),
        ),
      ),
    );
  }
}

enum _Sidebar { pages, outline, bookmarks }

enum _Fit { width, page, actual }

/// 확대/축소 묶음: 알약 하나 안에 단추 둘과 보기 맞춤 메뉴.
class _ZoomButtons extends StatelessWidget {
  const _ZoomButtons({
    required this.controller,
    required this.zoomIn,
    required this.zoomOut,
    required this.fitLabel,
    required this.fitWidth,
    required this.fitPage,
    required this.actualSize,
    required this.onFit,
  });

  final PdfViewerController controller;
  final String zoomIn;
  final String zoomOut;
  final String fitLabel;
  final String fitWidth;
  final String fitPage;
  final String actualSize;
  final void Function(_Fit fit) onFit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: zoomOut,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove_rounded),
            onPressed: () => controller.isReady ? controller.zoomDown() : null,
          ),
          IconButton(
            tooltip: zoomIn,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_rounded),
            onPressed: () => controller.isReady ? controller.zoomUp() : null,
          ),
          PopupMenuButton<_Fit>(
            tooltip: fitLabel,
            icon: const Icon(Icons.fit_screen_outlined),
            iconSize: 20,
            padding: EdgeInsets.zero,
            onSelected: onFit,
            itemBuilder: (_) => [
              PopupMenuItem(value: _Fit.width, child: Text(fitWidth)),
              PopupMenuItem(value: _Fit.page, child: Text(fitPage)),
              PopupMenuItem(value: _Fit.actual, child: Text(actualSize)),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Leave { stay, discard, save }
