import 'package:flutter/material.dart';
import 'package:miuchio/data/api/user_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/data/storage/media_catalog.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/shelf/still_print.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/panel.dart';
import 'package:miuchio/ui/widgets/upload_copy.dart';
import 'package:provider/provider.dart';

import 'settings_copy.dart';
import 'storage_tally.dart';
import 'settings_page.dart';

// One soil ramp, lightest last, so the bar reads without a legend
const _ramp = [
  Color(0xFF56392A),
  Color(0xFFA5684B),
  Color(0xFFCE986A),
  Color(0xFFCFB599),
  Color(0xFFAC9B89),
  Color(0xFF987D61),
];

class StoragePage extends StatefulWidget {
  const StoragePage({super.key});

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  ({int thumbs, int full})? _usage;
  ({int used, int quota})? _account;
  bool _clearing = false;
  List<_Share> _split = const [];
  String? _picked;

  MediaCacheManager? get _cache {
    try {
      return context.read<MediaCacheManager>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    final tally = StorageTally.instance;
    _account = tally.cachedAccount(state.userId);
    _split = _rows(tally.cachedSplit(state.userId, state.albums));
    _load();
    _refresh();
  }

  List<_Share> _rows(List<AlbumUse> split) => [
        for (final a in split)
          _Share(
              id: a.album.id, photos: a.photos, bytes: a.bytes, album: a.album)
      ];

  Future<void> _refresh() async {
    final state = context.read<AppState>();
    final tally = StorageTally.instance;
    MediaCatalog? catalog;
    try {
      catalog = context.read<MediaCatalog>();
    } catch (_) {}
    final user = state.userId;
    if (catalog != null) {
      final split = await tally.split(user, state.albums, catalog);
      if (!mounted) return;
      setState(() => _split = _rows(split));
    }
    final known = _split.fold<int>(0, (n, a) => n + a.bytes);
    final account = await tally.account(user, known, UserService());
    if (mounted) setState(() => _account = account);
  }

  Future<void> _load() async {
    final usage = await _cache?.usage();
    if (mounted) setState(() => _usage = usage);
  }

  // Thumbnails stay so the shelf and albums open offline, only full photos go
  Future<void> _clear(int full) async {
    final cache = _cache;
    if (cache == null || _clearing) return;
    final ok = await showPanel<bool>(
      context,
      (context) => PanelBody(
        child: Column(children: [
          Text(SettingsCopy.freeUpAsk(formatBytes(full)),
              textAlign: TextAlign.center, style: Warm.axTitle),
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(SettingsCopy.freeUpBody,
                textAlign: TextAlign.center, style: Warm.axCopy),
          ),
          PanelActions(
            quiet: SettingsCopy.cancel,
            onQuiet: () => Navigator.of(context).pop(false),
            main: SettingsCopy.clearPreviews,
            mainKey: const Key('storage-clear'),
            onMain: () => Navigator.of(context).pop(true),
          ),
        ]),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await cache.clearFullPhotos();
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
    await _load();
  }

  // Whatever the albums on this phone don't explain, such as photos kept in
  // albums you left, profile photos and covers
  List<_Share> _shares(int used) {
    final known = _split.fold<int>(0, (n, a) => n + a.bytes);
    final rest = used - known;
    return [
      ..._split,
      if (rest > 0 && _split.isNotEmpty)
        _Share(id: 'other', photos: null, bytes: rest),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final u = _usage;
    final full = u?.full ?? 0;
    final account = _account;
    final shares = account == null ? const <_Share>[] : _shares(account.used);
    String title(_Share s) => s.album == null
        ? SettingsCopy.other
        : state.albumDisplayName(s.id) ?? 'Album';
    final on = shares.where((s) => s.id == _picked).firstOrNull;
    final muted = Warm.axBody.copyWith(fontSize: 14, color: Warm.axMuted);

    return SettingsPage(
      title: SettingsCopy.storageTitle,
      children: [
        const SizedBox(height: 24),
        Text.rich(
          TextSpan(children: [
            TextSpan(
                text: account == null
                    ? '…'
                    : formatBytes(on?.bytes ?? account.used),
                style: Warm.storageTotal),
            const TextSpan(text: ' '),
            if (account != null)
              TextSpan(
                  text: on != null
                      ? SettingsCopy.inAlbum(title(on))
                      : account.quota > 0
                          ? SettingsCopy.ofQuota(formatBytes(account.quota))
                          : ''),
          ]),
          style: muted,
        ),
        if (account != null && account.quota > 0)
          _Meter(
            shares: shares,
            quota: account.quota,
            picked: _picked,
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Text(SettingsCopy.onlyYours, style: _small),
        ),
        if (shares.isNotEmpty) ...[
          const _Heading(SettingsCopy.yourUploads),
          for (var i = 0; i < shares.length; i++)
            _ShareRow(
              title: title(shares[i]),
              share: shares[i],
              color: _ramp[i % _ramp.length],
              picked: shares[i].id == _picked,
              onTap: () => setState(() =>
                  _picked = _picked == shares[i].id ? null : shares[i].id),
            ),
        ],
        const _Heading(SettingsCopy.onThisPhone),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Warm.axLine))),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(SettingsCopy.previews, style: _name),
                  const SizedBox(height: 3),
                  Text(
                      SettingsCopy.storedLocally(
                          u == null ? '…' : formatBytes(u.thumbs + u.full)),
                      style: _small),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Opacity(
              opacity: full == 0 || _clearing ? 0.65 : 1,
              child: PanelTap(
                key: const Key('storage-free-up'),
                onTap: full == 0 || _clearing ? null : () => _clear(full),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAE3DA),
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Text(
                      full == 0
                          ? SettingsCopy.cleared
                          : SettingsCopy.freeUp(formatBytes(full)),
                      style: Warm.axBase.copyWith(
                          fontSize: 13,
                          color: Warm.cta,
                          fontVariations: const [FontVariation('wght', 590)])),
                ),
              ),
            ),
          ]),
        ),
      ],
    );
  }
}

TextStyle get _small =>
    Warm.axBody.copyWith(fontSize: 13, height: 1.45, color: Warm.axMuted);

TextStyle get _name => Warm.axBase
    .copyWith(fontSize: 15, fontVariations: const [FontVariation('wght', 550)]);

class _Share {
  final String id;
  // Null for the share no album explains
  final int? photos;
  final int bytes;
  final AlbumModel? album;

  const _Share(
      {required this.id,
      required this.photos,
      required this.bytes,
      this.album});
}

class _Heading extends StatelessWidget {
  final String text;

  const _Heading(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 30, bottom: 8),
        child: Text(text,
            style: Warm.axBase.copyWith(
                fontSize: 17,
                letterSpacing: -0.5,
                fontVariations: const [FontVariation('wght', 610)])),
      );
}

class _Meter extends StatelessWidget {
  final List<_Share> shares;
  final int quota;
  final String? picked;

  const _Meter(
      {required this.shares, required this.quota, required this.picked});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 13,
      margin: const EdgeInsets.only(top: 14, bottom: 10),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFE9E2D9),
        borderRadius: BorderRadius.circular(12),
      ),
      child: LayoutBuilder(builder: (context, box) {
        // Gaps never take more than a quarter of the bar, and the filled part
        // never passes the end even at full capacity
        final gaps = shares.length - 1;
        final gap = gaps <= 0 ? 0.0 : (box.maxWidth / 4 / gaps).clamp(0.0, 2.0);
        final room = box.maxWidth - gap * (gaps < 0 ? 0 : gaps);
        final used = shares.fold<int>(0, (n, s) => n + s.bytes);
        final scale = used > quota ? quota / used : 1.0;
        return Row(children: [
          for (var i = 0; i < shares.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            AnimatedOpacity(
              duration: const Duration(milliseconds: 250),
              opacity: picked != null && picked != shares[i].id ? 0.2 : 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: room * shares[i].bytes / quota * scale,
                color: _ramp[i % _ramp.length],
              ),
            ),
          ],
        ]);
      }),
    );
  }
}

class _ShareRow extends StatelessWidget {
  final String title;
  final _Share share;
  final Color color;
  final bool picked;
  final VoidCallback onTap;

  const _ShareRow({
    required this.title,
    required this.share,
    required this.color,
    required this.picked,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final album = share.album;
    final cover = album == null ? null : printPhoto(context, album, 0);
    final px = (45 * MediaQuery.devicePixelRatioOf(context)).round();
    final photos = share.photos;
    return Semantics(
      button: true,
      selected: picked,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          constraints: const BoxConstraints(minHeight: 60),
          padding: const EdgeInsets.symmetric(vertical: 10),
          // The pressed wash reaches 7 past the row on every side
          decoration: BoxDecoration(
            color: picked ? const Color(0xFFEBE4DB) : const Color(0x00EBE4DB),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                  color: picked
                      ? const Color(0xFFEBE4DB)
                      : const Color(0x00EBE4DB),
                  spreadRadius: 7),
            ],
          ),
          child: Row(children: [
            Container(
              width: 45,
              height: 45,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: const Color(0xFFECE6DC),
                borderRadius: BorderRadius.circular(11),
              ),
              child: cover == null
                  ? null
                  : Image.memory(cover,
                      fit: BoxFit.cover, cacheWidth: px, gaplessPlayback: true),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _name),
                  const SizedBox(height: 4),
                  Text(
                      photos == null
                          ? SettingsCopy.otherNote
                          : SettingsCopy.photos(photos),
                      style: _small.copyWith(
                          height: 1.2,
                          fontVariations: const [FontVariation('wght', 430)])),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 10),
            Text(formatBytes(share.bytes),
                style: Warm.axBase.copyWith(
                    fontSize: 14,
                    fontVariations: const [FontVariation('wght', 530)],
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ),
      ),
    );
  }
}
