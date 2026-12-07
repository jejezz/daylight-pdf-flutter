// 컴퓨터에 설치된 글꼴 목록: 글자 고치기·글자 상자의 글꼴 고르기와, PDF가 쓰는 글꼴을 같은 글꼴로 찾는 데 쓴다.
//
// 글꼴 파일은 머리(표 목록)와 이름 표만 읽어서 빠르다. 쓸 수 있는 글꼴만 남긴다:
// - TrueType 윤곽(glyf)이 있는 것 — `pdf` 패키지가 PDF에 넣을 수 있는 것은 이것뿐이다(CFF 윤곽의 .otf는 못 넣는다).
// - 넣기가 금지되지 않은 것(OS/2 fsType이 "Restricted"가 아닌 것) — 글꼴 사용권이 PDF에 넣는 것을 막는다.
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

class SystemFont {
  const SystemFont({
    required this.path,
    required this.offset,
    required this.collection,
    required this.family,
    required this.fullName,
    required this.postScript,
    this.localName,
  });

  final String path;

  /// 글꼴 모음(.ttc)이면 그 안에서 이 글꼴이 시작하는 자리.
  final int offset;
  final bool collection;
  final String family;
  final String fullName;
  final String postScript;

  /// 한국어 이름(이름 표의 언어 0x412, 예: "맑은 고딕"). 없으면 null.
  final String? localName;

  String label({required bool korean}) => korean && localName != null ? localName! : fullName;

  @override
  String toString() => 'SystemFont($fullName, $postScript, $path@$offset)';
}

List<String> fontDirectories() {
  final env = Platform.environment;
  if (Platform.isWindows) {
    return [
      p.join(env['WINDIR'] ?? r'C:\Windows', 'Fonts'),
      if (env['LOCALAPPDATA'] != null) p.join(env['LOCALAPPDATA']!, 'Microsoft', 'Windows', 'Fonts'),
    ];
  }
  final home = env['HOME'];
  if (Platform.isMacOS) {
    return [
      '/System/Library/Fonts',
      '/System/Library/Fonts/Supplemental',
      '/Library/Fonts',
      if (home != null) p.join(home, 'Library', 'Fonts'),
    ];
  }
  return [
    '/usr/share/fonts',
    '/usr/local/share/fonts',
    if (home != null) ...[p.join(home, '.fonts'), p.join(home, '.local', 'share', 'fonts')],
  ];
}

Future<List<SystemFont>>? _cache;

/// 설치된 글꼴(처음 한 번만 찾는다, 별도 isolate).
Future<List<SystemFont>> systemFonts() => _cache ??= Isolate.run(() => scanFonts(fontDirectories()));

List<SystemFont> scanFonts(List<String> directories) {
  final found = <String, SystemFont>{};
  for (final dir in directories) {
    final directory = Directory(dir);
    if (!directory.existsSync()) continue;
    final List<FileSystemEntity> entries;
    try {
      entries = directory.listSync(recursive: true, followLinks: false);
    } on FileSystemException {
      continue;
    }
    for (final entry in entries) {
      if (entry is! File) continue;
      final ext = p.extension(entry.path).toLowerCase();
      if (!const {'.ttf', '.ttc', '.otf', '.otc'}.contains(ext)) continue;
      try {
        for (final font in readFaces(entry.path)) {
          found.putIfAbsent(font.postScript.isEmpty ? font.fullName : font.postScript, () => font);
        }
      } on Object {
        // 깨진 글꼴 파일은 건너뛴다
      }
    }
  }
  return found.values.toList()..sort((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase()));
}

/// 글꼴 파일 하나(모음이면 그 안의 모든 글꼴) 중 쓸 수 있는 것.
List<SystemFont> readFaces(String path) {
  final file = File(path).openSync();
  try {
    Uint8List read(int offset, int length) {
      file.setPositionSync(offset);
      final bytes = file.readSync(length);
      if (bytes.length != length) throw const FormatException('truncated font');
      return bytes;
    }

    final head = ByteData.sublistView(read(0, 12));
    final collection = head.getUint32(0) == 0x74746366; // 'ttcf'
    final offsets = <int>[0];
    if (collection) {
      final count = head.getUint32(8);
      final table = ByteData.sublistView(read(12, 4 * count));
      offsets
        ..clear()
        ..addAll([for (var i = 0; i < count; i++) table.getUint32(4 * i)]);
    }
    return [for (final offset in offsets) ?_face(read, path, offset, collection)];
  } finally {
    file.closeSync();
  }
}

SystemFont? _face(Uint8List Function(int, int) read, String path, int offset, bool collection) {
  final count = ByteData.sublistView(read(offset, 12)).getUint16(4);
  final directory = ByteData.sublistView(read(offset + 12, 16 * count));
  final tables = <String, ({int offset, int length})>{};
  for (var i = 0; i < count; i++) {
    final tag = String.fromCharCodes(directory.buffer.asUint8List(directory.offsetInBytes + 16 * i, 4));
    tables[tag] = (offset: directory.getUint32(16 * i + 8), length: directory.getUint32(16 * i + 12));
  }
  if (!tables.containsKey('glyf') || !tables.containsKey('cmap') || !tables.containsKey('name')) return null;
  final os2 = tables['OS/2'];
  if (os2 != null && os2.length >= 10) {
    final fsType = ByteData.sublistView(read(os2.offset + 8, 2)).getUint16(0);
    if (fsType & 0x000F == 0x0002 || fsType & 0x0200 != 0) return null; // 넣기 금지, 비트맵만 넣기 허용
  }
  final nameTable = tables['name']!;
  final names = _names(read(nameTable.offset, nameTable.length));
  final family = names[(16, 0x409)] ?? names[(1, 0x409)] ?? names[(1, 0)] ?? '';
  final full = names[(4, 0x409)] ?? names[(4, 0)] ?? family;
  if (full.isEmpty) return null;
  return SystemFont(
    path: path,
    offset: offset,
    collection: collection,
    family: family,
    fullName: full,
    postScript: names[(6, 0x409)] ?? names[(6, 0)] ?? '',
    localName: names[(4, 0x412)],
  );
}

/// 이름 표에서 (이름 번호, 언어) → 글자. Windows(UTF-16) 이름을 쓰고, 없으면 Mac 영어 이름(언어 0으로 둔다).
Map<(int, int), String> _names(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final count = data.getUint16(2);
  final strings = data.getUint16(4);
  final out = <(int, int), String>{};
  for (var i = 0; i < count; i++) {
    final r = 6 + 12 * i;
    final platform = data.getUint16(r), language = data.getUint16(r + 4), id = data.getUint16(r + 6);
    final length = data.getUint16(r + 8), start = strings + data.getUint16(r + 10);
    if (start + length > bytes.length || !const {1, 4, 6, 16}.contains(id)) continue;
    if (platform == 3) {
      out[(id, language)] = String.fromCharCodes([for (var j = 0; j + 1 < length; j += 2) data.getUint16(start + j)]);
    } else if (platform == 1 && language == 0) {
      out.putIfAbsent((id, 0), () => String.fromCharCodes(bytes.sublist(start, start + length)));
    }
  }
  return out;
}

/// 글꼴 파일 내용. 모음(.ttc) 속 글꼴은 그 글꼴만 따로 떼어 낸 TrueType 파일로 만든다.
Future<Uint8List> loadFontBytes(SystemFont font) async {
  final bytes = await File(font.path).readAsBytes();
  return font.collection ? extractFace(bytes, font.offset) : bytes;
}

Uint8List extractFace(Uint8List file, int offset) {
  final source = ByteData.sublistView(file);
  final count = source.getUint16(offset + 4);
  final records = [
    for (var i = 0; i < count; i++)
      (
        tag: source.getUint32(offset + 12 + 16 * i),
        checksum: source.getUint32(offset + 16 + 16 * i),
        start: source.getUint32(offset + 20 + 16 * i), // 모음에서는 파일 처음부터 센 자리
        length: source.getUint32(offset + 24 + 16 * i),
      ),
  ];
  var size = 12 + 16 * count;
  final placed = <int>[];
  for (final r in records) {
    placed.add(size);
    size += (r.length + 3) & ~3;
  }
  final out = Uint8List(size);
  final target = ByteData.sublistView(out);
  out.setRange(0, 12, file, offset);
  for (var i = 0; i < count; i++) {
    final r = records[i];
    target
      ..setUint32(12 + 16 * i, r.tag)
      ..setUint32(16 + 16 * i, r.checksum)
      ..setUint32(20 + 16 * i, placed[i])
      ..setUint32(24 + 16 * i, r.length);
    out.setRange(placed[i], placed[i] + r.length, file, r.start);
  }
  return out;
}

/// 글꼴 이름을 비교하기 좋게: 부분 집합 표시(`ABCDEF+`)·쉼표·기호를 빼고 소문자로.
String normalizeFontName(String name) =>
    name.replaceFirst(RegExp(r'^[A-Z]{6}\+'), '').toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

/// PDF가 가리키는 글꼴([baseFont], 예: `BCDEEE+MalgunGothic`, `TimesNewRomanPSMT`, `Arial,Bold`)과 같은 설치 글꼴.
SystemFont? matchPdfFont(List<SystemFont> fonts, String baseFont) {
  final want = normalizeFontName(baseFont);
  if (want.isEmpty) return null;
  for (final f in fonts) {
    if (normalizeFontName(f.postScript) == want || normalizeFontName(f.fullName) == want) return f;
  }
  // "MalgunGothicBold"처럼 가족 이름 + 모양: 가장 긴 가족 이름을 고르고, 모양까지 맞는 것이 없으면 그 가족의 보통 글꼴.
  SystemFont? best;
  var bestScore = -1;
  for (final f in fonts) {
    final family = normalizeFontName(f.family);
    if (family.isEmpty || !want.startsWith(family)) continue;
    final style = want.substring(family.length).replaceAll(RegExp('mt|ps'), '');
    final rest = normalizeFontName(f.fullName)
        .substring(normalizeFontName(f.fullName).startsWith(family) ? family.length : 0);
    final score =
        family.length * 4 +
        (rest == style
            ? 3
            : rest.isEmpty || rest == 'regular'
            ? 1
            : 0);
    if (score > bestScore) {
      bestScore = score;
      best = f;
    }
  }
  return best;
}

/// 원래 글꼴이 없을 때 쓸 운영체제의 기본 글꼴(한글 포함). 쓸 수 있는 것이 없으면 null(앱 내장 글꼴을 쓴다).
SystemFont? defaultSystemFont(List<SystemFont> fonts) {
  const preferred = [
    'malgungothic', // Windows
    'applesdgothicneoregular', 'applesdgothicneo', 'applegothic', // macOS
    'nanumgothic', 'notosanskr', 'notosanscjkkrregular', 'unbatang', // Linux
  ];
  for (final name in preferred) {
    for (final f in fonts) {
      if (normalizeFontName(f.postScript) == name || normalizeFontName(f.fullName) == name) return f;
    }
  }
  return null;
}
