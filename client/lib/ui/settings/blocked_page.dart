import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:miuchio/data/api/safety_api.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/ui/album/photo_sheets.dart';
import 'package:miuchio/ui/album/safety_copy.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/panel.dart';
import 'package:provider/provider.dart';

import 'prefs_page.dart';

// The server knows only that a block exists, so names come from this phone
// and a reinstall shows each one as an unknown person
class BlockedPage extends StatefulWidget {
  const BlockedPage({super.key});

  @override
  State<BlockedPage> createState() => _BlockedPageState();
}

class _BlockedPageState extends State<BlockedPage> {
  List<BlockRecord>? _blocks;
  bool _failed = false;
  final Set<String> _leaving = {};

  @override
  void initState() {
    super.initState();
    _blocks =
        context.read<SafetyApi>().heldBlocks(context.read<AppState>().userId);
    _load();
  }

  Future<void> _load() async {
    final user = context.read<AppState>().userId;
    try {
      final blocks = await context.read<SafetyApi>().blocks(user);
      if (mounted) setState(() => _blocks = blocks);
    } catch (_) {
      if (mounted) setState(() => _failed = _blocks == null);
    }
  }

  Future<void> _ask(BlockRecord b, String? name, String since) async {
    final ok = await showPanel<bool>(
      context,
      (context) => PanelBody(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 18),
            child: PrefsBadge(name: name, size: 68),
          ),
          Text(SafetyCopy.unblockAsk(name),
              textAlign: TextAlign.center, style: Warm.axTitle),
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(SafetyCopy.unblockBody(name == null ? since : null),
                  textAlign: TextAlign.center, style: Warm.axCopy),
            ),
          ),
          PanelActions(
            quiet: SafetyCopy.gateCancel,
            onQuiet: () => Navigator.of(context).pop(false),
            main: SafetyCopy.unblock,
            mainKey: const Key('unblock-confirm'),
            onMain: () => Navigator.of(context).pop(true),
          ),
        ]),
      ),
    );
    if (ok == true && mounted) await _unblock(b, name);
  }

  Future<void> _unblock(BlockRecord b, String? name) async {
    final api = context.read<SafetyApi>();
    final store = context.read<SafetyStore>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _leaving.add(b.id));
    try {
      await api.unblock(b.id);
      await store.forgetBlock(b.id);
      messenger.showSnackBar(SnackBar(
        content: Text(SafetyCopy.unblocked(name)),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ));
    } catch (_) {
      if (mounted) setState(() => _leaving.remove(b.id));
      messenger.showSnackBar(const SnackBar(
        content: Text(SafetyCopy.unblockFailed),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SafetyStore>();
    final blocks = _blocks;
    final left = blocks?.where((b) => !_leaving.contains(b.id)).toList();
    String? name(BlockRecord b) {
      final n = store.blockedName(b.id);
      return n == null || n.isEmpty ? null : n;
    }

    return PrefsPage(
      title: SafetyCopy.blockedTitle,
      children: [
        if (_failed)
          const PrefsLead(SafetyCopy.blockedLoadFailed)
        else if (left != null && left.isEmpty)
          const _NoneBlocked()
        else if (blocks != null) ...[
          const PrefsLead(SafetyCopy.blockedSubtitle),
          Padding(
            padding: const EdgeInsets.only(top: 36, bottom: 9),
            child: Row(children: [
              Text(SafetyCopy.blockedCount(left!.length),
                  style: Warm.prefsCount),
              const SizedBox(width: 13),
              const Expanded(child: Divider(height: 1, color: Warm.prefsRule)),
            ]),
          ),
          for (final b in blocks)
            _BlockRow(
              key: ValueKey(b.id),
              name: name(b),
              since: formatPhotoDay(b.createdAt),
              gone: _leaving.contains(b.id),
              onUnblock: () => _ask(b, name(b), formatPhotoDay(b.createdAt)),
            ),
          if (left.any((b) => name(b) == null))
            const Padding(
              padding: EdgeInsets.only(top: 30),
              child: PrefsMore(
                  title: SafetyCopy.nameMissing,
                  body: SafetyCopy.nameMissingBody),
            ),
        ],
      ],
    );
  }
}

class _BlockRow extends StatelessWidget {
  final String? name;
  final String since;
  final bool gone;
  final VoidCallback onUnblock;

  const _BlockRow({
    super.key,
    required this.name,
    required this.since,
    required this.gone,
    required this.onUnblock,
  });

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final fold = still ? Duration.zero : const Duration(milliseconds: 220);
    final row = SizedBox(
      height: 78,
      child: Row(children: [
        PrefsBadge(name: name),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name ?? SafetyCopy.unknownPerson,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Warm.prefsName),
              const SizedBox(height: 4),
              Text(SafetyCopy.blockedOn(since), style: Warm.prefsSince),
            ],
          ),
        ),
        const SizedBox(width: 12),
        PanelTap(
          label: SafetyCopy.unblockLabel(name, since),
          onTap: gone ? null : onUnblock,
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAE4DA),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(SafetyCopy.unblock, style: Warm.prefsUnblock),
              ),
            ),
          ),
        ),
      ]),
    );
    return AnimatedSize(
      duration: fold,
      curve: Curves.ease,
      alignment: Alignment.topCenter,
      child: AnimatedOpacity(
        duration: fold,
        opacity: gone ? 0 : 1,
        child: gone ? const SizedBox(width: double.infinity) : row,
      ),
    );
  }
}

class _NoneBlocked extends StatelessWidget {
  const _NoneBlocked();

  static const _plane = '<svg viewBox="0 0 150 112" fill="none">'
      '<path d="M8 89c40 19 65-31 39-27-18 3-4 45 51 5" stroke="#bd9f80" '
      'stroke-dasharray="3 5" stroke-width="1.8" stroke-linecap="round"/>'
      '<path d="M28 35 135 12 91 85 72 57 28 35Z" fill="#e8c9a3"/>'
      '<path d="m28 35 107-23-71 37Z" fill="#f6e5cd" stroke="#d4ba99" '
      'stroke-linejoin="round"/>'
      '<path d="m64 49 71-37-62 45-5 21Z" fill="#b38e6a"/>'
      '<path d="m73 57-5 21 14-10Z" fill="#ca9e71"/>'
      '<path d="m73 57 62-45-44 73Z" fill="#fffdf7" stroke="#d4ba99" '
      'stroke-linejoin="round"/></svg>';

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(top: (h * 0.15).clamp(80, 148)),
      child: Column(children: [
        SvgPicture.string(_plane, width: 138, height: 138 * 112 / 150),
        const SizedBox(height: 16),
        Text(SafetyCopy.noneBlocked,
            textAlign: TextAlign.center, style: Warm.prefsH2),
        const SizedBox(height: 7),
        Text(SafetyCopy.blockedEmpty,
            textAlign: TextAlign.center, style: Warm.prefsLead),
      ]),
    );
  }
}
