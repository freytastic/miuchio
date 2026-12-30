import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class HeartGlyph extends StatelessWidget {
  final bool filled;
  final double size;
  final Color color;

  const HeartGlyph(
      {super.key,
      this.filled = false,
      required this.size,
      required this.color});

  static String _svg(String fill) =>
      '<svg viewBox="0 0 24 24" fill="$fill" stroke="#000" '
      'stroke-width="1.65" stroke-linejoin="round">'
      '<path d="M12 20.1C10.1 18.8 3 14 3 8.6c0-3 2.1-5 4.8-5 1.9 0 3.4 1 '
      '4.2 2.4.8-1.4 2.3-2.4 4.2-2.4 2.7 0 4.8 2 4.8 5 0 5.4-7.1 10.2-9 '
      '11.5Z"/></svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        _svg(filled ? '#000' : 'none'),
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
}

class NotesGlyph extends StatelessWidget {
  final double size;
  final Color color;

  const NotesGlyph({super.key, required this.size, required this.color});

  static const _svg = '<svg viewBox="0 0 24 24" fill="none" stroke="#000" '
      'stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">'
      '<path d="M7.5 3.5h9a3 3 0 0 1 3 3v8.2c0 .8-.3 1.5-.9 2.1l-2.8 2.8c-.6'
      '.6-1.3.9-2.1.9H7.5a3 3 0 0 1-3-3v-11a3 3 0 0 1 3-3Z"/>'
      '<path d="M19 15h-2.6a2.4 2.4 0 0 0-2.4 2.4V20M8 8.5h8M8 12h5.5"/></svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        _svg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
}
