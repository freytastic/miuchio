import 'package:flutter/material.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

import 'album_copy.dart';
import 'safety_copy.dart';

// What you can do with a photo: your own or any as the owner you can delete,
// otherwise you can ask the owner, their own photos included
enum PhotoAction { delete, ask, none }

// The peek's glass tray: one flat card, no clip, blur or shadow, so it costs
// what the old dock did on the fill-bound phones

class PeekDock extends StatelessWidget {
  final PhotoAction action;
  final VoidCallback onOpen;
  final VoidCallback onDetails;
  final VoidCallback onDelete;
  final VoidCallback onAsk;

  const PeekDock({
    super.key,
    required this.action,
    required this.onOpen,
    required this.onDetails,
    required this.onDelete,
    required this.onAsk,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(
        color: Warm.glassFill,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Warm.glassHairline),
      ),
      child: Row(
        children: [
          _TrayAction(
            key: const Key('photo-peek-open'),
            label: AlbumCopy.open,
            icon: Icons.arrow_outward_rounded,
            onTap: onOpen,
          ),
          const _TrayDivider(),
          _TrayAction(
            key: const Key('photo-peek-details'),
            label: AlbumCopy.details,
            icon: Icons.info_outline_rounded,
            onTap: onDetails,
          ),
          if (action == PhotoAction.delete) ...[
            const _TrayDivider(),
            _TrayAction(
              key: const Key('photo-peek-delete'),
              label: AlbumCopy.delete,
              icon: Icons.delete_outline_rounded,
              color: Warm.warnGlassSoft,
              onTap: onDelete,
            ),
          ],
          if (action == PhotoAction.ask) ...[
            const _TrayDivider(),
            _TrayAction(
              key: const Key('photo-peek-ask'),
              label: SafetyCopy.askOwner,
              icon: Icons.flag_outlined,
              onTap: onAsk,
            ),
          ],
        ],
      ),
    );
  }
}

const _trayInk = Color(0xE0FFFFFF);
const _trayLine = Color(0x1FFFFFFF);

class _TrayAction extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _TrayAction({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.color = _trayInk,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: PressableScale(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 13, 4, 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 21, color: color),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TrayDivider extends StatelessWidget {
  const _TrayDivider();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 1,
      height: 41,
      child: ColoredBox(color: _trayLine),
    );
  }
}

class PeekRoundButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool quiet;
  final VoidCallback onTap;

  const PeekRoundButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.quiet = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: PressableScale(
        onTap: onTap,
        child: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: quiet ? const Color(0x14FFFFFF) : Warm.glassFill,
            shape: BoxShape.circle,
            border: Border.all(color: Warm.glassHairline),
          ),
          child: Icon(icon,
              size: 21,
              color: quiet ? const Color(0x9EFFFFFF) : const Color(0xD9FFFFFF)),
        ),
      ),
    );
  }
}
