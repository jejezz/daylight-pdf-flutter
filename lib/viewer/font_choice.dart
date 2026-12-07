import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../platform/system_fonts.dart';

/// 글꼴 메뉴의 한 칸: 설치 글꼴 하나 또는 앱에 든 고운돋움. 글꼴 파일은 처음 쓸 때 한 번만 읽는다.
class FontChoice {
  FontChoice._(this.label, this.system, this._load);

  final String label;

  /// 설치 글꼴이면 그 글꼴, 앱 내장이면 null.
  final SystemFont? system;
  final Future<Uint8List> Function() _load;
  Future<Uint8List>? _bytes;

  Future<Uint8List> get bytes => _bytes ??= _load().catchError((Object e) {
    _bytes = null; // 다음에 다시 시도한다
    throw e;
  });
}

/// 글자 창에 넘길 글꼴: 메뉴 전체, 처음 고를 것, 원래 글꼴을 찾았는지.
class FontPlan {
  const FontPlan({required this.choices, required this.initial, this.original, this.originalFound = false});

  final List<FontChoice> choices;
  final FontChoice initial;

  /// 고치는 글자의 원래 글꼴 이름(부분 집합 표시를 뗀 것). 새 글자 상자면 null.
  final String? original;
  final bool originalFound;
}

List<FontChoice>? _choices;
bool? _choicesKorean;
FontChoice? _builtIn;

Future<List<FontChoice>> _allChoices({required bool korean, required String builtInLabel}) async {
  if (_choices != null && _choicesKorean == korean) return _choices!;
  _builtIn ??= FontChoice._(builtInLabel, null, () async {
    final data = await rootBundle.load('assets/fonts/GowunDodum-Regular.ttf');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  });
  List<SystemFont> fonts;
  try {
    fonts = await systemFonts();
  } on Object {
    fonts = const []; // 글꼴을 못 찾아도 앱 내장 글꼴로 쓸 수 있다
  }
  final installed = [for (final f in fonts) FontChoice._(f.label(korean: korean), f, () => loadFontBytes(f))]
    ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
  _choicesKorean = korean;
  return _choices = [_builtIn!, ...installed];
}

/// [pdfFont](PDF의 글꼴 이름)과 같은 설치 글꼴을 처음 고르고, 없으면 운영체제 기본 글꼴, 그것도 없으면 앱 내장 글꼴.
Future<FontPlan> fontPlan({String? pdfFont, required bool korean, required String builtInLabel}) async {
  final choices = await _allChoices(korean: korean, builtInLabel: builtInLabel);
  final installed = [for (final c in choices) ?c.system];
  FontChoice of(SystemFont? f) => f == null ? choices.first : choices.firstWhere((c) => c.system == f);
  final fallback = of(defaultSystemFont(installed));
  if (pdfFont == null) return FontPlan(choices: choices, initial: fallback);
  // 내장 고운돋움으로 넣었던 줄을 다시 고치면 그대로 고운돋움
  final builtIn = normalizeFontName(pdfFont).startsWith('gowundodum');
  final match = builtIn ? null : matchPdfFont(installed, pdfFont);
  return FontPlan(
    choices: choices,
    initial: builtIn
        ? choices.first
        : match == null
        ? fallback
        : of(match),
    original: pdfFont.replaceFirst(RegExp(r'^[A-Z]{6}\+'), ''),
    originalFound: builtIn || match != null,
  );
}
