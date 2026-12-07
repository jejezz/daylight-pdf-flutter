// 보기 화면의 그림 편집·글자 상자를 실제 PDFium으로 구동한다:
//   flutter test integration_test/page_edit_ui_test.dart -d windows
import 'dart:io';
import 'dart:ui' as ui;

import 'package:daylight_pdf/engine/editing/pdfium_editor.dart';
import 'package:daylight_pdf/engine/editing/stamp.dart';
import 'package:daylight_pdf/l10n/app_localizations.dart';
import 'package:daylight_pdf/settings/app_settings.dart';
import 'package:daylight_pdf/viewer/annotation_state.dart';
import 'package:daylight_pdf/viewer/page_edit_state.dart';
import 'package:daylight_pdf/viewer/viewer_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// 800×400pt 흰 쪽(가로로 길어 시험 창에 한 번에 다 보인다): 글자 한 줄, 그 아래 파란 그림(왼쪽 위 (40, 100), 120×80).
Future<Uint8List> _sample() async {
  final picture = img.Image(width: 120, height: 80)..clear(img.ColorRgb8(30, 90, 200));
  final doc = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(800, 400),
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Stack(
          children: [
            pw.Positioned(left: 40, top: 40, child: pw.Text('Original text', style: const pw.TextStyle(fontSize: 20))),
            pw.Positioned(left: 40, top: 100, child: pw.Image(pw.MemoryImage(img.encodePng(picture)), width: 120)),
          ],
        ),
      ),
    );
  return doc.save();
}

Future<PdfDocument> _open(Uint8List bytes) =>
    PdfDocument.openData(bytes, sourceName: 'e-${identityHashCode(bytes)}', maxSizeToCacheOnMemory: bytes.length + 1);

/// 쪽의 (x, y) (화면 방향, 왼쪽 위 원점, pt) 색.
Future<List<int>> _colorAt(PdfDocument doc, double x, double y) async {
  final page = doc.pages.first;
  final image = (await page.render(fullWidth: page.width, fullHeight: page.height))!;
  final i = (y.round() * image.width + x.round()) * 4;
  final rgb = [image.pixels[i + 2], image.pixels[i + 1], image.pixels[i]];
  image.dispose();
  return rgb;
}

const _blue = [30, 90, 200], _white = [255, 255, 255];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => windowManager.ensureInitialized());

  testWidgets('add, move, delete and export keep the object numbering and the original text', (tester) async {
    await tester.runAsync(() async {
      await pdfrxFlutterInitialize();
      final font = (await rootBundle.load('assets/fonts/GowunDodum-Regular.ttf')).buffer.asUint8List();
      final original = await _sample();
      final doc = await _open(original);
      final history = AnnotationState();
      final edits = PageEditState(history);
      await edits.load(doc, 0);
      final before = await PdfiumEditor.listObjects(doc, 0);
      final picture = before.singleWhere((o) => o.kind == PageObjectKind.image);
      expect(await _colorAt(doc, 100, 140), _blue);

      // 글자 상자
      final text = await textStamp('새 글자 café\n둘째 줄', font: font, size: 18, color: 0xFFE53935, maxWidth: 300);
      await edits.add(doc, 0, text, x: 40, y: 150, quarterTurns: 0);
      var objects = await PdfiumEditor.listObjects(doc, 0);
      expect(objects, hasLength(before.length + 1));
      final box = edits.selectedObject!;
      expect(box.kind, PageObjectKind.form);
      expect(box.left, inInclusiveRange(39, 46));
      expect(box.top, inInclusiveRange(135, 152));
      expect((await doc.pages.first.loadText())!.fullText, contains('새 글자 café'));

      // 그림 옮기기: 있던 자리는 비고 옮긴 자리에 보인다
      edits.select((page: 0, index: picture.index));
      await edits.transform(doc, dx: 180);
      expect(await _colorAt(doc, 100, 140), _white);
      expect(await _colorAt(doc, 280, 140), _blue);
      objects = await PdfiumEditor.listObjects(doc, 0);
      expect(objects[picture.index].kind, PageObjectKind.image, reason: 'numbering must not move');
      expect(objects.last.kind, PageObjectKind.form);

      // 지우기 → 되돌리기 → 다시 지우기
      await edits.deleteSelected(doc);
      expect(await _colorAt(doc, 280, 140), _white);
      await history.undo(doc);
      expect(await _colorAt(doc, 280, 140), _blue);
      await edits.deleteSelected(doc);

      final saved = await edits.export(doc);
      expect(saved.length - original.length, lessThan(60000), reason: 'only the used glyphs are embedded');
      final reopened = await _open(saved);
      final after = await PdfiumEditor.listObjects(reopened, 0);
      expect(after.where((o) => o.kind == PageObjectKind.image), isEmpty, reason: 'deleted for real');
      expect(after.every((o) => o.left < 1000), isTrue);
      final extracted = (await reopened.pages.first.loadText())!.fullText;
      expect(extracted, contains('Original text'));
      expect(extracted, contains('둘째 줄'));
      // 열린 문서는 그대로라 계속 되돌릴 수 있다.
      await history.undo(doc);
      expect(await _colorAt(doc, 280, 140), _blue);
      await history.undo(doc); // 옮기기
      await history.undo(doc); // 글자 상자
      expect(history.canUndo, isFalse);
      expect(await PdfiumEditor.listObjects(doc, 0), hasLength(before.length));
      expect(await _colorAt(doc, 100, 140), _blue);

      await reopened.dispose();
      await doc.dispose();
    });
  });

  testWidgets('in the viewer: add a text box, drag and delete an image, undo', (tester) async {
    await pdfrxFlutterInitialize();
    final dir = Directory.systemTemp.createTempSync('daylight_pdf_edit_ui');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/doc.pdf';
    File(path).writeAsBytesSync(await _sample());
    SharedPreferences.setMockInitialValues({});
    final settings = await AppSettings.load();
    await tester.pumpWidget(
      AppSettingsScope(
        settings: settings,
        child: MaterialApp(
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ViewerScreen(path: path),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    RenderRepaintBoundary boundary() {
      RenderObject? node = tester.renderObject(find.byType(PdfViewer));
      while (node != null && node is! RenderRepaintBoundary) {
        node = node.parent;
      }
      return node! as RenderRepaintBoundary;
    }

    /// 화면에서 흰 쪽이 차지한 영역.
    Future<Rect> measurePage() async {
      await settle();
      final viewer = tester.getRect(find.byType(PdfViewer));
      final image = await boundary().toImage(pixelRatio: 1);
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      var left = 1 << 30, top = 1 << 30, right = -1, bottom = -1;
      for (var y = viewer.top.toInt(); y < viewer.bottom.toInt(); y++) {
        for (var x = viewer.left.toInt(); x < viewer.right.toInt(); x++) {
          final i = (y * image.width + x) * 4;
          if (rgba[i] == 255 && rgba[i + 1] == 255 && rgba[i + 2] == 255) {
            if (x < left) left = x;
            if (x > right) right = x;
            if (y < top) top = y;
            if (y > bottom) bottom = y;
          }
        }
      }
      return Rect.fromLTRB(left.toDouble(), top.toDouble(), right + 1.0, bottom + 1.0);
    }

    Future<void> snapshot(String name) async {
      await settle();
      final image = await boundary().toImage(pixelRatio: 1);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      File('${Directory.systemTemp.path}/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    }

    final page = await measurePage();
    Offset at(double x, double y) => page.topLeft + Offset(x, y) * (page.width / 800);

    Future<void> drag(Offset from, Offset to) async {
      final g = await tester.startGesture(from, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton);
      for (var i = 1; i <= 8; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 8)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await settle();
    }

    Future<void> click(Offset where) async {
      final g = await tester.startGesture(where, kind: PointerDeviceKind.mouse, buttons: kPrimaryButton);
      await g.up();
      await settle();
    }

    // 글자 상자: 도구 → 클릭 → 입력 → 추가
    await tester.tap(find.byTooltip('글자 상자 넣기 (쪽을 클릭)'));
    await settle();
    await click(at(40, 220));
    await tester.enterText(find.byKey(const ValueKey('textDialogField')), '화면에서 넣은 글자');
    await tester.pump();
    await tester.tap(find.text('추가'));
    await settle();
    // 넣고 나면 그림 편집 도구로 바뀌고, 넣은 상자가 골라져 있다
    expect(find.text('그림 넣기'), findsOneWidget);
    expect(find.text('삭제'), findsOneWidget);
    expect(find.text('그림 바꾸기'), findsNothing);
    await snapshot('daylight_pdf_edit_textbox');

    // 그림을 오른쪽 아래로 끈다
    await drag(at(100, 140), at(260, 280));
    expect(find.text('그림 바꾸기'), findsOneWidget, reason: 'the picture is selected');
    await snapshot('daylight_pdf_edit_moved');
    // 손잡이를 끌어 크기를 줄인다 (그림은 이제 (200,240)~(320,320))
    await drag(at(320, 320), at(260, 280));
    await snapshot('daylight_pdf_edit_resized');

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await settle();
    expect(find.text('삭제'), findsNothing);
    await snapshot('daylight_pdf_edit_deleted');
    // 되돌리기 네 번: 삭제, 크기, 이동, 글자 상자
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byTooltip('실행 취소 (Ctrl+Z)'));
      await settle();
    }
    await snapshot('daylight_pdf_edit_undone');

    // 되돌린 뒤의 화면: 그림이 처음 자리에 있다
    final image = await boundary().toImage(pixelRatio: 1);
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    final spot = at(60, 120);
    final i = (spot.dy.round() * image.width + spot.dx.round()) * 4;
    expect(rgba[i + 2] - rgba[i], greaterThan(100), reason: 'blue picture is back');

    // 글자 고치기: 도구 → 줄 클릭 → 같은 글자·크기로 채워진 창 → 바꾸기
    Future<int> inkIn(Rect pdf) async {
      await settle();
      final image = await boundary().toImage(pixelRatio: 1);
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      final from = at(pdf.left, pdf.top), to = at(pdf.right, pdf.bottom);
      var n = 0;
      for (var y = from.dy.round(); y < to.dy.round(); y++) {
        for (var x = from.dx.round(); x < to.dx.round(); x++) {
          final i = (y * image.width + x) * 4;
          if (rgba[i] + rgba[i + 1] + rgba[i + 2] < 384) n++;
        }
      }
      return n;
    }

    // "Original text"(20pt)는 너비 약 115pt. 바꾼 글자는 그 오른쪽(160~300pt)까지 간다.
    final rightOfLine = Rect.fromLTRB(170, 40, 300, 64);
    expect(await inkIn(rightOfLine), 0);
    await tester.tap(find.byTooltip('기존 글자 고치기 (줄을 클릭)'));
    await settle();
    await snapshot('daylight_pdf_edit_lines');
    await click(at(60, 50));
    await settle();
    final field = find.byKey(const ValueKey('textDialogField'));
    expect(tester.widget<TextField>(field).controller!.text, 'Original text');
    // pdf 패키지 기본 글꼴(Helvetica, 넣지 않음)은 이 PC에 없을 수 있다: 어느 쪽이든 원래 글꼴 이름을 알려 준다
    expect(find.textContaining('Helvetica'), findsWidgets);
    await snapshot('daylight_pdf_edit_line_dialog');
    await tester.tap(field);
    await tester.enterText(field, 'Original text, now changed and longer');
    await tester.pump();
    await tester.tap(find.text('바꾸기'));
    await settle();
    expect(find.text('삭제'), findsOneWidget, reason: 'the new line is selected for moving');
    expect(await inkIn(rightOfLine), greaterThan(50), reason: 'the longer line is drawn');
    await snapshot('daylight_pdf_edit_line_changed');

    // 고친 줄을 다시 고친다: 창에는 고친 글자가 채워져 있다
    await tester.tap(find.byTooltip('기존 글자 고치기 (줄을 클릭)'));
    await settle();
    await click(at(60, 50));
    await settle();
    expect(tester.widget<TextField>(field).controller!.text, 'Original text, now changed and longer');
    await tester.tap(field);
    await tester.enterText(field, 'Edited twice');
    await tester.pump();
    await tester.tap(find.text('바꾸기'));
    await settle();
    expect(await inkIn(rightOfLine), 0, reason: 'the shorter line replaced the longer one');
    await snapshot('daylight_pdf_edit_line_twice');

    // 되돌리기 두 번: 긴 줄 → 원래 줄
    await tester.tap(find.byTooltip('실행 취소 (Ctrl+Z)'));
    await settle();
    expect(await inkIn(rightOfLine), greaterThan(50), reason: 'undo brings back the first edit');
    await tester.tap(find.byTooltip('실행 취소 (Ctrl+Z)'));
    await settle();
    expect(await inkIn(rightOfLine), 0, reason: 'undo brings back the original line');

    // 뷰어가 파일을 놓아야 Windows에서 임시 폴더를 지울 수 있다.
    await tester.pumpWidget(const SizedBox());
    await settle();
    // ignore: avoid_print
    print('SNAPSHOTS=${Directory.systemTemp.path}');
  });
}
