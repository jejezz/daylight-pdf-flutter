import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'annotation_state.dart';

typedef TextBoxInput = ({String text, double size, int color});

/// 글자 색: 검정이 기본이다 (주석 팔레트의 첫 색인 노랑은 글자로 읽히지 않는다).
final textBoxColors = <int>[0xFF000000, ...AnnotationState.palette.skip(1)];

const textBoxSizes = <double>[9, 11, 14, 18, 24, 36];

/// 넣을 글자와 크기·색을 묻는다. 취소하거나 비우면 null. [missing]이 돌려주는 문자가 있으면 알리고 추가를 막는다.
Future<TextBoxInput?> showTextBoxDialog(BuildContext context, {required String Function(String text) missing}) =>
    showDialog<TextBoxInput>(context: context, builder: (_) => _TextBoxDialog(missing));

class _TextBoxDialog extends StatefulWidget {
  const _TextBoxDialog(this.missing);

  final String Function(String text) missing;

  @override
  State<_TextBoxDialog> createState() => _TextBoxDialogState();
}

class _TextBoxDialogState extends State<_TextBoxDialog> {
  final _text = TextEditingController();
  double _size = 14;
  int _color = textBoxColors.first;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(l10n.editTextTitle),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListenableBuilder(
              listenable: _text,
              builder: (context, _) {
                final missing = widget.missing(_text.text);
                return TextField(
                  controller: _text,
                  autofocus: true,
                  minLines: 3,
                  maxLines: 8,
                  decoration: InputDecoration(
                    hintText: l10n.editTextHint,
                    errorText: missing.isEmpty ? null : l10n.editMissingGlyphs(missing),
                    errorMaxLines: 2,
                  ),
                );
              },
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Text(l10n.editTextSize),
                const SizedBox(width: AppSpacing.sm),
                DropdownButton<double>(
                  value: _size,
                  items: [for (final s in textBoxSizes) DropdownMenuItem(value: s, child: Text('${s.toInt()}'))],
                  onChanged: (v) => setState(() => _size = v ?? _size),
                ),
                const Spacer(),
                for (final c in textBoxColors)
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
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonCancel)),
        ListenableBuilder(
          listenable: _text,
          builder: (context, _) => FilledButton(
            onPressed: _text.text.trim().isEmpty || widget.missing(_text.text).isNotEmpty
                ? null
                : () => Navigator.pop(context, (text: _text.text.trimRight(), size: _size, color: _color)),
            child: Text(l10n.annotNoteAdd),
          ),
        ),
      ],
    );
  }
}
