import 'dart:io';

import 'package:window_manager/window_manager.dart';

import '../app_identity.dart';

/// 창 제목을 `● 파일 이름 - 앱 이름`으로 둔다 (conventions/title-bar.md §2). 제목 표시줄에는 보이지 않아도
/// 작업 표시줄, Alt+Tab, 화면 낭독기가 읽는다. [file]이 없으면 앱 이름만이다.
Future<void> setWindowTitle({String? file, bool dirty = false}) async {
  final desktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  if (!desktop || Platform.environment.containsKey('FLUTTER_TEST')) return;
  await windowManager.setTitle(file == null ? AppIdentity.displayName : '${dirty ? '● ' : ''}$file - ${AppIdentity.displayName}');
}
