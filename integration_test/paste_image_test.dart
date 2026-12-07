// 그림 편집의 붙여넣기를 실제 클립보드로 구동한다. **클립보드 내용을 덮어쓰므로** 직접 켤 때만 돈다:
//   flutter test integration_test/paste_image_test.dart -d windows --dart-define=CLIPBOARD=true
import 'dart:io';
import 'dart:ui' as ui;

import 'package:daylight_pdf/l10n/app_localizations.dart';
import 'package:daylight_pdf/settings/app_settings.dart';
import 'package:daylight_pdf/viewer/viewer_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

const _enabled = bool.fromEnvironment('CLIPBOARD');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => windowManager.ensureInitialized());

  testWidgets('paste a copied picture and a copied picture file onto the page', skip: !_enabled, (tester) async {
    await pdfrxFlutterInitialize();
    final dir = Directory.systemTemp.createTempSync('daylight_pdf_paste');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/doc.pdf';
    final doc = pw.Document()..addPage(pw.Page(pageFormat: const PdfPageFormat(800, 400), build: (_) => pw.SizedBox()));
    File(path).writeAsBytesSync(await doc.save());
    // 빨간 그림(클립보드 그림 내용), 초록 그림(복사한 파일)
    final red = img.encodePng(img.Image(width: 200, height: 100)..clear(img.ColorRgb8(220, 20, 20)));
    final greenFile = File('${dir.path}/green.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 200, height: 100)..clear(img.ColorRgb8(20, 160, 40))));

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

    /// 보기 화면 가운데의 색 (붙인 그림은 쪽 가운데에 놓인다).
    Future<List<int>> centerColor() async {
      await settle();
      RenderObject? node = tester.renderObject(find.byType(PdfViewer));
      while (node != null && node is! RenderRepaintBoundary) {
        node = node.parent;
      }
      final image = await (node! as RenderRepaintBoundary).toImage(pixelRatio: 1);
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      // 흰 쪽의 가운데를 찾는다
      final viewer = tester.getRect(find.byType(PdfViewer));
      var left = 1 << 30, top = 1 << 30, right = -1, bottom = -1;
      for (var y = viewer.top.toInt(); y < viewer.bottom.toInt(); y++) {
        for (var x = viewer.left.toInt(); x < viewer.right.toInt(); x++) {
          final i = (y * image.width + x) * 4;
          final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
          final paper = (r == 255 && g == 255 && b == 255) || (r > 200 && g < 60) || (g > 140 && r < 60);
          if (!paper) continue;
          if (x < left) left = x;
          if (x > right) right = x;
          if (y < top) top = y;
          if (y > bottom) bottom = y;
        }
      }
      final i = (((top + bottom) ~/ 2) * image.width + (left + right) ~/ 2) * 4;
      return [rgba[i], rgba[i + 1], rgba[i + 2]];
    }

    Future<void> paste() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle();
    }

    expect(await centerColor(), [255, 255, 255]);
    await tester.tap(find.byTooltip('그림 넣기·옮기기·지우기'));
    await settle();

    // 1) 클립보드에 그림 내용 → Ctrl+V
    await tester.runAsync(() => Pasteboard.writeImage(red));
    await paste();
    final afterRed = await centerColor();
    expect(afterRed[0], greaterThan(180), reason: '$afterRed');
    expect(afterRed[1], lessThan(80), reason: '$afterRed');
    expect(find.text('삭제'), findsOneWidget, reason: 'the pasted picture is selected');

    // 2) 탐색기에서 파일을 복사한 것처럼 → 붙여넣기 단추
    // 탐색기의 복사는 클립보드를 비우고 파일만 올린다. 플러그인의 writeFiles는 비우지 않으므로 먼저 비운다.
    await tester.runAsync(() async {
      await Clipboard.setData(const ClipboardData(text: ''));
      await Pasteboard.writeFiles([greenFile.path]);
    });
    await tester.tap(find.text('붙여넣기'));
    await settle();
    final afterGreen = await centerColor();
    expect(afterGreen[1], greaterThan(120), reason: '$afterGreen');
    expect(afterGreen[0], lessThan(80), reason: '$afterGreen');

    // 3) 글자만 있으면 알린다
    await tester.runAsync(() => Clipboard.setData(const ClipboardData(text: 'just text')));
    await tester.tap(find.text('붙여넣기'));
    await settle();
    expect(find.text('클립보드에 그림이 없어요'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await settle();
  });
}
