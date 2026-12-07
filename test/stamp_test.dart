// 새 글자 상자의 "도장" PDF: PDFium 없이 만들 수 있는 부분.
import 'dart:io';

import 'package:daylight_pdf/engine/editing/stamp.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final font = File('assets/fonts/GowunDodum-Regular.ttf').readAsBytesSync();

  Future<Stamp> make(String text, {double maxWidth = 500}) =>
      textStamp(text, font: font, size: 14, color: 0xFF000000, maxWidth: maxWidth);

  test('only the used glyphs go into the file', () async {
    final stamp = await make('새 글자 café');
    expect(stamp.pdf.length, lessThan(30000));
    expect(stamp.width, inInclusiveRange(40, 200));
    expect(stamp.height, inInclusiveRange(12, 30));
  });

  test('long lines wrap and the box grows downwards', () async {
    final one = await make('가나다라마바사아자차 ' * 6, maxWidth: 1000);
    final wrapped = await make('가나다라마바사아자차 ' * 6, maxWidth: 200);
    expect(wrapped.width, lessThanOrEqualTo(200));
    expect(wrapped.height, greaterThan(one.height * 2));
  });

  test('characters neither font has are reported (they would vanish silently)', () {
    final missing = missingCharacters(font);
    expect(missing('가나다 abc é ñ'), '');
    expect(missing('둘째\n줄'), '', reason: 'a line break is not a missing character');
    expect(missing('한자 漢字漢 이모지 😀'), '漢字😀');
  });
}
