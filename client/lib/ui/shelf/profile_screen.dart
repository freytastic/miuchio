import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:miuchio/data/api/user_api.dart';
import 'package:miuchio/data/native/image_transcoder.dart';
import 'package:miuchio/data/storage/media_catalog.dart';
import 'package:miuchio/data/storage/own_avatar_store.dart';
import 'package:miuchio/data/storage/picked_file.dart';
import 'package:miuchio/domain/account/account_deletion.dart';
import 'package:miuchio/domain/alerts/alerts.dart';
import 'package:miuchio/domain/avatar/avatar_publisher.dart';
import 'package:miuchio/domain/backup/backup_writer.dart';
import 'package:miuchio/e2ee/avatar_image.dart';
import 'package:miuchio/e2ee/display_name.dart';
import 'package:miuchio/e2ee/handle.dart';
import 'package:miuchio/e2ee/identity.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/ui/shelf/avatar_crop_screen.dart';
import 'package:miuchio/ui/shelf/safety_summary.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/album/album_panels.dart';
import 'package:miuchio/ui/album/safety_copy.dart';
import 'package:miuchio/ui/backup/backup_copy.dart';
import 'package:miuchio/ui/backup/backup_page.dart';
import 'package:miuchio/ui/settings/alerts_page.dart';
import 'package:miuchio/ui/settings/settings_copy.dart';
import 'package:miuchio/ui/settings/blocked_page.dart';
import 'package:miuchio/ui/settings/delete_account_screen.dart';
import 'package:miuchio/ui/settings/debug_log_copy.dart';
import 'package:miuchio/ui/settings/debug_log_page.dart';
import 'package:miuchio/ui/settings/leaving_page.dart';
import 'package:miuchio/ui/settings/storage_page.dart';
import 'package:miuchio/ui/settings/storage_tally.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/bell_glyph.dart';
import 'package:miuchio/ui/widgets/external_link.dart';
import 'package:miuchio/ui/widgets/grouped_list.dart';
import 'package:miuchio/ui/widgets/miuchio_mark.dart';
import 'package:miuchio/ui/widgets/page_bar.dart';
import 'package:miuchio/ui/widgets/print_card.dart';
import 'package:miuchio/ui/widgets/upload_copy.dart';

part 'profile_sheets.dart';

const _repoUrl = 'https://github.com/freytastic/miuchio';

const _revealFor = Duration(seconds: 20);

class ProfileScreen extends StatefulWidget {
  // Null leaves the safety numbers row as a count only
  final Future<void> Function()? onSafetyNumbers;

  const ProfileScreen({super.key, this.onSafetyNumbers});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String? _verified;
  int? _stored;
  bool _preparing = false;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_loadVerified());
    unawaited(_loadStored());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Derive verification from local rosters
  Future<void> _loadVerified() async {
    final IdentityTrust trust;
    final IdentityService identity;
    try {
      trust = context.read<IdentityTrust>();
      identity = context.read<IdentityService>();
    } catch (_) {
      return;
    }
    final summary = await safetyNumberSummary(
      state: context.read<AppState>(),
      trust: trust,
      identity: identity,
    );
    if (mounted) setState(() => _verified = summary);
  }

  // Your space on the server, as the Storage page leads with
  Future<void> _loadStored() async {
    final state = context.read<AppState>();
    final tally = StorageTally.instance;
    _stored = tally.cachedAccount(state.userId)?.used;
    // Counted first as Storage does, or the two would ask with different stamps
    MediaCatalog? catalog;
    try {
      catalog = context.read<MediaCatalog>();
    } catch (_) {}
    if (catalog != null) {
      await tally.split(state.userId, state.albums, catalog);
    }
    final known = tally
        .cachedSplit(state.userId, state.albums)
        .fold<int>(0, (n, a) => n + a.bytes);
    final account = await tally.account(state.userId, known, UserService());
    if (mounted && account != null) setState(() => _stored = account.used);
  }

  Future<void> _editName() async {
    final state = context.read<AppState>();
    final current = state.profileName.trim();
    final name = await askName(
      context,
      title: current.isEmpty ? ProfileCopy.addName : ProfileCopy.editName,
      current: current,
      hint: ProfileCopy.nameHint,
      limit: ProfileCopy.nameMax,
      autofill: const [AutofillHints.name],
      preview: _NamePrint(photo: _ownPhoto()),
      note: const _NameNote(),
    );
    if (name == null || !mounted || name == state.profileName) return;
    state.setProfileName(name);
    _publishName(name);
  }

  Uint8List? _ownPhoto() {
    final own = context.read<OwnAvatarStore?>();
    return own?.state == OwnAvatarState.set ? own?.jpeg : null;
  }

  void _publishName(String name) {
    final publisher = context.read<DisplayNamePublisher>();
    final targets = <NameTarget>[];
    for (final a in context.read<AppState>().albums) {
      final tok = a.memberToken;
      if (tok == null) continue;
      try {
        targets.add((
          albumId: a.id,
          memberToken: base64.decode(base64.normalize(tok)),
        ));
      } catch (_) {}
    }
    unawaited(publisher.publishToAll(targets, name));
  }

  Future<void> _editPhoto(Uint8List? photo) async {
    if (photo == null) return _pickPhoto();
    final choice = await _PhotoSheet.show(context, photo: photo);
    if (!mounted) return;
    switch (choice) {
      case _PhotoChoice.edit:
        await _frame(photo);
      case _PhotoChoice.pick:
        await _pickPhoto();
      case _PhotoChoice.remove:
        if (await _confirmRemovePhoto(context, photo)) await _removePhoto();
      case null:
        break;
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 1800),
      ));

  // The photo is cleaned of metadata before the crop screen ever shows it
  Future<void> _pickPhoto() async {
    final own = context.read<OwnAvatarStore?>();
    if (own == null || _preparing) return;
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (picked == null || !mounted) return;
    setState(() => _preparing = true);
    Uint8List? clean;
    try {
      clean = await AvatarImage.prepare(await picked.readAsBytes(),
          transcode: platformImageTranscoder);
    } catch (_) {
      _say(ProfileCopy.cantOpen);
    } finally {
      unawaited(pickerCacheRoots()
          .then((roots) => discardPickedFile(picked.path, roots)));
      if (mounted) setState(() => _preparing = false);
    }
    if (clean == null || !mounted) return;
    await _frame(clean);
  }

  Future<void> _frame(Uint8List source) async {
    final own = context.read<OwnAvatarStore?>();
    if (own == null) return;
    final jpeg = await AvatarCropScreen.show(context, source);
    if (jpeg == null || !mounted) return;
    await own.set(jpeg);
    if (!mounted) return;
    _say(ProfileCopy.updated);
    unawaited(context.read<AvatarPublisher?>()?.sync());
  }

  Future<void> _removePhoto() async {
    final own = context.read<OwnAvatarStore?>();
    if (own == null) return;
    await own.remove();
    if (!mounted) return;
    _say(ProfileCopy.removed);
    unawaited(context.read<AvatarPublisher?>()?.sync());
  }

  BackupWriter? get _backup => context.read<BackupWriter?>();

  Alerts? get _alerts => context.read<Alerts?>();

  Future<void> _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _openCodes() async {
    await widget.onSafetyNumbers?.call();
    if (mounted) await _loadVerified();
  }

  Future<void> _openStorage() async {
    await _open(const StoragePage());
    await _loadStored();
  }

  void _openDelete() {
    final AccountDeletion deletion;
    try {
      deletion = context.read<AccountDeletion>();
    } catch (_) {
      return;
    }
    _open(DeleteAccountScreen(deletion: deletion));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final photo = context.select<OwnAvatarStore?, Uint8List?>(
        (o) => o?.state == OwnAvatarState.set ? o?.jpeg : null);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Warm.overlayOnGround,
      child: Scaffold(
        backgroundColor: Warm.ground,
        body: Stack(
          children: [
            const _Ground(),
            SafeArea(
              bottom: false,
              child: CustomScrollView(
                controller: _scroll,
                physics: const BouncingScrollPhysics(
                    parent: AlwaysScrollableScrollPhysics()),
                slivers: [
                  PageBar(
                    scroll: _scroll,
                    after: 220,
                    title: Row(
                      children: [
                        _BarFace(photo: photo),
                        const SizedBox(width: 9),
                        Flexible(
                          child: Text(state.profileName.trim().isEmpty
                              ? 'You'
                              : state.profileName),
                        ),
                      ],
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.only(bottom: 40),
                    sliver: SliverList.list(children: [
                      _You(
                        photo: photo,
                        name: state.profileName,
                        busy: _preparing,
                        onPhoto: () => _editPhoto(photo),
                        onName: _editName,
                      ),
                      _Group(top: 30, children: [
                        _IdRow(handle: state.miuchioId),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.verified_user_outlined),
                          title: 'Security codes',
                          value: _verified,
                          onTap:
                              widget.onSafetyNumbers == null ? null : _openCodes,
                        ),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.block_rounded),
                          title: SafetyCopy.blockedTitle,
                          onTap: () => _open(const BlockedPage()),
                        ),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.logout_rounded),
                          title: 'When you leave',
                          value: SettingsCopy.leavingRow(state.leaveChoice),
                          onTap: () => _open(const LeavingPage()),
                        ),
                        // The iPhone side is not built yet
                        if (defaultTargetPlatform == TargetPlatform.android)
                          StreamBuilder<AlertsState>(
                            stream: _alerts?.changes,
                            initialData: _alerts?.state,
                            builder: (_, snap) => SettingsRow(
                              lead: const BellGlyph(
                                  size: 20, color: Warm.inkSoft),
                              title: SettingsCopy.alertsTitle,
                              value: snap.data?.on ?? false ? 'On' : 'Off',
                              onTap: () => _open(const AlertsPage()),
                            ),
                          ),
                        StreamBuilder<BackupStatus>(
                          stream: _backup?.statuses,
                          initialData: _backup?.status,
                          builder: (_, snap) => SettingsRow(
                            lead: SettingsRow.icon(Icons.cloud_outlined),
                            title: BackupCopy.title,
                            value: BackupCopy.rowValue(
                                snap.data ?? BackupStatus.loading),
                            onTap: () => _open(const BackupPage()),
                          ),
                        ),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.storage_rounded),
                          title: 'Storage',
                          value: _stored == null ? null : formatBytes(_stored!),
                          onTap: _openStorage,
                        ),
                      ]),
                      _Group(children: [
                        SettingsRow(
                          lead: SettingsRow.icon(
                              Icons.chat_bubble_outline_rounded),
                          title: 'Send feedback',
                          external: true,
                          onTap: () =>
                              openExternalLink(context, '$_repoUrl/issues/new'),
                        ),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.receipt_long_outlined),
                          title: DebugLogCopy.title,
                          onTap: () => _open(const DebugLogPage()),
                        ),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.privacy_tip_outlined),
                          title: 'Privacy policy',
                          external: true,
                          onTap: () =>
                              openExternalLink(context, '$kSiteUrl/privacy'),
                        ),
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.gavel_rounded),
                          title: 'Terms',
                          external: true,
                          onTap: () =>
                              openExternalLink(context, '$kSiteUrl/terms'),
                        ),
                      ]),
                      _Group(children: [
                        SettingsRow(
                          lead: SettingsRow.icon(Icons.delete_outline_rounded,
                              warn: true),
                          title: 'Delete account',
                          warn: true,
                          onTap: _openDelete,
                        ),
                      ]),
                      const _Foot(),
                    ]),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Ground extends StatelessWidget {
  const _Ground();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          color: Warm.ground,
          gradient: RadialGradient(
            center: Alignment(0, -1.36),
            radius: 1.4,
            colors: [Warm.groundLift, Warm.ground],
          ),
        ),
        child: SizedBox.expand(),
      );
}

class _You extends StatelessWidget {
  final Uint8List? photo;
  final bool busy;
  final String name;
  final VoidCallback onPhoto;
  final VoidCallback onName;

  const _You({
    required this.photo,
    required this.busy,
    required this.name,
    required this.onPhoto,
    required this.onName,
  });

  bool get _hasPhoto => photo != null;

  @override
  Widget build(BuildContext context) {
    final empty = name.trim().isEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Warm.pagePad, 14, Warm.pagePad, 0),
      child: Center(
        child: Transform.rotate(
          angle: -1.6 * 3.141592653589793 / 180,
          child: SizedBox(
            width: 188,
            child: PrintCard(
              frame: true,
              blank: !_hasPhoto,
              well: Semantics(
                button: true,
                label: _hasPhoto ? 'Change photo' : 'Add photo',
                child: GestureDetector(
                  onTap: busy ? null : onPhoto,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _hasPhoto ? _photo() : const _NoFace(),
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: _CameraBadge(busy: busy),
                      ),
                    ],
                  ),
                ),
              ),
              chin: Center(
                child: Semantics(
                  button: true,
                  label: 'Edit name',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onName,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            empty ? ProfileCopy.addName : name,
                            style: empty
                                ? Warm.printName.copyWith(color: Warm.inkFaint)
                                : Warm.printName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.edit_outlined,
                            size: 13, color: Warm.inkFaint),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _photo() => Image.memory(
        photo!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => const _NoFace(),
      );
}

class _Face extends StatelessWidget {
  final Uint8List? photo;
  final double size;
  final double iconSize;

  const _Face(
      {required this.photo, required this.size, required this.iconSize});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: const BoxDecoration(
            color: Color(0x0F1C1917), shape: BoxShape.circle),
        child: photo == null
            ? Icon(Icons.person_outline_rounded,
                size: iconSize, color: Warm.inkSoft)
            : Image.memory(photo!,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth:
                    (size * MediaQuery.devicePixelRatioOf(context)).round()),
      );
}

class _BarFace extends StatelessWidget {
  final Uint8List? photo;

  const _BarFace({required this.photo});

  @override
  Widget build(BuildContext context) =>
      _Face(photo: photo, size: 26, iconSize: 15);
}

class _CameraBadge extends StatelessWidget {
  final bool busy;

  const _CameraBadge({required this.busy});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xDBFDFCFA),
        boxShadow: [
          BoxShadow(
              color: Warm.shadow(0.18),
              blurRadius: 3,
              offset: const Offset(0, 1)),
        ],
      ),
      child: busy
          ? const SizedBox(
              width: 12,
              height: 12,
              child:
                  CircularProgressIndicator(strokeWidth: 1.6, color: Warm.ink),
            )
          : const Icon(Icons.photo_camera_outlined, size: 14, color: Warm.ink),
    );
  }
}

// You as a small print beside the name field
class _NamePrint extends StatelessWidget {
  final Uint8List? photo;

  const _NamePrint({required this.photo});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 3),
        child: Transform.rotate(
          angle: -4 * math.pi / 180,
          child: Container(
            width: 66,
            height: 66 * 372 / 300,
            padding: const EdgeInsets.fromLTRB(4.4, 4.4, 4.4, 0),
            alignment: Alignment.topCenter,
            decoration: BoxDecoration(
              color: const Color(0xFFFFFDF8),
              borderRadius: BorderRadius.circular(4),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x1C25170D),
                    blurRadius: 2,
                    offset: Offset(0, 1)),
                BoxShadow(
                    color: Color(0x2225170D),
                    blurRadius: 15,
                    offset: Offset(0, 5)),
              ],
            ),
            child: AspectRatio(
              aspectRatio: 260 / 278,
              child: ClipRect(
                child: photo == null
                    ? const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0xFFF8F3EA), Color(0xFFEFE9DD)],
                          ),
                        ),
                        child: _NoFace(),
                      )
                    : Image.memory(photo!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => const _NoFace()),
              ),
            ),
          ),
        ),
      );
}

class _NameNote extends StatelessWidget {
  const _NameNote();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.lock_outline_rounded,
                size: 14, color: Warm.axMuted),
            const SizedBox(width: 6),
            Flexible(
              child: Text(ProfileCopy.nameNote,
                  style: Warm.axBody.copyWith(fontSize: 12.5)),
            ),
          ],
        ),
      );
}

class _NoFace extends StatelessWidget {
  const _NoFace();

  @override
  Widget build(BuildContext context) => const Center(
        child:
            Icon(Icons.person_outline_rounded, size: 26, color: Warm.inkGhost),
      );
}

class _Group extends StatelessWidget {
  final double top;
  final List<Widget> children;

  const _Group({required this.children, this.top = 26});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Warm.pagePad - 8, top, Warm.pagePad - 8, 0),
      child: GroupCard(children: children),
    );
  }
}

class _IdRow extends StatefulWidget {
  final String? handle;

  const _IdRow({required this.handle});

  @override
  State<_IdRow> createState() => _IdRowState();
}

class _IdRowState extends State<_IdRow> {
  bool _shown = false;
  bool _copied = false;
  Timer? _hide;
  Timer? _clearCopied;

  @override
  void dispose() {
    _hide?.cancel();
    _clearCopied?.cancel();
    super.dispose();
  }

  void _toggle() {
    setState(() => _shown = !_shown);
    _hide?.cancel();
    if (_shown) {
      _hide = Timer(_revealFor, () {
        if (mounted) setState(() => _shown = false);
      });
    }
  }

  void _copy() {
    final h = widget.handle;
    if (h == null) return;
    Clipboard.setData(ClipboardData(text: formatHandle(h)));
    setState(() => _copied = true);
    _clearCopied?.cancel();
    _clearCopied = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.handle;

    return SizedBox(
      height: 52,
      child: Row(
        children: [
          const SizedBox(width: kRowPad),
          const SizedBox(width: kRowLead, child: Center(child: MiuchioMark())),
          const SizedBox(width: kRowGap),
          Expanded(
            child: Text(_copied ? 'Copied' : 'Miuchio ID',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: Warm.rowTitle),
          ),
          _RollId(value: h == null ? null : formatHandle(h), shown: _shown),
          const SizedBox(width: 4),
          _IconButton(
            icon: _shown
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            label: _shown ? 'Hide Miuchio ID' : 'Show Miuchio ID',
            onTap: h == null ? null : _toggle,
          ),
          _IconButton(
            icon: Icons.copy_outlined,
            label: 'Copy Miuchio ID',
            onTap: h == null ? null : _copy,
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

// Characters cycle and land one by one, left to right, like the ID decrypting
class _RollId extends StatefulWidget {
  final String? value;
  final bool shown;

  const _RollId({required this.value, required this.shown});

  @override
  State<_RollId> createState() => _RollIdState();
}

class _RollIdState extends State<_RollId> with SingleTickerProviderStateMixin {
  static const _hidden = '••••-••••';
  static const _glyphs = 'ABCDEFGHJKMNPQRSTVWXYZ23456789';
  static const _baseMs = 260;
  static const _stepMs = 55;

  late final Ticker _ticker = createTicker(_tick);
  final _random = math.Random();
  String _text = _hidden;
  List<double>? _widths;

  @override
  void didUpdateWidget(_RollId old) {
    super.didUpdateWidget(old);
    if (old.shown == widget.shown && old.value == widget.value) return;
    _ticker.stop();
    _widths = null;
    if (widget.shown && widget.value != null) {
      _ticker.start();
    } else {
      _text = _hidden;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration t) {
    final value = widget.value!;
    final ms = t.inMilliseconds;
    var landed = 0;
    final out = StringBuffer();
    for (var i = 0; i < value.length; i++) {
      final c = value[i];
      if (c == '-' || ms >= _baseMs + landed * _stepMs) {
        out.write(c);
      } else {
        out.write(_glyphs[_random.nextInt(_glyphs.length)]);
      }
      if (c != '-') landed++;
    }
    setState(() => _text = out.toString());
    if (ms >= _baseMs + landed * _stepMs) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) {
    final style = Warm.idValue.copyWith(color: Warm.inkSoft);
    final value = widget.value;
    if (!_ticker.isActive || value == null) {
      return Text(_text, maxLines: 1, softWrap: false, style: style);
    }
    // While rolling, each slot is as wide as the letter that lands in it, so
    // landing never shifts the line and a wider passing glyph shrinks to fit
    final widths = _widths ??= _measure(value, style);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < _text.length && i < widths.length; i++)
          SizedBox(
            width: widths[i],
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(_text[i], maxLines: 1, style: style),
            ),
          ),
      ],
    );
  }
}

List<double> _measure(String value, TextStyle style) {
  final widths = <double>[];
  for (final c in value.characters) {
    final painter = TextPainter(
      text: TextSpan(text: c, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    widths.add(painter.width);
    painter.dispose();
  }
  return widths;
}

class _IconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _IconButton(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 16, color: Warm.inkFaint),
          ),
        ),
      );
}

class _Foot extends StatelessWidget {
  const _Foot();

  static const _octocat =
      '<svg viewBox="0 0 16 16" xmlns="http://www.w3.org/2000/svg"><path '
      'fill="#1C1917" d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07'
      '.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-'
      '.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 '
      '1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31'
      '-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 '
      '2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56'
      '.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 '
      '1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8Z"/>'
      '</svg>';

  Future<void> _open() async {
    try {
      await launchUrl(Uri.parse(_repoUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _open,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Opacity(
                  opacity: 0.26,
                  child: SvgPicture.string(_octocat, width: 14, height: 14),
                ),
                const SizedBox(width: 7),
                Text('Miuchio 2.0 beta', style: Warm.footMark),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
