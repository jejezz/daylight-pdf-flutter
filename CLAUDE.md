# Daylight PDF

PDF 변환, 보기, 주석(메모 포함), 페이지 조작, 간단한 편집(글자 상자 넣기, 기존 글자 줄 고치기, 그림 편집)을 한곳에서 하는 데스크톱 앱
(macOS/Windows/Linux, Flutter). 기존 글자는 줄을 통째로 새로 써서 바꾸며, PDF 속 글자를 제자리에서
고치는(`FPDFText_SetText`) 방식은 쓰지 않는다. 되는 것은 전부 되게 만들고, 안 되는 것은 억지로 되게 하지 않는다.

## 공통 규약

릴리스·버전·패키징·정보 창·아이콘·라이선스·UI/UX·글꼴·언어·테마는
https://github.com/jejezz/application-release-templates/tree/main/conventions
규약을 따른다. 이 앱에 적용된 규약 버전: conventions-v1

- 식별자는 `art.zoomon.daylightpdf`, 표시 이름은 `Daylight PDF`다.
  `AppInfo.xcconfig`의 `PRODUCT_NAME`과 `lib/app_identity.dart`는 같게 둔다.
- 버전은 `scripts/bump-version.sh`로 올리고, 병합된 `main`에 태그를 단다.
- `lib/about/`·`lib/settings/`의 공통 파일은 템플릿과 같게 둔다.
- 테마·언어는 `AppSettings`(키 `theme_mode`, `app_locale`)로 다룬다.
- README는 `README.md`(영어)와 `README.ko.md`(한국어)를 같은 내용으로 유지하고
  `python3 tool/readme/check_readme.py`로 검사한다.
- 아이콘은 붉은 문서 + 흰 "PDF" 글씨 + 오른쪽 아래 고양이 발자국 도장이다(2026-12-18에 고양이 + 소품 배지에서 바꿈).
  규약의 고양이 아이콘 방식(`cat.json`·고양이 원본)은 이 앱에서 쓰지 않아 `cat.json`을 지웠다.
  `python3 tool/icon/make_pdf_icon.py`가 그림을 직접 그려 `assets/icon/source_glyph.png`에 저장하고 `generate_icons.py`의 함수로 플랫폼별 아이콘을 만든다
  (판은 크림색 단색, Windows·Linux는 판 없이 문서만). 손으로 고치지 않는다. 공통 파일 `generate_icons.py`는 건드리지 않는다.
  이유: Windows는 PDF 파일 아이콘을 따로 못 바꿔 앱 아이콘이 곧 파일 아이콘이므로, 판 없는 문서 모양으로 했다.
- **PDF 파일 아이콘(탐색기에서 PDF 파일에 보이는 것)은 따로 두지 않는다** — 포기했다(2026-12-04, 되돌린 커밋 `fc6c19f`·`fa06197`).
  ProgID `DefaultIcon`을 exe 리소스로 넣었지만, 이 PC(Windows 11)는 PDF 기본 앱으로 이 앱을 어떻게 고르든(연결 프로그램·설정 앱·다른 앱 거쳐 다시 고르기)
  `UserChoiceLatest`에 `pdf_auto_file`을 저장했고, 탐색기는 그 경우 exe 첫 아이콘(앱 아이콘)을 쓴다. 남은 기록 지우기, `SupportedTypes`에서 `.pdf` 빼기,
  ProgID 이름 바꾸기, AppUserModelID, 자체 서명 모두 효과가 없었다(DoveZip `.zip`은 같은 설치 구성으로 ProgID가 저장된다 — `.pdf`가 보호 확장자라 다른 듯하나 미확인).

## 범위

- 변환: 이미지(PNG/JPG/HEIC) → PDF, SVG → PDF, PDF 호환 `.ai` → PDF, PDF → 이미지,
  일괄 변환. PDF 호환 옵션이 꺼진 `.ai`는 안내 메시지로 처리한다.
  HWP·DOCX·XLSX·PPTX 같은 문서 → PDF는 **이 앱의 범위 밖**이다. HWP 변환(rhwp)을 한 번 넣었다가 PDF 리더기에 어울리지 않아 되돌렸다(변환기 동봉 약 46MB, 큰 문서는 몇 분,
  글꼴 대체로 원본과 달라질 수 있음). 코드·CI·조사 결과는 `archive/hwp-to-pdf` 브랜치(`docs/HWP_CONVERTER_HANDOFF.md`)에 보존했고, 별도 앱·도구로 만들 때 쓴다.
- 보기, 주석(하이라이트·밑줄·도형·손글씨), 메모(PDF 표준 주석), 페이지 조작.
- PDF 엔진은 인터페이스 뒤에 두어 교체 가능하게 한다.

## 테스트

- `flutter test`: 순수 Dart·위젯 테스트. 네이티브 PDFium은 여기서 못 불러온다.
- `integration_test/`: PDFium이 필요한 테스트는 실제 앱에서 돈다. **파일 하나씩** 돌린다
  (`flutter test integration_test/convert_test.dart -d macos`). 여러 파일을 한 번에 돌리면 앞 앱이
  덜 닫혀 "Unable to start the app"으로 실패할 수 있다.
- 변환 실패는 `ConversionException(kind)`로 던지고 문구는 UI가 ARB에서 고른다.

## 변환 한계 (사용자에게 알려야 하는 것)

- `.ai`는 "PDF 호환 파일 만들기"로 저장된 것만 변환한다. 아니면 `notPdfCompatible`로 안내한다.
- SVG 글자에 한글 등 Latin-1 밖 문자가 있으면 대체 글꼴 GowunDodum을 PDF에 넣는다(`SvgToPdf.convert`의
  `loadFallbackFonts`). 이 글꼴에 없는 문자(예: é ñ ü)는 □로 나오고, 이때 SVG 글자 전체가 GowunDodum이 된다.
- 이미지는 PNG/JPG/BMP/GIF/WebP/TIFF. HEIC는 지원하지 않는다(건너뛰고 알림).

## 페이지 도구 (`lib/pages/`)

- 합치기·나누기·추출·재배열·회전·삭제는 모두 `PageOps.build(List<PageRef>, 출력)` 하나로 귀결된다.
  원본은 바꾸지 않고, 출력은 문서를 모두 닫은 뒤 `.tmp`에 쓰고 이름을 바꿔 넣는다(원본 덮어쓰기도 안전).
- 쪽 범위 문법은 `page_ranges.dart` (`1-3, 5, 8-`), 오류는 `ConversionErrorKind.invalidPageRange`.
- **펼침면 나누기**(`spread_tab.dart`, `spread_split.dart`): 한 쪽에 두 면이 나란히 찍힌 스캔본을 정확히 가운데에서 잘라 왼쪽·오른쪽 낱쪽으로 만든다(양쪽 너비가 같다고 가정).
  `PageRef(half:)`로 같은 원본 쪽을 두 번 넣는다. 조립 뒤 `_adjustPages`가 모은 결과를 다시 열어 회전을 더하고 쪽 상자·자르기 상자를 절반으로 줄인다
  (원본 내용은 그대로, 보이는 영역만 줄인다 — 상자를 무시하는 뷰어에서는 전체가 보일 수 있다는 한계).
  쪽 회전(`/Rotate`)이 있으면 보이는 왼쪽이 PDF 좌표의 아래/오른쪽/위가 되므로 `spreadHalfBox`가 회전별로 바꾼다. 쪽 범위를 비우면 모든 쪽, 적으면 그 쪽만 나누고
  나머지는 그대로 둔다. 오른쪽 면 먼저 옵션 있음. 시험: `test/spread_split_test.dart`, `integration_test/pages_test.dart`(Windows에서 실행 확인).
- **쪽 조립(`PageOps._assemble`)**: pdfrx의 `output.pages = [...]`는 쪽을 하나씩 가져와 공유 글꼴·이미지를 쪽마다 통째로 복사한다. 실제 PDF에서
  나누지 않고 다시 조립만 해도 원본의 3~13배(34MB 스토리보드 → 450MB)로 불었고, 펼침면 나누기는 거기에 2배가 더 붙었다. 그래서 같은 원본이 이어지는 구간마다
  `FPDF_ImportPagesByIndex`를 **한 번** 불러 공유 객체를 한 번만 복사한다(결과가 원본과 거의 같은 크기). 새 문서는 `saveDocumentBytes`로 저장하고, 회전·자르기가 있으면
  결과를 `openData(maxSizeToCacheOnMemory: 전체 크기)`로 다시 연다(메모리 문서라 Dart 콜백이 없다). **조립할 원본은 파일 전체를 메모리로 읽어
  `openData(maxSizeToCacheOnMemory: 크기+1)`로 연다**: ① 기본 `openData`는 1MB를 넘으면 Dart 읽기 콜백으로 열려서, 메인 스레드의 `ImportPagesByIndex`가 아직 읽지 않은
  객체를 만나면 "Cannot invoke native callback"으로 앱이 죽는다(실제로 죽었다). ② `openFile`은 파일을 붙들어, Windows에서 같은 이름으로 덮어쓸 때 이름 바꾸기가 막혔다.
  쪽 수만 볼 때(`pageCount`)는 `openFile`. 출력은 `.tmp`에 쓴 뒤 이름을 바꾸는데, Windows는 방금 닫은 문서의 핸들이 잠깐 남으므로 0.1초 간격으로 최대 15번 다시 한다.
  **보기 화면이 연 파일 덮어쓰기(`SourceHolder`)**: Windows는 열린 파일 위로 이름을 바꿀 수 없어서, 보기 화면이 `PageToolsScreen(holder: this)`로 자신을 넘기고
  저장 탭(편집·합치기·펼침면 나누기)은 저장 위치가 그 파일이면 `releaseHeldTarget`으로 놓아 달라고 한다. 보기 화면은 `release()`에서 뷰어를 치워 문서를 닫고(0.3초 대기),
  저장이 끝나면 `reacquire()`로 다시 열어 새 내용을 읽는다(실행 취소 기록은 비운다). **저장하지 않은 주석이 있으면 놓지 않고** "보기 화면에서 먼저 저장하세요"로 막는다.
  덮어쓴 경우는 보기 화면이 스스로 다시 읽으므로 알림에 [열기]를 붙이지 않는다(`showSaved`).
  편집 탭의 저장 위치 창은 `EditTab(savePicker:)`·`EditTab.savePickerOverride`로 시험에서 바꾼다.
- **저장 알림의 [열기](`showSavedMessage`)**: 데스크톱은 **새 창(새 프로세스)** 에서 연다(`openInNewWindow`, `lib/platform/new_window.dart`): Windows·Linux는
  `Platform.resolvedExecutable --new-window <경로>`, macOS는 `open -n <번들.app> --args --new-window <경로>`. 새 프로세스는 `main`의 `pdfFromArguments`로 그 PDF를 열고,
  `--new-window`면 창을 (32,32) 어긋나게 둔다. 띄우지 못하거나 모바일이면 이 창에서 `openPdf`로 보기 화면에 간다. 시험은 `newWindowLauncherForTest`로 프로세스를 띄우지 않는다.
  못 시험한 것: 실제로 새 프로세스를 띄우는 것(시험 앱이 또 떠 버린다), macOS·Linux.
  시험: `integration_test/spread_quality_test.dart`(공유 이미지 용량, 왼쪽/오른쪽 면이 실제로 그려지는지), `integration_test/edit_save_test.dart`(쪽 옮겨 저장: 다른 이름·같은 이름·열려 있는 파일, 보기 화면이 연 파일 덮어쓰기, [열기]).
- 앱 바의 `FocusTint`가 `window_manager`를 부르므로, 통합 테스트에서 앱 바가 있는 화면을 띄울 때는
  `windowManager.ensureInitialized()`를 먼저 해야 한다(안 하면 플러그인이 앱을 죽인다).

## Windows 시작 속도와 Impeller (`windows/runner/main.cpp`, `tool/startup_ab.ps1`)

- **Windows는 기본으로 Impeller를 끈다(Skia).** 환경변수 `DAYLIGHT_IMPELLER=1`(또는 `true`)이면 켠다. 새 창([열기])도 환경변수를 물려받는다. 다른 플랫폼은 Flutter 기본값 그대로다.
- 이유: 릴리스 빌드(Flutter 3.47.8, Windows 11)에서 "창이 보일 때까지"를 3모드 × 5회 섞어서 쟀다(`powershell -File tool/startup_ab.ps1 [-Pdf 경로]`, 먼저 `flutter build windows --release`).
  Flutter 기본(= Impeller 켬) 평균 2.3~2.4초(2.05~2.64), 켬 2.6초, **끔 0.87~0.88초**(0.67~1.34). PDF를 넘기든 안 넘기든 같았다.
- 스크립트의 "Flutter 기본" 행은 이제 앱 기본(끔)과 같고, "Impeller 켬/끔" 행이 환경변수로 강제한 값이다.
- 측정은 한 PC·한 GPU다. **끈 상태의 화면 품질·스크롤·큰 PDF 확대/축소 성능은 측정하지 않았다** — 문제가 보이면 `DAYLIGHT_IMPELLER=1`로 비교한다.

## Windows 10에서 앱이 안 열린다는 보고 (`fix/windows10-startup`, 원인 미확정)

- 창은 `main.dart`가 준비를 마친 뒤 `windowManager.show()`로만 보이므로, 그 앞에서 실패하거나 멈추면 **창 없이 프로세스만 남는다**. Windows 10 PC가 없어 원인은 아직 모른다.
  정적 분석으로 뺀 것: 러너는 Windows 10에서 되는 Daylight Terminal과 같고, 모든 DLL(`pdfium.dll` 포함)의 가져오는 함수가 Windows 10에 있다.
- 그래서 넣은 것: ① **`StartupLog`**(`lib/platform/startup_log.dart`): 시작 단계마다 시간·오류를 `%LOCALAPPDATA%\Daylight PDF\startup.log`(그 밖은 임시 폴더 `daylight_pdf/`)에 남기고,
  멈춘 단계는 제한 시간 뒤 건너뛴다(pdfrx 초기화는 실패해도 문서를 열 때 다시 시도). 설정을 못 읽으면 `StartupErrorApp`이 오류와 기록 위치를 보인다.
  ② 러너(`flutter_window.cpp`)가 10초 안에 창이 안 보이면 직접 띄운다. ③ **VC++ 런타임 동봉**(`windows/CMakeLists.txt`의 `InstallRequiredSystemLibraries`, Release/Profile):
  빌드 출력·설치 파일에 `msvcp140.dll`·`vcruntime140(_1).dll` 등이 들어간다. 런타임이 없거나 System32의 런타임이 빌드한 MSVC보다 오래된 PC를 막는다
  (옛 `msvcp140.dll` + MSVC 14.40+ 빌드는 `std::mutex`에서 죽는다). 변수 이름은 `CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP`이다(`..._RUNTIME_SKIP`이면 `bin/`에 설치하려다 빌드가 깨진다).
- **이 세 가지를 넣은 portable 빌드가 Windows 10에서 실행되는 것을 확인했다**(2026-11-12). 어느 것이 고쳤는지는 그 PC의 `startup.log`로 가린다
  (`ERROR`·`timed out` 줄이 없고 `window shown`이면 런타임 동봉이 고친 것이다).
- 다시 보고가 오면 받을 것: `startup.log`, 작업 관리자에 프로세스가 남는지, 이벤트 뷰어 "Application Error"의 오류 모듈 이름.

## 주석 (`lib/engine/annotations/`) — 5단계 스파이크 결과

PDFium FFI(`pdfium_dart`)로 `PdfiumAnnotations.add/read/remove`를 구현했다. 문서는 pdfrx의 `useNativeDocumentHandle`로
빌려 쓰고, 저장은 평소처럼 `encodePdf()`다. **되는 것** (PDFium과 macOS PDFKit에서 종류·위치·색·한글 내용·표시 확인):

- 형광펜(곱하기 혼합이라 글자를 가리지 않음), 밑줄, 스티커 메모(한글 내용 보존), 손글씨, 사각형, 원, 삭제(저장 후 유지).

**안 하는 것**: FreeText(화면에 직접 보이는 글상자). PDFium이 외형을 만들어 주지 않아 직접 외형 스트림과 글꼴을
써야 하는데, 되는 방법을 확인하지 못했다. 메모는 스티커 메모로 대신한다. 미리보기·PDFKit·PDFium 외의 뷰어
(Acrobat, 브라우저 등)에서의 표시는 시험하지 못했다.

규칙: 좌표는 PDF 사용자 공간(원점 왼쪽 아래, pt). 색은 0xAARRGGBB이고 알파는 불투명도가 된다.

## 글자 상자·그림 편집 (`lib/engine/editing/`, `lib/viewer/page_edit_state.dart`·`edit_layer.dart`) — 데스크톱만

- 되는 것: 글자 상자 추가, 그림 넣기·이동·크기(비율 유지)·바꾸기·삭제, 실행 취소(주석과 한 줄기, `AnnotationState.perform`). 고를 수 있는 것은 **원래 그림과 이번에 넣은 것**뿐이고,
  저장 뒤 다시 열면 넣었던 글자 상자·그림(폼 객체)은 그림 편집 도구로 더 고를 수 없다(한 줄 글자는 글자 고치기 도구로는 고칠 수 있다). 수정 금지 문서는 막고 서명 문서는 경고한다.
- 새로 넣는 것은 `pdf` 패키지로 만든 한 쪽짜리 "도장"을 폼 객체로 얹는다(`stamp.dart`): 글꼴은 고른 글꼴(시스템 글꼴 또는 내장 GowunDodum)에서 쓴 글자만(수 KB), JPEG는 재압축 없음, PDFium 글꼴 콜백 없음.
  고른 글꼴에 없는 문자(한자·이모지 등)는 말없이 빠지므로 입력창이 막는다(`missingCharacters`).
- 삭제는 바로 없애지 않고 객체를 x+100000pt로 옮겨 두고(되돌리기), 저장·인쇄 때 `PageEditState.export`가 사본에서 실제로 뺀다(시험 PDF에서 그림 데이터가 남지 않음을 확인).
  그래서 쪽의 객체 번호가 편집 중에 바뀌지 않는다. 새 객체는 항상 맨 끝(맨 위 층)이다.
- **클립보드에서 붙여넣기**(그림 편집 도구에서 Ctrl+V / ⌘V, 또는 "붙여넣기" 단추): `readClipboardImage`(`lib/viewer/clipboard_image.dart`, `pasteboard` 플러그인)가
  그림 내용(화면 캡처 등)을 먼저, 없으면 복사한 그림 파일(탐색기·Finder)을 읽어 "그림 넣기"와 같은 자리(쪽 가운데)에 넣는다. 없으면 "클립보드에 그림이 없어요".
  PNG·JPEG는 그대로, 그 밖(Windows는 BMP)은 PNG로 바꾼다. **Windows는 투명도를 잃는다**: 플러그인이 비트맵(CF_DIB)만 읽고 알파 자리가 비어 있어 불투명으로 만든다
  (투명 PNG를 복사하면 투명했던 곳이 검정 등으로 채워질 수 있다). 시험: `test/clipboard_image_test.dart`, `integration_test/paste_image_test.dart`(실제 클립보드를 덮어쓰므로
  `--dart-define=CLIPBOARD=true`일 때만; 플러그인의 `writeFiles`는 클립보드를 비우지 않아 시험에서 먼저 비운다). Windows에서만 돌렸다.
- 도구 안내와 편집 단추(`ToolOverlay`)는 도구 줄이 아니라 쪽 위에 띄운다(도구 줄은 960~1600에서 넘침 시험).
- PDFium 호출은 모두 pdfrx 작업 스레드(`BackgroundWorker.compute`)에서 한다.
- 못 시험한 것: 실제 파일 선택 창으로 그림 넣기·바꾸기, 저장 창, 회전한 쪽의 실제 화면(행렬 계산만 단위 시험), Word PDF를 화면에서 편집, macOS·Linux, 다른 뷰어에서의 표시.
- 시험: `test/page_edit_state_test.dart`, `test/stamp_test.dart`, `integration_test/page_edit_ui_test.dart`.

### 기존 글자 고치기 (`DrawTool.editText`, `text_lines.dart`, `system_fonts.dart`, `font_choice.dart`)

- 방식: 줄을 클릭하면 그 줄의 조각(같은 기준선·방향·비슷한 크기, 간격 1.5×크기 이하)을 모아 `TextLine`으로 만들고, 창에 같은 글자·크기·색을 채운다.
  바꾸면 조각을 모두 치우고(지우기와 같은 x+100000 방식) 그 줄 기준선 시작점에 `lineStamp`(한 줄 도장)를 얹는다. 한 번의 실행 취소로 되돌아가고, 넣은 줄은 그림 편집 도구로 골라져 옮길 수 있다.
- **글꼴**: 글자 데이터를 PDF에서 꺼내지 않는다(부분 집합이라 없는 글자가 빠진다). PDF의 글꼴 **이름**(`BCDEEE+MalgunGothic`)을 읽어 이 컴퓨터에 설치된 같은 글꼴을 찾아 쓴다
  (`matchPdfFont`: 부분 집합 접두어를 떼고 정규화 → PostScript/전체 이름 일치 → 가족 이름 + 굵기·기울임). 없으면 시스템 기본 한글 글꼴(`defaultSystemFont`: 맑은 고딕 → Apple SD Gothic Neo → 나눔고딕 → Noto Sans KR),
  그것도 없으면 앱 내장 고운돋움. 창에 "원래 글꼴: X" 또는 "원래 글꼴(X)이 이 컴퓨터에 없어 Y(으)로 씁니다"를 보이고, 글꼴 메뉴(검색 가능)로 바꿀 수 있다. 새 글자 상자도 같은 메뉴를 쓴다(처음엔 시스템 기본 글꼴).
- 시스템 글꼴 목록(`systemFonts`)은 글꼴 파일의 표 목록과 name 표만 읽는다(이 PC 462개, 0.2~1.8초, 처음 한 번 `Isolate.run`). glyf가 없는 CFF(.otf)·비트맵 글꼴·삽입 금지(fsType 0x2) 글꼴은 뺀다.
  `.ttc`는 그 글꼴만 떼어 낸다(`extractFace`). `pdf` 패키지가 쓴 글자만 넣으므로 한 줄에 약 5KB 는다.
- 글자 크기는 `fontSize`와 `fontSize × 행렬 배율` 중 객체 높이에 가까운 것(Edge는 32 × 0.75).
- **고친 줄 다시 고치기**: 고친 줄은 글자 도장(폼 객체)이라 글자 객체가 아니다. 그래서 `listObjects`가 폼 객체 안의 객체를 한 겹 읽어(`PageObjectInfo.children`, 쪽 좌표로 바꿈)
  글자만 들었고 정확히 한 줄인 폼을 한 줄로 본다(`indices`는 폼 번호 하나 — 다시 고치면 폼을 통째로 치운다). 저장 뒤 다시 열어도 같다(폼 안 글자의 글꼴 이름이 그대로 남아 같은 글꼴을 찾는다;
  내장 고운돋움이면 고운돋움). 한 줄짜리 글자 상자도 이렇게 고쳐진다. 여러 줄 글자 상자·그림이 섞인 폼은 줄로 보지 않는다.
- **용량**: 고친 줄의 옛 도장은 저장할 때 사본에서 빠지고 파일에 남지 않는다(`text_edit_test`: 원본 5.1KB → 한 번 고침 8.2KB, 한 세션에서 20번 8.4KB, 저장·다시 열기·고치기 5번 모두 8.3KB).
  늘어나는 양은 고쳐져 있는 줄 수 × 약 3~5KB(줄마다 글꼴 조각을 따로 넣는다)이고 고친 횟수와는 상관없다.
- **한계**: 고친 줄은 원래 PDF의 글자 간격 조정(커닝·양쪽 맞춤)을 잃어 간격이 조금 다르다(같은 글자를 다시 써도 Word·Edge 샘플에서 띄어쓰기가 좁아짐, 창에 안내). 줄 단위이고 여러 줄 문단은 줄마다 따로다.
  다른 PC에서 열면 그 PC 글꼴로 바뀌지 않는다(이미 넣은 글자다). 글꼴 이름이 CP949 바이트로 된 PDF(굴림 이름 PDF)는 이름이 맞지 않아 기본 글꼴이 된다. 폼 객체 안 글자·저장 뒤 다시 연 도장은 줄로 나오지 않는다.
- 시험: `test/text_lines_test.dart`(묶기·이름 맞추기), `integration_test/text_edit_test.dart`(실제 글꼴 찾기, 조각난 줄 고치기, `EDIT_PDFS`로 준 PDF 보고서 — Word·Edge 샘플 9줄 모두 맞는 글꼴),
  `integration_test/page_edit_ui_test.dart`(화면에서 줄 클릭 → 창 → 바꾸기 → 되돌리기). Windows에서만 돌렸다. macOS·Linux 글꼴 폴더 경로는 못 시험했다.

### 제자리 글자 수정(`FPDFText_SetText`)을 하지 않는 이유 (시험 결과)

`integration_test/edit_spike_test.dart`(`--dart-define=EDIT_PDFS=a.pdf;b.pdf`)와 `tool/edit_spike/make_samples.ps1`로 다시 확인할 수 있다.
다음에 해 볼 것: PDF 글꼴 이름을 읽어 PC에 설치된 같은 글꼴로 다시 쓰기.

- 같은 글자를 다시 써도(쪽 내용 재작성) 화면은 픽셀까지 같았다. 그림 이동·삭제도 다른 곳을 건드리지 않았다.
- 부분 집합 글꼴: 있던 글자로만 바꾸면 되고, 없는 글자는 빠진다(`새글 Zq7 홿` → `q`와 빈칸만).
- 글꼴 갈아 끼우기는 되지만 맑은 고딕 전체가 들어가 7.6MB 늘었고, 새 객체는 그리는 순서가 맨 뒤로 간다.
- 한 줄이 여러 객체로 쪼개져 있다(커닝: "quar"·"t"·"er"). 줄 편집은 조각을 묶어야 한다.
- 폼 XObject 안의 글자(Edge의 투명도·그라디언트 문단)는 목록에 나오지 않아 고칠 수 없다.
- **Word가 만든 PDF(Microsoft 365, `SaveAs2` PDF): 원래 글꼴로 `FPDFText_SetText`를 하면 안 된다.** 같은 글자를 다시 써도 띄어쓰기가 □가 된다
  (글꼴 2종의 글자 객체 12개 모두 화면이 달라짐). 원인: Word의 ToUnicode가 코드 0(.notdef)과 실제 공백 코드를 모두 U+0020으로 적는데 PDFium은 0을 고른다.
  커닝 조정도 사라진다. **글자가 같게 읽혀도 깨진 것일 수 있으니 반드시 그려서 비교한다.** 글꼴 갈아 끼우기·그림 이동·삭제는 Word PDF에서도 다른 곳을 건드리지 않았다.
- 못 한 것: 한글(HWP)이 만든 PDF, 회전한 쪽, macOS·Linux, 다른 뷰어에서의 표시.

## 보기 기능 (`lib/viewer/`)

- **글자 검색(⌘F / Ctrl+F)**: `ViewerSearchBar`가 pdfrx `PdfTextSearcher`를 쓴다. 찾기는 입력 0.5초 뒤 시작, Enter/Shift+Enter(또는 단추)로 이동, Esc로 닫는다.
  함정: `PdfTextSearcher`는 **문서가 열린 뒤에야 만들 수 있고**(`onViewerReady`에서 만든다), 결과 사이를 옮긴 뒤에는 듣는 쪽에 알리지 않으므로
  "3 / 12" 표시는 우리가 `setState`로 다시 그린다. 강조는 `pagePaintCallbacks`.
- **목차(북마크)**: `document.loadOutline()` → 사이드바 "쪽 / 목차" 전환(목차가 있을 때만), `OutlinePanel`(펼침 트리), 누르면 `goToDest`.
  사이드바 썸네일은 본문과 **같은 문서**를 쓴다(따로 열면 암호 PDF는 암호를 두 번 묻고 주석도 안 보인다).
- **암호 PDF**: `PdfViewer.file(passwordProvider: _askPassword)` → `showPasswordDialog`. pdfrx는 null(취소)이나 맞는 암호가 나올 때까지 되풀이해 부르므로
  두 번째부터 "암호가 맞지 않아요" 안내를 붙인다. 취소하면 "암호로 보호돼 있어요" 문구를 보인다. 페이지 도구(합치기 등)는 아직 암호 PDF를 열지 못하고 안내만 한다.
- **보기 맞춤**: 확대/축소 옆 메뉴 — 너비에 맞춤(`calcMatrixFitWidthForPage`), 쪽에 맞춤(`calcMatrixForFit`), 실제 크기 100%(`calcMatrixFor(zoom: 1)`).
  쪽 이어 보기만 지원한다(한 쪽씩/두 쪽 보기는 pdfrx `layoutPages`를 직접 짜야 해서 하지 않았다).
- 시험(`integration_test/viewer_features_test.dart`): 검색 개수·이동·Esc, 목차 이동, 암호(틀림→맞음, RC4 40비트 PDF를 시험 안에서 직접 만든다), 맞춤 크기.
  통합 시험 요령: 대화상자와 pdfrx 비동기 작업이 섞이면 프레임(`pump`)과 실제 시간(`runAsync`)을 번갈아 기다려야 하고, 입력칸은 `tap`으로 초점을 준 뒤 `enterText`.

- **북마크(⌘D / Ctrl+D, 앱 바 단추, 사이드바 "북마크" 탭)**: 현재 쪽에 달고 지운다. `BookmarkStore`(`lib/viewer/bookmarks.dart`)가 설정(`bookmarks` 키)에
  **파일 경로별 쪽 번호**로 저장한다 — PDFium에는 북마크를 쓰는 API가 없고 원본 PDF를 건드리지 않기 위해서다. 그래서 다른 경로로 저장한 사본이나
  옮긴 파일에는 따라가지 않는다(모바일은 앱 보관함 복사본의 경로가 같으니 그대로 유지). 사이드바 탭은 목차가 없어도 항상 보인다. 시험: `bookmarks_test`,
  `bookmarks_panel_test`, `integration_test/bookmark_test.dart`.

- **주석 목록 검색**: 주석이 있으면 목록 위에 검색칸이 뜨고 `filterAnnotations`가 **메모 내용**(대소문자·앞뒤 공백 무시)으로 거른다. 형광펜·도형처럼 내용이 없는 주석은
  검색어가 있으면 빠진다. 본문 검색(⌘F, `PdfTextSearcher`)과는 별개다. 시험: `test/annotation_panel_test.dart`.

- **왼쪽 사이드바(쪽·목차·북마크) 너비 조절**: 오른쪽 가장자리의 끌개(`_SidebarResizeHandle`, 마우스 10px·터치 24px)를 좌우로 끈다. 148~480px(보기 창 너비의 절반 이하)로 제한하고,
  끌기를 마치면 설정(`viewer_sidebar_width` 키)에 저장해 다음에 연 문서에도 쓴다. 정한 적이 없으면 쪽 148, 목차·북마크 248. 쪽 썸네일 높이는 너비에 비례해 커진다.
  시험: `integration_test/sidebar_resize_test.dart`.

## 주석 UI (`lib/viewer/`) — 6단계

- 형광펜·밑줄은 "글자를 마우스로 고르고 도구 모음 버튼"(`lineBoxes`가 선택한 글자를 줄별 상자로 바꾼다).
  메모(클릭)·손글씨·사각형·원은 도구 모드: `DrawLayer`가 뷰어 위에서 마우스 입력을 받아
  `controller.getPdfPageHitTestResult`로 쪽과 PDF 좌표(쪽 회전 반영)로 바꾼다. 그리는 도구가 켜지면 화면 끌기만 꺼진다.
- 주석은 열린 문서(메모리)에 바로 쓰이고, 저장 단추가 `encodePdf()`를 새 파일로 쓴다. 저장 안 한 주석이 있으면
  나갈 때 묻는다(`PopScope`).
- **pdfrx 함정**: 쪽 크기·회전이 같으면 이미 그린 쪽 이미지를 다시 그리지 않는다(`reloadPages`로는 안 바뀐다). 처음엔
  `annotationRenderingMode`를 번갈아 바꿔 캐시 전체를 비웠지만 주석을 달 때마다 모든 쪽이 깜박였다. 지금은
  `third_party/pdfrx`(2.6.5 사본, 고친 곳은 `DAYLIGHT PATCH` 한 군데, `DAYLIGHT_PATCH.md` 참고)가 다시 읽은 쪽만 "바뀜"으로
  표시해, 새 그림이 준비될 때까지 옛 그림을 보여 주고 바뀐 쪽만 다시 그린다. pdfrx를 올릴 때 이 패치를 다시 적용한다.
  (이 패치를 끄면 `annotation_ui_test`의 회전한 쪽 시험이 실패한다.)
- **큰 문서**: 주석 목록은 건드린 쪽만 다시 읽는다(`AnnotationState.refresh(pages:)`). 복잡한 쪽 300장(347MB)에서 전체 읽기는
  약 12초였다. 저장(`encodePdf`)은 파일 전체를 메모리에 올리므로 파일 크기만큼 메모리를 쓴다 (2GB 문서 ≈ 2GB).
- 시험한 것: macOS의 실제 화면 구동(그리기·메모·형광펜·삭제·나가기 확인), 평평한 쪽과 90° 회전한 쪽에서 그린 위치.
  **못 시험한 것**: 저장 창(네이티브)을 통한 저장 클릭, Windows·Linux.

## 인쇄 (`lib/print/`)

- 보기 화면의 인쇄 단추(⌘P / Ctrl+P) → `showPrintDialog`: 왼쪽에서 설정, 오른쪽에서 가공 결과 미리보기(앞 12쪽만), "인쇄 창 열기"가
  `printing`의 `Printing.layoutPdf`로 **운영체제 인쇄 창**을 연다(사용자가 거기서 취소하면 설정 창은 남고, 인쇄·PDF 저장이 되면 닫힌다).
  프린터·매수·양면·컬러·용지함은 그 창이 맡고, 앱은 PDF를 찍기 전에 가공하는 설정만 둔다. 열린 문서를 `encodePdf()`로 넘기므로
  저장 안 한 주석도 찍힌다.
- **1차 옵션**: 범위(전체/현재 쪽/`1-3, 5, 8-`), 홀수·짝수, 거꾸로, 주석 포함 여부, 크기(맞춤/큰 쪽만 줄임/원래 크기), 여백, 용지, 쪽 방향에 맞춰 용지 돌리기.
  **2차 옵션**: 한 장에 2/4/6/9쪽 모으기(`planSheet`: 첫 쪽 모양에 칸이 가장 가까운 용지 방향을 고름), 소책자(`bookletOrder`: 접어 철하는
  순서, 4의 배수로 빈 쪽), 쪽마다 테두리, 쪽 번호(원래 쪽 번호, 자리 4곳, "3 / 12" 선택), 워터마크 글자(한글 가능), 흑백 강제.
- 가공은 `PrintProcessor.build`(PDFium FFI): ① 고른 쪽을 새 문서로 모은다(`pages =`는 저장할 때 모으므로 `encodePdf` 뒤 다시 연다)
  ② 주석을 지우거나(`FPDFPage_RemoveAnnot`) 쪽 내용에 굽는다(`FPDFPage_Flatten(page, 0)`) ③ 쪽마다 용지(또는 모으기 칸)에 배율·여백대로
  놓는다(`FPDFPage_TransFormWithClip`, 쪽 회전 `/Rotate`는 그대로 둔다. 배치 계산은 순수 함수 `placePage`) ④ 쪽 번호·워터마크·테두리를
  `pdf` 패키지로 만든 겹침 PDF에서 폼 객체로 입힌다(`FPDF_NewXObjectFromPage`, 회전된 쪽은 `visibleToUser`로 되돌려 입힘)
  ⑤ 모으기·소책자는 `FPDF_ImportNPagesToOne`(+ `FPDF_ImportPagesByIndex`, 저장은 `saveDocumentBytes`) ⑥ 흑백이면 쪽을 그려
  회색 JPEG 쪽으로 바꾼다(`rasterizeToGray`, 인쇄 200dpi / 미리보기 96dpi). ⑥만 아니면 글자·그림은 벡터 그대로다.
- **PDFium 함정 (실제 앱이 두 번 죽었다)**: PDFium은 글꼴이 필요할 때 시스템 글꼴 대체 콜백을 부르는데, 그 콜백은 pdfrx 작업 스레드(isolate)에만
  등록돼 있어 **메인 스레드에서 글꼴을 읽게 되면 "Cannot invoke native callback from a different isolate"로 앱이 죽는다.** 안전한 것과 위험한 것:
  - 위험: `FPDF_RenderPageBitmap`(주석 포함), `FPDFPage_TransformAnnots`(주석 목록을 만들며 내용 있는 주석마다 팝업+글꼴), PDFium으로 글자 넣기,
    **pdfrx가 열지 않은 새 문서(예: `FPDF_ImportNPagesToOne` 결과)의 쪽을 `FPDF_LoadPage`** (쪽 안 폼에 글꼴 미포함 글자가 있으면 죽는다).
  - 안전: pdfrx가 연 문서의 `FPDF_LoadPage`(작업 스레드가 글꼴을 이미 읽어 캐시됨), `FPDFAnnot_*`(주석 하나씩), `FPDFPage_Flatten`(그리기 뒤),
    `FPDF_ImportNPagesToOne`·`FPDF_ImportPagesByIndex`·`FPDF_SaveAsCopy` 자체.
  - 위험: **pdfrx가 연 문서의 아직 읽지 않은 객체**를 메인 스레드 PDFium이 건드리는 것. pdfrx는 문서를 필요할 때 읽는 콜백(작업 스레드에만 묶임)으로 열어서,
    큰 PDF에서 `FPDF_ImportNPagesToOne`이 "Cannot invoke native callback"으로 앱을 죽였다(작은 파일은 열 때 다 읽혀서 안 죽는다). 그래서
    `PrintProcessor`는 메인 스레드 작업 전에 `_warmUp`(문서를 한 번 통째로 저장해 모든 객체를 읽어 둠)을 한다. `print_large_test`(80쪽 16MB)가 지킨다.
  - 그래서: 주석 모양(AP)은 `PdfPage.render`(작업 스레드)로 만들고, 글자는 `pdf` 패키지 겹침으로 넣고, 모은 결과의 쪽은 열지 않는다.
  시험은 글꼴 미포함 TrueType 글자가 든 PDF와 글자 있는 메모로 이를 지킨다(`print_extra_test`, `print_test`, `print_large_test`).
- 그 밖의 함정: `FPDFPage_Flatten`의 인쇄 모양(1)은 인쇄 플래그 없는 주석을 건너뛴다 → 화면 모양(0)을 쓰고, 새 주석에도 인쇄 플래그(4)를 단다.
  `TransFormWithClip`의 자르기 상자는 행렬이 닿기 전 좌표(= 새 쪽 상자 좌표)다. `ImportNPagesToOne`은 주석을 버리므로 먼저 구워야 한다.
  한 채널 JPEG는 `pdf` 패키지가 색 공간을 잘못 읽어 빨갛게 나온다(채널 셋에 같은 값).
- 운영체제 창에서 용지를 바꾸면 `onLayout`이 새 크기로 다시 가공한다(`optionsForFormat`). 미리보기 `PdfViewer`는 바뀔 때마다 새 키로 만든다.
- 시험한 것: 실제 PDFium으로 쪽 선택·용지·주석·여백·크기·회전·모으기·소책자 순서·쪽 번호(회전한 쪽 포함)·워터마크·흑백(픽셀 확인), 설정 창 구동,
  macOS 인쇄 창이 가공 결과를 미리 보여 주는 것. **못 시험한 것**: 실제 프린터 출력(이 맥에 프린터 없음), Windows·Linux 인쇄 창, 소책자를
  실제 양면으로 접어 보는 것, 다른 뷰어에서 주석이 찍히는지.

## Android 스파이크 (`feat/android-spike`) — 읽기 + 주석 전용 앱 가능성 확인

목표: 인쇄·페이지 도구·변환은 빼고 **PDF를 읽고 스케치 메모처럼 주석만 다는** 폰·태블릿 앱. 실기기(Lenovo Idea Tab, 2560x1600, S펜)에서 확인했다.

- **되는 것(실기기 확인)**: Android 빌드(`flutter build apk --debug`, 라이선스 동의 없이 됨), 앱 시작, 시스템 파일 선택 창으로 PDF 열기(`file_selector`가 앱 캐시로 복사해 준다),
  PDFium 렌더링, 썸네일, 최근 파일, **손가락 손글씨**(그리기 층이 `Listener`라 터치 그대로), 메모 놓기(SVG 아이콘 모양 포함), 길게 눌러 글자 선택 후 형광펜,
  저장(시스템 "문서 만들기" 창). 메모 입력은 소프트 키보드가 올라온다. 메인 스레드 PDFium 크래시는 이번 범위에서 나지 않았다.
- **고친 것**: ① `getSaveLocation`이 Android에 없어(`UnimplementedError`) 모바일 저장은 `FilePicker.saveFile(bytes:)`로 한다(`_saveMobile`).
  ② pdfrx 기본 글자 선택 도구줄이 Android에서 "No MaterialLocalizations found" 오류 화면을 낸다 → `buildContextMenu`로 직접 만든 도구줄(`_selectionMenu`: 형광펜·밑줄·복사·모두 선택)을 쓴다.
- **아직 데스크톱 모양 그대로인 것(다음 일)**: 폰 화면 재배치(사이드바·도구 줄), "쪽을 클릭해…" 같은 마우스 문구, 홈의 "끌어다 놓으세요", 인쇄·페이지 도구·변환 단추 숨기기,
  그리는 도구가 켜졌을 때 두 손가락 이동·확대, 펜 굵기, 선택 도구줄 위치(글자를 가린다), 저장 후 알림(내부 번호가 아닌 이름).
- **주의**: `adb`는 기기가 둘 이상일 때 `-s <기기>`를 꼭 붙인다(실기기와 에뮬레이터). 에뮬레이터는 시작 직후 `offline`일 수 있다. 큰 APK(디버그 200MB)는 설치에 1~2분 걸린다.
- 식별자는 `art.zoomon.daylightpdf`(Android `applicationId`·`namespace`), 표시 이름 `Daylight PDF`. 릴리스 서명은 `android/key.properties`(커밋하지 않음: `storeFile`·`storePassword`·`keyAlias`·`keyPassword`)가 있으면 그 키로, 없으면 디버그 키로 한다(`android/app/build.gradle.kts`). CI의 `build-android` 작업이 `ANDROID_KEYSTORE_BASE64`·`ANDROID_KEYSTORE_PASSWORD`·`ANDROID_KEY_ALIAS`·`ANDROID_KEY_PASSWORD` Secrets로 이 파일을 만들어 서명한 APK(`<FileName>-<version>-android.apk`)를 릴리스에 올린다. Play 트랙은 아직 구성하지 않았다.
- **릴리스 APK가 시작하다 멈춘 적이 있다**(`NoSuchMethodError: SharedPreferencesApiRegistrar.getAll`): `shared_preferences_android` 2.5.0이 JNI로 찾는 Kotlin 클래스를 R8이 지우지 않게 하는 규칙을 빠뜨렸다(2.5.2에서 고침). 디버그 빌드는 줄이지 않아 드러나지 않는다. 2.5.4로 올린 뒤 에뮬레이터(Android 9)에서 릴리스 APK가 켜지는 것을 확인했다. JNI를 쓰는 플러그인을 올릴 때는 릴리스 APK로 시작을 확인한다.

## 모바일(Android 태블릿) 시작 화면과 파일 열기

- 모바일 판별은 `isMobilePlatform`(`lib/platform/platform_kind.dart`, `defaultTargetPlatform` 기준 Android·iOS). **`flutter test`의 기본 플랫폼은 Android**라서 화면이 플랫폼마다 다른 위젯 시험은
  `testWidgets(..., variant: TargetPlatformVariant.only(...))`로 어느 쪽인지 정한다 (`debugDefaultTargetPlatformOverride`를 직접 바꾸면 테스트 틀이 "값이 바뀌었다"고 실패한다).
  통합 시험(macOS)은 데스크톱이다.
- **모바일 홈**(`HomeScreen._mobile`): 큰 "PDF 열기" 카드 하나 + 최근 파일 카드(이름, "날짜 · 크기", 너비에 따라 1~3열, 높이 84). 끌어놓기·변환·페이지 도구는 없다. 보기 화면에서도 인쇄·페이지 도구 단추는 숨긴다.
- **열린 파일은 앱 보관함에 복사**한다(`OpenedFiles`, `getApplicationSupportDirectory()/opened/<시각>/이름.pdf`): 파일 선택 창과 다른 앱이 주는 파일은 캐시 복사본이라 시스템이 지울 수 있어
  최근 파일이 열리지 않게 되기 때문이다. 같은 파일을 다시 열면 내용이 같은 기존 복사본을 재사용한다(`adopt`가 64KB씩 비교; 없으면 최근 목록에 중복이 쌓인다). 최근 목록에서 빠진 복사본은 `prune`이 지운다. 열기의 공통 경로는 `openPdf`(보관함 복사 → 최근 목록 → 보기 화면).
- **다른 앱에서 열기**: `AndroidManifest.xml`의 `VIEW`/`SEND` + `application/pdf` 필터, `MainActivity.kt`가 `content://` 주소를 앱 캐시로 복사해(표시 이름을 지킨다)
  MethodChannel `art.zoomon.daylightpdf/incoming`으로 Dart에 넘긴다(시작할 때는 `initialFile`, 켜져 있을 때는 `fileOpened`; `IncomingFiles`가 받고 `main.dart`가 `openPdf`로 연다).
  같은 intent를 두 번 처리하지 않게 표시를 달아 둔다. 홈은 `homeRouteObserver`(`RouteAware`)로 보기 화면이 닫히면 최근 목록을 다시 읽는다.
- **실기기 시험 요령**: `adb -s <기기>`를 항상 붙이고, 절전 중이면 스크린샷이 까맣다(`input keyevent KEYCODE_WAKEUP`). 다른 앱에서 열기는 `adb shell content query --uri content://media/external/file
  --where "_display_name='x.pdf'"`로 `_id`를 찾아 `am start -a android.intent.action.VIEW -t application/pdf -d content://media/external/file/<id> --grant-read-uri-permission -n art.zoomon.daylightpdf/.MainActivity`로 흉내 낸다.

## 터치·펜 그리기 (`lib/viewer/draw_layer.dart`)

- **입력 규칙**: 손가락 하나는 그린다. 두 번째 손가락이 닿으면 그리던 획을 버리고 **두 손가락 이동·확대**를 뷰어에 맡긴다. 펜(스타일러스)이 처음 보이면(`AnnotationState.noteStylus`)
  `fingerDraws`가 꺼져 펜만 그리고 손가락은 쪽을 옮긴다(도구 줄의 "펜으로만 그리기" 단추로 다시 켤 수 있다). 펜이 그리는 동안·직후 1.2초에 닿는 손가락은 손바닥이라 무시한다.
- **그리기 층은 입력을 가로채지 않는다**: `Listener(translucent)` 아래 `IgnorePointer(CustomPaint)`라서 같은 입력이 아래 뷰어에도 간다(두 손가락 이동·확대, 휠이 그대로 된다).
  `CustomPaint`가 가로채던 때는 뷰어가 터치를 못 받아 두 손가락 확대가 안 됐다(시험 `touch_draw_test`가 잡았다). 그래서 그리는 도구가 켜져 있는 동안 뷰어 쪽은 이렇게 맞춘다:
  `panEnabled: !(drawing && fingerDraws)`(손가락이 그리면 끌기 끔), `interactionDevices: drawing && !fingerDraws ? {touch} : null`(펜 전용이면 손가락만 쪽을 옮김, pdfrx 패치),
  `textSelectionParams.enabled: !drawing`, 메모 아이콘 자리(`_noteHotspots`)는 비운다.
- **메모 아이콘 누르기**는 뷰어의 늦은 누르기 처리(`PdfOverlayInteractionRegion`, 0.3초 늦게 온다) 대신 아이콘 위의 `Listener`가 직접 감지한다(그 자리에서 시작해 10px 안, 0.6초 안에 끝난 누르기만).
  막 놓은 메모의 새 아이콘이 놓으려고 누른 그 누르기를 늦게 받아 메모 창이 다시 열리던 문제 때문이다. `_noteDialogOpen`으로 메모 창이 이미 열려 있으면 또 열지 않는다.
- **펜 굵기**: `AnnotationState.strokeWidths = [1.5, 3, 6]`pt(기본 보통). 미리 보이는 선은 `굵기 × 확대 비율` 픽셀이다. 도구 줄의 점 세 개로 고르고(손글씨·사각형·원에서만 보임), 저장 굵기는 `InkSpec.width`·`ShapeSpec.width`다.
- **손가락용 도구 줄**: `ToolChip(touch: true)`는 높이 48 이상, 색 점·굵기 점도 크다(`isMobilePlatform`일 때). 안내 문구는 터치 문구("눌러", "두 손가락으로 이동·확대"). 좁은 화면에서는 썸네일 사이드바를 처음엔 닫는다(900 미만).
  도구가 많아 한 줄에 안 들어가므로 터치 도구 줄은 가로로 스크롤되고 안내 알약은 그 아래 줄에 둔다(실기기에서 87px 넘침이 나서 고침, `annotation_toolbar_test`가 1280/800/412 너비를 점검한다).

## README 스크린샷과 데모

- 영어 UI, 라이트·다크 1200x720(2배 해상도)로 `integration_test/readme_shots_test.dart`가 보여 주기용 문서(Quarterly Report, 주석 달린 사본, 12쪽 문서)로 화면을 찍는다
  (`flutter test integration_test/readme_shots_test.dart -d macos`, 결과는 시스템 임시 폴더의 `daylight_pdf_readme/`). 화면 녹화·권한이 필요 없다.
- 그 PNG를 `docs/screenshots/raw/`에 복사(파일명의 `_`는 `-`로)하고 `python3 tool/readme/frame.py --split raw/<이름>-light.png raw/<이름>-dark.png -o <이름>.png`로
  다듬는다 (viewer, convert, pages는 split, print는 라이트 한 장). `python3 tool/readme/make_demo_gif.py`가 raw 라이트 캡처들로 `demo.gif`(760px, 약 12초)를 만든다.
- README는 `python3 tool/readme/check_readme.py`로 검사한다 (릴리스 전 `--stage` 없이 전체).

## 화면 구성과 공통 위젯 (`lib/widgets/`)

규약의 Saturn 디자인 언어(카드 24/20, 상태 알약, 간격 4의 배수)를 화면에 드러내는 앱 전용 위젯이다.
`lib/theme/`는 템플릿 공통 파일이라 건드리지 않고, 새 모양은 여기서 만든다.

- `GlassCard`(면 + 1px 테두리, `selected`/`onTap`), `StatusPill`(상태 알약, 라이트에선 글자용 색 변형),
  `DropZone`(점선 끌어놓기 영역: 빈 상태용), `DropArea`(내용이 있는 화면 위의 끌어놓기: 점선 없이 강조만),
  `ToolChip`(아이콘 + 글자 도구 버튼, 좁으면 아이콘만), `PageThumbnail`(쪽 모양에 맞는 썸네일).
- 화면 패턴: 빈 상태는 큰 `DropZone`, 내용이 있으면 `DropArea` + 카드/격자. 도구 줄은 `ToolChip`으로 이름을
  함께 보인다(툴팁은 항상 유지). 도구 이름과 같은 글자가 도구 줄과 목록에 같이 있으면 테스트는 목록 위젯 안으로
  범위를 좁혀 찾는다.
- 화면 확인은 라이트·다크 모두, 1200×720에서 한다.

## 실행 취소와 최근 파일

- **실행 취소(⌘Z / Ctrl+Z, 도구 줄의 "실행 취소")**: `AnnotationState`가 사용자가 한 일마다 한 칸씩 기록한다(여러 줄에 걸친
  형광펜은 한 칸). 새 주석은 PDFium이 그 쪽 목록의 맨 끝에 붙이므로 (쪽, 쪽 안의 번호)로 기억하고, 목록에서 주석을 지우면
  기록의 번호를 당긴다. PDFium 호출은 `AnnotationBackend` 뒤에 있어 `test/annotation_state_test.dart`가 가짜 백엔드로
  기록 로직을 시험한다. 취소해도 저장 파일과 달라지므로 `dirty`는 켜진다.
- **최근 파일**: `RecentFiles`(`lib/home/recent_files.dart`)가 `recent_files` 키에 경로를 저장한다(최신순, 중복 없음, 10개).
  사라진 파일은 읽을 때 걸러 저장소에서도 지운다. 홈은 최근 파일이 있으면 끌어놓기 영역을 한 줄로 줄이고 두 열 격자로
  10개를 한눈에 보여 준다. 경로는 `shortFolder`로 줄여 보이고 전체 경로는 툴팁이다.

## 통합 테스트 요령

- **한 번에 하나의 실행만** 돈다. 두 개를 동시에 돌리면 서로의 앱을 종료시키고 빌드 DB가 잠겨 엉뚱하게 실패한다.
- 화면 좌표를 계산식으로 추정하지 않는다. 쪽 위치는 실제 그려진 화면에서 측정한다(`measurePage`, 순백 바탕 영역).
  창 크기·배치가 바뀌면 추정은 어긋난다.
- 앱을 직접 열어 보기 전에는 `flutter build macos --debug`를 다시 한다 (통합 테스트가 같은 경로의 앱을 테스트용으로 바꾼다).

## 메모 보기·고치기

- 쪽의 메모 아이콘 자리에 투명한 `_NoteHotspot`을 얹는다: 마우스를 올리면 내용이 툴팁으로 뜨고, 누르면 `showNoteDialog`(읽기·고치기·삭제)가
  열린다. 주석 목록의 메모 행을 눌러도 같은 창이 열린다. 메모 위치는 `ReadAnnotation.rect`(PDF 좌표)로 안다.
- **뷰어로 가는 입력을 막지 않는 것이 핵심이다.** `MouseRegion`과 `Tooltip`은 기본값(`opaque: true`)으로 아래 위젯의 입력을
  막아 뷰어가 누르기를 못 받는다. 그래서 올리기는 `MouseRegion(opaque: false)`, 툴팁은 `IgnorePointer` 안에서 직접 띄우고
  (`triggerMode: manual`), 누르기는 `PdfOverlayInteractionRegion`으로 받는다.
- 뷰어는 더블탭과 구분하려고 누른 뒤 약 0.3초 기다린다(프레임 없는 타이머라 테스트에서는 `pump(500ms)`가 필요하다).
- 메모를 고치는 일(`editNote`)은 실행 취소 기록에 넣지 않는다.

## 메모 아이콘 (`assets/annotations/note_icon.svg`)

새 메모는 이 SVG를 **저장하는 PDF 안의 메모 모양(appearance)** 으로 넣는다. 그래서 다른 뷰어(PDFium 계열, macOS PDFKit/미리보기)에서도
같은 아이콘으로 보이고, 주석 종류는 표준 "메모(Text)"라서 다른 뷰어의 메모 동작도 그대로다. 이미 만든 옛 메모는 그대로(뷰어 기본 아이콘).

- **바꾸는 법**: 같은 이름으로 SVG를 교체하고 `flutter test test/svg_appearance_test.dart`로 확인한다(번들 아이콘 시험이 색·위치를 점검).
- **규격**: 정사각형 `viewBox`(예: 100×100, 24×24), 배경 투명. PDF에서는 **24×24pt**로 그려진다. 변환은 `svgToAppearance`.
- **쓸 수 있는 것**: `path`(M L H V C S Q T A Z), `rect`, `circle`, `ellipse`, `line`, `polyline`, `polygon`, `g`, `transform`,
  단색 `fill`/`stroke`, `fill-rule`, `stroke-width/linecap/linejoin`. 선형 그라디언트는 도형으로 잘라 띠(최대 24개)로 그려 보존한다.
- **근사하는 것**: 방사형 그라디언트는 평균색 단색, 투명도(`opacity`)는 흰 바탕과 섞은 단색.
- **무시하는 것**: 글자, `<image>`, `<use>`, 클리핑·마스크·필터, 점선. 이것만으로 된 SVG나 깨진 SVG는 메모가 뷰어 기본 아이콘으로 만들어진다.
- 아이콘의 색은 고정이라 팔레트에서 고른 색은 모양에 반영되지 않는다. 팔레트 색을 따르게 하려면 SVG의 그 부분을 `fill="currentColor"`로 쓴다.
- PDFium `FPDFAnnot_SetAP`의 좌표는 **페이지 기준 절대 좌표**다(영역 기준 상대 좌표는 페이지 원점에 그려진다 — 실험으로 확인).
- 이미지(PNG)를 쓰려면 스탬프 주석(`FPDFAnnot_AppendObject`는 스탬프·잉크만 지원)이 되어 다른 뷰어에서 메모 동작을 잃으므로 쓰지 않았다.

## 메모 도구 동작 (실제 앱에서 확인한 것)

- 메모 도구가 켜져 있으면 그리기 입력 층(`DrawLayer`)이 쪽을 덮어 **메모 아이콘에 마우스를 올려도 툴팁이 안 뜨고** 눌러도 읽기 창이 안 열린다.
  그래서 메모를 하나 놓으면 도구가 **저절로 꺼지고**, 도구가 켜진 채 **기존 메모 아이콘을 누르면** 새 메모 대신 그 메모를 연다
  (`noteAt`으로 PDF 좌표가 어느 메모 아이콘 안인지 찾는다). 입력창을 취소하면 도구는 켜진 채 남는다.
- "내용이 안 보인다"는 보고는 실행 파일이 오래된 게 아니라 이 상태(도구가 켜진 채)였다. 오래된 실행 파일인지 의심되면
  `ps -axo pid,lstart,command`로 시작 시각을, 번들 파일의 수정 시각과 마지막 커밋 시각을 비교한다.

## PDF 링크 (`lib/viewer/link_handler.dart`)

- pdfrx `linkHandlerParams`로 켠다: 링크 위에서 손가락 커서와 옅은 파란 강조, 누르면 `handlePdfLink`. 내부 링크(쪽/목적지)는 `controller.goToDest`,
  주소 링크는 확인 창(`confirmOpenLink`) 뒤 `launchUrl`(기본 브라우저). `http`/`https`/`mailto`만 열고 나머지(`file:` 등)는 안내만 한다.
  글자로만 적힌 웹 주소도 pdfrx가 링크로 찾는다(`enableAutoLinkDetection`).
- **그리는 도구가 켜져 있으면 `linkHandlerParams`를 null로 한다.** 그리기 층이 입력을 아래 뷰어로도 흘려보내므로, 끄지 않으면 그리다가 링크가 눌린다.
  링크 입력은 pdfrx의 `PdfOverlayInteractionRegion`/`MouseRegion(opaque: false)`이라 글자 선택·끌기·메모 아이콘 누르기를 막지 않는다.
- 시험: `test/link_handler_test.dart`(동작·확인 창), `integration_test/link_test.dart`(실제 PDF의 링크 읽기·커서·이동; 이 Windows 환경에서는 `printing` 플러그인 C++ 빌드가 코드 페이지 경고로 실패해 못 돌렸다).

## 파일 연결(기본 앱 등록) — `lib/home/open_files.dart`

- 운영체제에 등록하는 형식: PDF(보기 화면), PDF 호환 `.ai`·SVG·이미지(PNG/JPG/BMP/GIF/WebP/TIFF; 변환 화면). 홈에 끌어놓을 때와 같은 갈래(`openFiles`).
  목록은 네 곳을 같게 둔다: `isOpenableFile`, `installer/windows/app.iss`의 `[Registry]`, `macos/Runner/Info.plist`의 `CFBundleDocumentTypes`,
  `release.yml`이 만드는 Linux `.desktop`의 `MimeType`.
- **앱이 스스로 기본 앱이 되지는 않는다** — 후보로만 등록하고 사용자가 고른다. Windows 10+는 설치 파일이 기본값을 바꾸지 못한다(설정 > 앱 > 기본 앱에 이름이 뜬다).
  macOS는 Finder "다음으로 열기 > 모두 변경"(PDF는 `LSHandlerRank` Default, 나머지 Alternate). Linux는 `install.sh --default-pdf`만 `xdg-mime`으로 PDF 기본 앱을 바꾼다.
- **macOS에서 기본 앱을 코드로 바꾸는 API(`NSWorkspace.setDefaultApplication`)는 쓰지 않는다**: 같은 기능을 넣던 다른 앱의 릴리스 빌드가 Swift 시그니처 문제로 두 번 깨졌다.
- 파일 받기: Windows·Linux는 새 프로세스의 명령줄 인자(`filesFromArguments`, Linux는 `Exec ... %F`). macOS는 인자로 주지 않고 `application(_:open:)`으로 주므로
  `AppDelegate.swift`의 `IncomingFilesBridge`(FlutterAppLifecycleDelegate `handleOpenURLs:`)가 채널 `art.zoomon.daylightpdf/incoming`으로 넘긴다
  (Dart가 묻기 전에 온 파일은 `initialFiles`, 그 뒤는 `filesOpened`). Android는 PDF만, 그대로(`initialFile`/`fileOpened`).
- **설정의 "기본 앱" 구역**(`lib/platform/default_app_section.dart`, 외형 다음, 데스크톱만): Windows는 "Windows 설정 열기"(`ms-settings:defaultapps?registeredAppMachine|User=`,
  `reg query`로 설치 프로그램이 HKLM·HKCU 중 어디에 등록했는지 본다. 없으면 "설치 프로그램으로 설치하세요")와 4단계 안내, 눌러서 복사하는 형식 칩(보기용 `.pdf` / 변환용 10개).
  설정 앱 페이지 맨 위 "기본값 설정"은 이미지까지 모두 바꾸므로 PDF는 형식별로 고르라고 안내한다. macOS·Linux는 고르는 방법 한 문단. 시험: `test/default_app_section_test.dart`.
  실제 Windows 앱에서 화면·복사·미등록 알림을 확인했다. 설정 앱 문구("기본값 설정", 파일 형식 검색 칸)는 설치 후 실제 화면과 맞는지 아직 못 봤다.
- 시험: `test/open_files_test.dart`, `test/incoming_files_test.dart`. Windows 릴리스 빌드에 PNG 인자를 넘겨 변환 화면이 뜨는 것을 확인했다.
  **못 시험한 것**: macOS 빌드·Finder 열기(이 Windows에서 Swift를 컴파일하지 못함 — 태그 전에 release 워크플로를 수동 실행해 macOS 빌드부터 확인), Inno Setup 컴파일과 설치 후 연결, Linux.

## 글꼴을 넣지 않은 한글 PDF (`third_party/pdfrx_engine/`, `lib/platform/pdf_fallback_fonts.dart`)

- 증상: 굴림·바탕 등을 이름만 가리키는 PDF(ERP·한글 문서 도구가 만든 주문서 등, `/BaseFont /±¼¸²` + `UniKS-UCS2-H`)에서 한글이 통째로 비고 글자 추출도 안 됐다.
- 원인: PDFium이 시스템 글꼴 대체 콜백에 글꼴 이름을 **PDF의 코드 페이지 바이트(CP949)** 로 넘기는데, pdfrx_engine 0.6.1이 이를 엄격한 UTF-8로 풀다 예외가 나
  요청이 조용히 사라졌다(글꼴 요청 기록도 안 남음). 그래서 `PdfFontManager`·missing-font 이벤트로는 고칠 수 없었다.
- 고침: pdfrx_engine 사본(`DAYLIGHT_PATCH.md`)이 이름을 UTF-8→Latin-1 순으로 풀고, `pdfrxSetCharsetFallbackFont(charset: 129)`로 한글 요청 중 못 찾은 것을 대체 글꼴로
  내준다. 앱은 시작할 때 `installPdfFallbackFonts()`로 운영체제의 기본 한글 글꼴(Windows 맑은 고딕, macOS Apple SD Gothic Neo, Linux Noto CJK/나눔고딕, Android Noto CJK)만 쓴다. 한글 글꼴이 없는 시스템이면 대체하지 않는다(사용자도 한글을 못 읽는다).
  일본어·중국어 글꼴(charset 128/134/136)도 같은 원리로 같은 이유로 빠지지만 아직 대체 글꼴을 정하지 않았다.
- 시험: `integration_test/korean_font_test.dart`(굴림 이름 PDF를 `raw_pdf.dart`의 `unembeddedKoreanPdf`로 만들어 글자 추출·렌더링 확인; 대체 글꼴을 빼면 실패). Windows에서만 돌렸다. macOS·Linux·Android 경로는 못 시험했다.
