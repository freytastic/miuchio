import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/e2ee/backup_crypto.dart';
import 'package:miuchio/e2ee/handle.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/caret_blink.dart';

const int _groups = kRecoveryCodeChars ~/ kRecoveryCodeGroup;

// The typed code, one slot per character, with a cursor that can be moved to
// any group to fix it
class CodeEntry extends ChangeNotifier {
  final List<String> _chars = List.filled(kRecoveryCodeChars, '');
  int _cursor = 0;

  int get cursor => _cursor;
  int get groupsDone => [
        for (var g = 0; g < _groups; g++)
          if (_group(g).every((c) => c.isNotEmpty)) g
      ].length;
  bool get full => _chars.every((c) => c.isNotEmpty);
  String get text => _chars.join();

  List<String> _group(int g) =>
      _chars.sublist(g * kRecoveryCodeGroup, (g + 1) * kRecoveryCodeGroup);
  List<String> group(int g) => _group(g);

  // The first character codes never use, after writing everything else
  String? write(String input) {
    String? refused;
    for (final rune in input.runes) {
      final c = _fold(rune);
      if (c == null) {
        refused ??= String.fromCharCode(rune).toUpperCase();
      } else if (c.isNotEmpty && _cursor < kRecoveryCodeChars) {
        _chars[_cursor++] = c;
      }
    }
    notifyListeners();
    return refused;
  }

  void erase() {
    if (_cursor >= kRecoveryCodeChars || _chars[_cursor].isEmpty) {
      if (_cursor == 0) return;
      _cursor--;
    }
    _chars[_cursor] = '';
    notifyListeners();
  }

  void fill(String canonical) {
    for (var i = 0; i < kRecoveryCodeChars; i++) {
      _chars[i] = canonical[i];
    }
    _cursor = kRecoveryCodeChars;
    notifyListeners();
  }

  void moveTo(int group) {
    _cursor = group * kRecoveryCodeGroup;
    notifyListeners();
  }

  void clear() {
    _chars.fillRange(0, kRecoveryCodeChars, '');
    _cursor = 0;
    notifyListeners();
  }

  // Empty for separators, null for anything codes never use
  static String? _fold(int rune) {
    if (rune == 0x20 ||
        rune == 0x2D ||
        rune == 0x200B ||
        rune == 0x09 ||
        rune == 0x0A ||
        rune == 0x0D) {
      return '';
    }
    var c = rune;
    if (c >= 0x61 && c <= 0x7A) c -= 0x20;
    if (c == 0x49 || c == 0x4C) c = 0x31;
    if (c == 0x4F) c = 0x30;
    final ch = String.fromCharCode(c);
    return kCrockfordAlphabet.contains(ch) ? ch : null;
  }
}

// Thirteen groups laid out like the card. A hidden field takes the keyboard
// and holds one invisible character, so a backspace on an empty slot still
// arrives as an edit on every platform
class CodeEntryField extends StatefulWidget {
  final CodeEntry entry;
  final FocusNode focus;
  final bool problem;
  final ValueChanged<String> onRefused;
  final VoidCallback onSubmit;

  const CodeEntryField({
    super.key,
    required this.entry,
    required this.focus,
    required this.problem,
    required this.onRefused,
    required this.onSubmit,
  });

  @override
  State<CodeEntryField> createState() => _CodeEntryFieldState();
}

class _CodeEntryFieldState extends State<CodeEntryField> {
  static const String _keep = '​';
  static const _rest = TextEditingValue(
      text: _keep, selection: TextSelection.collapsed(offset: 1));

  final _field = TextEditingController.fromValue(_rest);

  @override
  void initState() {
    super.initState();
    widget.focus.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.focus.removeListener(_refresh);
    _field.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  void _changed(String value) {
    if (value.isEmpty) {
      widget.entry.erase();
    } else {
      final refused = widget.entry.write(value);
      if (refused != null) widget.onRefused(refused);
    }
    _field.value = _rest;
  }

  void _tapGroup(int g) {
    widget.entry.moveTo(g);
    widget.focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Groups take the taps, the field only takes the keyboard
        Positioned.fill(
          child: IgnorePointer(
            child: TextField(
              controller: _field,
              focusNode: widget.focus,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              enableInteractiveSelection: false,
              showCursor: false,
              keyboardType: TextInputType.visiblePassword,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              inputFormatters: [
                FilteringTextInputFormatter.singleLineFormatter
              ],
              style: const TextStyle(color: Colors.transparent, height: 0.01),
              decoration: const InputDecoration(
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                isCollapsed: true,
              ),
              onChanged: _changed,
              onSubmitted: (_) => widget.onSubmit(),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Warm.stoneTop,
            borderRadius: BorderRadius.circular(20),
            boxShadow: Warm.stoneShadow,
          ),
          child: ListenableBuilder(
            listenable: widget.entry,
            builder: (context, _) => _grid(),
          ),
        ),
      ],
    );
  }

  Widget _grid() {
    final entry = widget.entry;
    final focused = widget.focus.hasFocus;
    final active = entry.cursor < kRecoveryCodeChars
        ? entry.cursor ~/ kRecoveryCodeGroup
        : -1;
    Widget cell(int g) => _Group(
          number: g + 1,
          chars: entry.group(g),
          caret:
              focused && g == active ? entry.cursor % kRecoveryCodeGroup : null,
          problem: widget.problem,
          onTap: () => _tapGroup(g),
        );
    return Column(
      children: [
        for (var r = 0; r < _groups; r += 3)
          Padding(
            padding: EdgeInsets.only(top: r == 0 ? 0 : 8),
            child: Row(
              children: [
                for (var g = r; g < r + 3; g++) ...[
                  if (g > r) const SizedBox(width: 8),
                  Expanded(child: g < _groups ? cell(g) : const SizedBox()),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  final int number;
  final List<String> chars;
  // Slot holding the caret, null when this group isn't being typed in
  final int? caret;
  final bool problem;
  final VoidCallback onTap;

  const _Group({
    required this.number,
    required this.chars,
    required this.caret,
    required this.problem,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final active = caret != null;
    final done = chars.every((c) => c.isNotEmpty);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: Warm.quick,
        curve: Warm.easeOut,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: active ? Warm.groundLift : Warm.codeChip,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            width: active ? 1.5 : 1,
            color: active
                ? Warm.ink
                : problem
                    ? Warm.warn.withValues(alpha: 0.35)
                    : const Color(0x001C1917),
          ),
        ),
        child: Stack(
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(number.toString().padLeft(2, '0'),
                    style: Warm.codeNumber.copyWith(fontSize: 9)),
                Row(
                  children: [
                    for (var i = 0; i < chars.length; i++)
                      _Slot(char: chars[i], caret: caret == i),
                  ],
                ),
              ],
            ),
            if (done && !active)
              const Positioned(
                top: 8,
                right: 0,
                child: SizedBox(
                  width: 5,
                  height: 5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: Warm.inkSoft, shape: BoxShape.circle),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Slot extends StatelessWidget {
  final String char;
  final bool caret;

  const _Slot({required this.char, required this.caret});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 17,
      height: 22,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (char.isNotEmpty)
            Text(char, style: Warm.codeInput)
          else
            const Positioned(
              left: 3,
              right: 3,
              bottom: 3,
              child: SizedBox(
                height: 1.5,
                child: ColoredBox(color: Warm.inkGhost),
              ),
            ),
          if (caret) const Positioned(left: 1, child: _Caret()),
        ],
      ),
    );
  }
}

class _Caret extends StatefulWidget {
  const _Caret();

  @override
  State<_Caret> createState() => _CaretState();
}

class _CaretState extends State<_Caret> {
  final CaretBlink _blink = CaretBlink(const Duration(milliseconds: 1100));

  @override
  void dispose() {
    _blink.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _blink,
      builder: (context, on, child) =>
          Opacity(opacity: on ? 1 : 0, child: child),
      child: const SizedBox(
        width: 1.5,
        height: 16,
        child: ColoredBox(color: Warm.ink),
      ),
    );
  }
}
