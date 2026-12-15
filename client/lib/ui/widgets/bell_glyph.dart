import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class BellGlyph extends StatelessWidget {
  final double size;
  final Color color;

  const BellGlyph({super.key, required this.size, required this.color});

  static const _svg = '<svg viewBox="0 0 24 24" fill="none" stroke="#000" '
      'stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">'
      '<path d="M6.2 16.6V11a5.8 5.8 0 0 1 11.6 0v5.6l1.6 1.6H4.6z"/>'
      '<path d="M10.1 20.6a2 2 0 0 0 3.8 0"/>'
      '<path d="M12 3.4v1.8"/></svg>';

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        _svg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
}
