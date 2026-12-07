import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../engine/editing/stamp.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'annotation_state.dart';
import 'font_choice.dart';

typedef TextInput = ({String text, double size, int color, FontChoice font, Uint8List fontBytes});

/// 글자 색: 검정이 기본이다 (주석 팔레트의 첫 색인 노랑은 글자로 읽히지 않는다).
final textBoxColors = <int>[0xFF000000, ...AnnotationState.palette.skip(1)];

const textBoxSizes = <double>[9, 11, 14, 18, 24, 36];

/// 글자·크기·색·글꼴을 묻는 창. 새 글자 상자([multiline])와 기존 줄 고치기에 함께 쓴다.
/// 고른 글꼴에 없는 문자가 있으면 알리고 [확인]을 막는다. 취소하거나 비우면 null.
Future<TextInput?> showTextDialog(
  BuildContext context, {
  required String title,
  required String actionLabel,
  required FontPlan fonts,
  String initialText = '',
  double initialSize = 14,
  int? initialColor,
  bool multiline = true,
  String? note,
}) => showDialog<TextInput>(
  context: context,
  builder: (_) => _TextDialog(
    title: title,
    actionLabel: actionLabel,
    fonts: fonts,
    initialText: initialText,
    initialSize: initialSize,
    initialColor: initialColor,
    multiline: multiline,
    note: note,
  ),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.actionLabel,
    required this.fonts,
    required this.initialText,
    required this.initialSize,
    required this.initialColor,
    required this.multiline,
    required this.note,
  });

  final String title;
  final String actionLabel;
  final FontPlan fonts;
  final String initialText;
  final double initialSize;
  final int? initialColor;
  final bool multiline;
  final String? note;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initialText);
  late double _size = (widget.initialSize * 2).round() / 2;
  late int _color = widget.initialColor ?? textBoxColors.first;
  late FontChoice _font = widget.fonts.initial;

  /// 고른 글꼴의 바이트와 빠질 문자 검사. 읽는 중이면 null.
  ({Uint8List bytes, String Function(String) missing})? _loaded;
  bool _fontFailed = false;

  @override
  void initState() {
    super.initState();
    _load(_font);
  }

  Future<void> _load(FontChoice font) async {
    setState(() {
      _loaded = null;
      _fontFailed = false;
    });
    try {
      final bytes = await font.bytes;
      // 새 글자 상자는 Latin-1을 대체 글꼴로 그리지만, 줄 고치기는 고른 글꼴만 쓴다.
      final missing = missingCharacters(bytes, latinFallback: widget.multiline);
      if (mounted && font == _font) setState(() => _loaded = (bytes: bytes, missing: missing));
    } on Object {
      if (mounted && font == _font) setState(() => _fontFailed = true);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final sizes = {...textBoxSizes, _size}.toList()..sort();
    final fonts = widget.fonts;
    final original = fonts.original;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListenableBuilder(
              listenable: _text,
              builder: (context, _) {
                final missing = _loaded?.missing(_text.text) ?? '';
                return TextField(
                  key: const ValueKey('textDialogField'),
                  controller: _text,
                  autofocus: true,
                  minLines: widget.multiline ? 3 : 1,
                  maxLines: widget.multiline ? 8 : 1,
                  decoration: InputDecoration(
                    hintText: l10n.editTextHint,
                    errorText: missing.isEmpty ? null : l10n.editMissingGlyphs(missing),
                    errorMaxLines: 2,
                  ),
                );
              },
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownMenu<FontChoice>(
              key: const ValueKey('fontMenu'),
              width: 480,
              menuHeight: 320,
              label: Text(l10n.editFont),
              initialSelection: _font,
              enableFilter: true,
              requestFocusOnTap: true,
              dropdownMenuEntries: [for (final f in fonts.choices) DropdownMenuEntry(value: f, label: f.label)],
              onSelected: (font) {
                if (font == null || font == _font) return;
                _font = font;
                _load(font);
              },
            ),
            if (original != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                fonts.originalFound
                    ? l10n.editFontOriginal(original)
                    : l10n.editFontNotInstalled(original, fonts.initial.label),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: fonts.originalFound ? scheme.onSurfaceVariant : scheme.error),
              ),
            ],
            if (_fontFailed) Text(l10n.editFontFailed, style: TextStyle(color: scheme.error)),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Text(l10n.editTextSize),
                const SizedBox(width: AppSpacing.sm),
                DropdownButton<double>(
                  value: _size,
                  items: [
                    for (final s in sizes)
                      DropdownMenuItem(value: s, child: Text(s == s.roundToDouble() ? '${s.toInt()}' : '$s')),
                  ],
                  onChanged: (v) => setState(() => _size = v ?? _size),
                ),
                const Spacer(),
                for (final c in {...textBoxColors, _color})
                  InkResponse(
                    key: ValueKey('textColor$c'),
                    onTap: () => setState(() => _color = c),
                    radius: 16,
                    child: Container(
                      width: 20,
                      height: 20,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(color: _color == c ? scheme.primary : scheme.outlineVariant, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            if (widget.note != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(widget.note!, style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) {
            final loaded = _loaded;
            final ok = loaded != null && _text.text.trim().isNotEmpty && loaded.missing(_text.text).isEmpty;
            return FilledButton(
              onPressed: ok
                  ? () => Navigator.pop(context, (
                      text: widget.multiline ? _text.text.trimRight() : _text.text.trim(),
                      size: _size,
                      color: _color,
                      font: _font,
                      fontBytes: loaded.bytes,
                    ))
                  : null,
              child: Text(widget.actionLabel),
            );
          },
        ),
      ],
    );
  }
}
