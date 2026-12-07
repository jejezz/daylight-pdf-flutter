// 클립보드의 그림 읽기 (그림 편집의 "붙여넣기"). Flutter 기본 클립보드는 글자만 다루므로 pasteboard 플러그인을 쓴다.
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pasteboard/pasteboard.dart';

import '../convert/image_to_pdf.dart';

/// 클립보드의 그림을 PNG·JPEG 바이트로 돌려준다. 그림 내용(화면 캡처, 앱에서 복사한 그림)이 먼저이고,
/// 없으면 복사한 그림 파일(탐색기·Finder에서 파일 복사)의 첫 번째. 둘 다 없거나 읽을 수 없으면 null.
///
/// [image]·[files]는 시험에서 실제 클립보드 대신 쓴다.
Future<Uint8List?> readClipboardImage({
  Future<Uint8List?> Function()? image,
  Future<List<String>> Function()? files,
}) async {
  final data = await (image ?? () => Pasteboard.image)();
  if (data != null && data.isNotEmpty) {
    final normalized = normalizeClipboardImage(data);
    if (normalized != null) return normalized;
  }
  for (final path in await (files ?? Pasteboard.files)()) {
    if (!ImageToPdf.supports(path)) continue;
    final file = File(path);
    if (!file.existsSync()) continue;
    final normalized = normalizeClipboardImage(await file.readAsBytes());
    if (normalized != null) return normalized;
  }
  return null;
}

/// PNG·JPEG는 그대로 두고, 그 밖의 형식(Windows는 BMP, macOS는 TIFF일 수 있다)은 PNG로 바꾼다.
/// Windows 클립보드 비트맵은 알파 자리가 비어 있어(0) 그대로 쓰면 전부 투명해지므로 BMP는 불투명으로 만든다.
Uint8List? normalizeClipboardImage(Uint8List data) {
  final isPng = data.length > 8 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47;
  final isJpeg = data.length > 3 && data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF;
  if (isPng || isJpeg) return data;
  final isBmp = data.length > 2 && data[0] == 0x42 && data[1] == 0x4D;
  img.Image? decoded;
  try {
    decoded = img.decodeImage(data);
  } on Object {
    return null;
  }
  if (decoded == null || decoded.width == 0 || decoded.height == 0) return null;
  if (isBmp && decoded.numChannels == 4) decoded = decoded.convert(numChannels: 3);
  return img.encodePng(decoded);
}
