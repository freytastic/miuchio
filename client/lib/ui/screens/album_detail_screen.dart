import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:miuchio/data/api/album_api.dart';
import 'package:miuchio/data/api/api_error.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/api/safety_api.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/data/storage/media_catalog.dart';
import 'package:miuchio/data/storage/name_cache.dart';
import 'package:miuchio/data/storage/safety_store.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/domain/activity/activity_times.dart';
import 'package:miuchio/domain/interactions/interactions.dart';
import 'package:miuchio/domain/interactions/photo_thread.dart';
import 'package:miuchio/domain/upload/upload_ports.dart';
import 'package:miuchio/crypto/uuid_bytes.dart';
import 'package:miuchio/ui/album/add_people_sheet.dart';
import 'package:miuchio/ui/album/album_banners.dart';
import 'package:miuchio/ui/album/album_media_grid.dart';
import 'package:miuchio/ui/album/album_panels.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/delete_photos_panel.dart';
import 'package:miuchio/ui/album/album_empty.dart';
import 'package:miuchio/ui/album/album_foot.dart';
import 'package:miuchio/ui/album/album_header.dart';
import 'package:miuchio/ui/album/album_info_screen.dart';
import 'package:miuchio/ui/album/album_rename.dart';
import 'package:miuchio/ui/album/album_settings_screen.dart';
import 'package:miuchio/ui/album/album_stats.dart';
import 'package:miuchio/ui/album/member_avatars.dart';
import 'package:miuchio/ui/album/peek_dock.dart';
import 'package:miuchio/ui/album/photo_delete.dart';
import 'package:miuchio/ui/album/photo_peek.dart';
import 'package:miuchio/ui/album/photo_select.dart';
import 'package:miuchio/ui/album/photo_talk.dart';
import 'package:miuchio/ui/album/safety_copy.dart';
import 'package:miuchio/ui/album/safety_flows.dart';
import 'package:miuchio/ui/album/talk_copy.dart';
import 'package:miuchio/ui/providers/latest_only.dart';
import 'package:miuchio/ui/providers/upload_queue_model.dart';
import 'package:miuchio/ui/widgets/upload_pill.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/data/models/member_model.dart';
import 'package:miuchio/diagnostics/trace.dart';
import 'package:miuchio/e2ee/admin_handover.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/epoch_processor.dart';
import 'package:miuchio/e2ee/identity_trust.dart';
import 'package:miuchio/e2ee/invite.dart';
import 'package:miuchio/e2ee/member_removal.dart';
import 'package:miuchio/e2ee/rotation_recovery.dart';
import 'package:miuchio/e2ee/sealed_name.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/shelf/shelf_data.dart';
import 'package:miuchio/ui/screens/photo_viewer_screen.dart';
import 'package:miuchio/ui/people/people_screen.dart';
import 'package:miuchio/ui/people/person_panel.dart';
import 'package:miuchio/ui/people/roster_tally.dart';
import 'package:miuchio/ui/people/security_code.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/member_face.dart';
import 'package:miuchio/ui/widgets/decrypted_image_preview.dart';
import 'package:miuchio/ui/widgets/encrypted_image.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';

Future<List<XFile>> _systemPicker({int limit = 0}) =>
    ImagePicker().pickMultiImage(limit: limit);

typedef MultiImagePicker = Future<List<XFile>> Function({int limit});

// One upload in an album, with its comments open or not
class PhotoLink {
  final String albumId;
  final String uploadId;
  final bool comments;

  const PhotoLink(
      {required this.albumId, required this.uploadId, required this.comments});
}

class AlbumDetailScreen extends StatefulWidget {
  final AlbumModel album;
  final AlbumService albumService;
  final MediaApi? mediaApi;
  final MultiImagePicker? pickImages;
  // Opens the photo picker as soon as the album can take uploads
  final bool addOnOpen;
  // Opens this photo once the album has it
  final PhotoLink? openPhoto;

  AlbumDetailScreen({
    super.key,
    required this.album,
    AlbumService? albumService,
    this.mediaApi,
    this.pickImages,
    this.addOnOpen = false,
    this.openPhoto,
  }) : albumService = albumService ?? AlbumService();

  @override
  State<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends State<AlbumDetailScreen> {
  late final MediaApi _media;
  List<AlbumMember> _members = [];
  List<MediaRecord> _items = [];
  AlbumFeedState _feed = AlbumFeedState.loadingNoCache;
  bool _markedOpenSeen = false;
  late bool _addPending = widget.addOnOpen;
  late PhotoLink? _linked = widget.openPhoto;

  // Deduplicate events repeated by unrelated AppState notifications
  String? _lastSeenMediaAddedId;
  int _lastSeenMemberTick = 0;
  int _lastSeenMediaRemovedTick = 0;
  // Prevent access loss notifications from popping the route twice
  bool _accessLost = false;
  AppState? _appState;

  // One trace ID covers local load, refresh, and first paint
  late final String _openTraceId = Trace.newTraceId();
  final Stopwatch _openClock = Stopwatch()..start();
  bool _firstThumbnailReported = false;
  String _renderSource = 'none';

  MediaCatalog? _catalog;

  final ScrollController _scroll = ScrollController();
  bool _collapsed = false;
  String? _filterToken;
  final PhotoSelection _selection = PhotoSelection();

  @override
  void initState() {
    super.initState();
    // The app owns the shared MediaApi so an upload survives this screen
    _media = widget.mediaApi ?? context.read<MediaApi>();
    Trace.event('album.open', fields: {
      'album': Trace.id(widget.album.id),
      'tid': _openTraceId,
      'gen': widget.album.mediaGeneration,
    });
    try {
      _catalog = context.read<MediaCatalog>();
    } catch (_) {
      _catalog = null;
    }
    _scroll.addListener(_onScroll);
    _loadMembers();
    _openLocalFirst();
  }

  void _onScroll() {
    final past = _scroll.hasClients && _scroll.offset > 96;
    if (past != _collapsed) setState(() => _collapsed = past);
  }

  void _toggleFilter(String token) =>
      setState(() => _filterToken = _filterToken == token ? null : token);

  Future<void> _openSettings() =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AlbumSettingsScreen(
          album: widget.album,
          owner: _isOwner,
          photos: _visible,
          albumService: widget.albumService,
          onRename: _rename,
          onPeople: _openPeople,
          onAlbumInfo: _openAlbumInfo,
          onAddSomeone: _openAddMember,
          // Decided when tapped, the album may change hands while this is open
          onLeaveOrDelete: _leaveOrDelete,
          onLeaveAsOwner: _successors.isEmpty
              ? null
              : () => _ownerLeave(OwnerStart.successor),
        ),
      ));

  // The roster once loaded, otherwise the listing, both follow a handover
  bool get _isOwner {
    final me = _me;
    if (me != null) return me.role == 'admin';
    final listed = context
        .read<AppState>()
        .albums
        .where((a) => a.id == widget.album.id)
        .firstOrNull;
    return (listed ?? widget.album).myRole == 'admin';
  }

  // Only someone whose phone holds the album key can take it over
  List<AlbumMember> get _successors => [
        for (final m in _members)
          if (!m.revoked && m.role != 'admin' && m.joined) m,
      ];

  Future<void> _makeOwner(AlbumMember m) async {
    final messenger = ScaffoldMessenger.of(context);
    final note = await _handOver(m, leave: false);
    messenger.showSnackBar(_note(note ?? AlbumCopy.nowOwner(_memberName(m))));
    if (mounted) await _loadMembers();
  }

  // Decided when tapped, the album may change hands while this is open
  Future<void> _leaveOrDelete() {
    if (!_isOwner) return _leave();
    return _ownerLeave(
        _successors.isEmpty ? OwnerStart.delete : OwnerStart.deleteAsk);
  }

  YourPhotos _yours() {
    final mine = _visible.where(_isMine).toList();
    final cache = context.read<MediaCacheManager>();
    return YourPhotos(mine.length, [
      for (final r in mine.take(3)) EncryptedThumbnail(record: r, cache: cache),
    ]);
  }

  String get _title =>
      context.read<AppState>().albumDisplayName(widget.album.id) ??
      SafetyCopy.untitled;

  Future<void> _ownerLeave(OwnerStart start) async {
    final names = _resolvedNames();
    final heirs = {for (final m in _successors) m.memberToken: m};
    final decision = await askOwnerLeave(
      context,
      album: widget.album,
      title: _title,
      photos: _visible.length,
      people: _members.where((m) => !m.revoked).length,
      members: [
        for (final m in heirs.values)
          PanelPerson(
            token: m.memberToken,
            name: _memberName(m),
            face: (size) => _face(m.memberToken, names[m.memberToken], size),
          ),
      ],
      yours: _yours(),
      usual: context.read<AppState>().leaveChoice,
      talk: _hasTalk,
      start: start,
    );
    if (decision == null || !mounted) return;
    final heir = heirs[decision.heir?.token];
    if (heir == null) return _deleteAlbum();
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    // We pop ourselves, so the removal notice must not pop again
    _accessLost = true;
    final note = await _handOver(heir, leave: true, choice: decision.choice);
    if (note != null) {
      _accessLost = false;
      messenger.showSnackBar(_note(note));
      return;
    }
    messenger.showSnackBar(_note(AlbumCopy.nowOwner(_memberName(heir))));
    _closeAlbum(navigator, route);
  }

  // Null when the handover committed, otherwise what to tell the user
  Future<String?> _handOver(AlbumMember m,
      {required bool leave, LeaveChoice choice = const LeaveChoice()}) async {
    final albumId = uuidToBytes(widget.album.id);
    final myToken = widget.album.memberToken;
    if (albumId == null || myToken == null) return AlbumCopy.makeOwnerFailed;
    final handover = context.read<AdminHandoverCoordinator>();
    final state = context.read<AppState>();
    final failed = leave ? AlbumCopy.leaveFailed : AlbumCopy.makeOwnerFailed;
    try {
      await handover.handOver(
        albumId: albumId,
        selfToken: base64.decode(base64.normalize(myToken)),
        successorToken: base64.decode(base64.normalize(m.memberToken)),
        leave: leave,
        choice: choice,
      );
    } on ApiError catch (e) {
      return e.code == 'E_SUCCESSOR_INELIGIBLE'
          ? AlbumCopy.successorCantTakeOver
          : failed;
    } on HandoverException catch (e) {
      return e.reason == 'not confirmed' ? AlbumCopy.leaveUnconfirmed : failed;
    } catch (_) {
      return failed;
    }
    state.refreshSummarySoon();
    return null;
  }

  AlbumMember? get _owner =>
      _members.where((m) => m.role == 'admin' && !m.revoked).firstOrNull;

  Future<void> _leave() async {
    final choice = await askLeave(context,
        title: _title,
        yours: _yours(),
        usual: context.read<AppState>().leaveChoice,
        talk: _hasTalk);
    if (choice == null || !mounted) return;
    await _leaveNow(choice);
  }

  Future<void> _leaveNow(LeaveChoice choice, {String? said}) async {
    final albumId = uuidToBytes(widget.album.id);
    final myToken = widget.album.memberToken;
    if (albumId == null || myToken == null) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final removal = context.read<MemberRemovalCoordinator>();
    final state = context.read<AppState>();
    final hasTalk = _hasTalk;
    // We pop ourselves, so the removal notice must not pop again
    _accessLost = true;
    try {
      await removal.leave(
          albumId, base64.decode(base64.normalize(myToken)), choice);
    } on MemberRemovalException {
      _accessLost = false;
      state.refreshSummarySoon();
      messenger.showSnackBar(_note(AlbumCopy.leaveFailed));
      return;
    } catch (_) {
      // The server already let us go, a failed local wipe is retried by cleanup
    }
    messenger.showSnackBar(_note(said ??
        AlbumCopy.leftDeleted(hasTalk
            ? choice
            : choice.copyWith(interactions: false))));
    _closeAlbum(navigator, route);
  }

  // Closes this album and nothing else. A back gesture during a slow wipe may
  // have closed it already, and a blind pop would then take the shelf with it
  void _closeAlbum(NavigatorState navigator, Route<dynamic>? route) {
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  Future<void> _deleteAlbum() async {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final removal = context.read<MemberRemovalCoordinator>();
    final appState = context.read<AppState>();
    final albumId = uuidToBytes(widget.album.id);
    if (albumId == null) return;
    // Leave at once, the shelf hides the album until the server answers
    _accessLost = true;
    appState.setDeleting(widget.album.id, true);
    _closeAlbum(navigator, route);
    messenger.showSnackBar(_note(AlbumCopy.deletingAlbum, brief: true));
    if (!await widget.albumService.deleteAlbum(widget.album.id)) {
      appState.setDeleting(widget.album.id, false);
      messenger.showSnackBar(_note(AlbumCopy.deleteAlbumFailed));
      return;
    }
    try {
      await removal.onSelfRemoved(albumId);
    } catch (_) {
      // The album is gone on the server, a failed local wipe is retried by cleanup
    }
    appState.setDeleting(widget.album.id, false);
  }

  Future<void> _cancelInvite(AlbumMember m) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await confirmCancelInvite(context, albumTitle: _title)) return;
    if (!mounted) return;
    if (await _kick(m)) messenger.showSnackBar(_note(AlbumCopy.inviteCancelled));
  }

  Future<bool> _kick(AlbumMember m, {bool withTalk = false}) async {
    final albumId = uuidToBytes(widget.album.id);
    if (albumId == null) return false;
    final messenger = ScaffoldMessenger.of(context);
    final removal = context.read<MemberRemovalCoordinator>();
    try {
      await removal.kick(
          albumId, base64.decode(base64.normalize(m.memberToken)),
          generation: m.generation, removeInteractions: withTalk);
    } on MemberRemovalException {
      messenger.showSnackBar(_note(AlbumCopy.removeFailed));
      if (mounted) unawaited(_loadMembers());
      return false;
    } catch (_) {
      // Revoked already, rotation recovery finishes the key change
    }
    if (mounted) await _loadMembers();
    return true;
  }

  Future<void> _openPeople() async {
    final state = context.read<AppState>();
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PeopleScreen(
        title: AlbumCopy.people,
        subtitle: state.albumDisplayName(widget.album.id) ?? 'This album',
        load: () async => _people(),
        onOpen: (p) async {
          final m = _members.where((m) => m.memberToken == p.id).firstOrNull;
          if (m != null) await _openPerson(m);
        },
        onAdd: _viewerIsAdmin ? _openAddMember : null,
        onOpenInvited: _viewerIsAdmin
            ? (p) async {
                final m =
                    _members.where((m) => m.memberToken == p.id).firstOrNull;
                if (m != null) await _cancelInvite(m);
              }
            : null,
        note: _viewerIsAdmin
            ? AlbumCopy.ownerNote
            : 'Only the owner can add people.',
        myFace: _face(widget.album.memberToken ?? '',
            _resolvedNames()[widget.album.memberToken], 40),
        iOwn: _viewerIsAdmin,
      ),
    ));
  }

  Future<void> _openPerson(AlbumMember m) async {
    final album = ModalRoute.of(context);
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger.showSnackBar(_note(text));
    final names = _resolvedNames();
    final name = _memberName(m);
    final me = widget.album.memberToken;
    final theirs = _visible.where((r) => r.uploaderToken == m.memberToken);
    final cache = context.read<MediaCacheManager>();
    PersonPick? choice;
    // The code opens over the person and closes back to them
    while (true) {
      choice = await showPersonPanel(
        context,
        album: widget.album,
        albumTitle: _title,
        name: name,
        face: (size) => _face(m.memberToken, names[m.memberToken], size),
        myFace: (size) => _face(me ?? '', me == null ? null : names[me], size),
        owner: m.role == 'admin',
        admin: _viewerIsAdmin,
        canMakeOwner: _successors.contains(m),
        trust: _peerIk(m) == null
            ? null
            : _trust[m.memberToken] ?? TrustState.unverified,
        photos: [
          for (final r in theirs.take(3))
            EncryptedThumbnail(record: r, cache: cache),
        ],
        photoCount: theirs.length,
        talk: _hasTalk,
      );
      if (choice != PersonPick.security || !mounted) break;
      await _openSafetyNumber(m);
      if (!mounted) return;
    }
    if (choice == null || !mounted) return;

    Future<bool> blockThem() => block(
          context.read<SafetyApi>(),
          context.read<SafetyStore>(),
          albumId: widget.album.id,
          memberToken: m.memberToken,
          name: name,
          say: say,
        );

    switch (choice) {
      case PersonPick.photos:
        Navigator.of(context).popUntil((r) => r == album);
        setState(() => _filterToken = m.memberToken);
      case PersonPick.security:
        break;
      case PersonPick.block:
        if (await blockThem()) say(SafetyCopy.blocked(name));
      case PersonPick.blockAndRemove:
        if (await blockThem() && mounted && await _kick(m)) {
          say(AlbumCopy.blockedRemoved(name));
        }
      case PersonPick.blockAndLeave:
        final choice = await askLeave(context,
            title: _title,
            yours: _yours(),
            blockName: name,
            usual: context.read<AppState>().leaveChoice,
            talk: _hasTalk);
        if (choice == null || !mounted) return;
        if (await blockThem() && mounted) {
          // People may be open over the album, and must go with it
          Navigator.of(context).popUntil((r) => r == album);
          await _leaveNow(choice, said: AlbumCopy.blockedLeft(name));
        }
      case PersonPick.owner:
        await _makeOwner(m);
      case PersonPick.remove:
        if (await _kick(m)) say(AlbumCopy.removed(name));
      case PersonPick.removeWithTalk:
        if (await _kick(m, withTalk: true)) say(AlbumCopy.removed(name));
    }
  }

  // Everyone but us: our own key has nothing to compare
  List<PersonEntry> _people() {
    final names = _resolvedNames();
    return [
      for (final m in _members)
        if (!m.revoked && m.memberToken != widget.album.memberToken)
          m.profile.nameCt == null
              ? PersonEntry(
                  id: m.memberToken,
                  name: AlbumCopy.invitedShort,
                  face: const SizedBox(),
                  invited: true,
                  detail: "Hasn't opened it yet",
                )
              : PersonEntry(
                  id: m.memberToken,
                  name: names[m.memberToken] ?? AlbumCopy.unknownMember,
                  owner: m.role == 'admin',
                  face: _face(m.memberToken, names[m.memberToken], 40),
                  trust: _trust[m.memberToken] ?? TrustState.unverified,
                ),
    ];
  }

  Widget _face(String token, String? name, double size,
          {double letter = 0.36}) =>
      MemberFace(
        albumId: widget.album.id,
        token: token,
        name: name,
        size: size,
        style: Warm.acFace.copyWith(fontSize: size * letter),
      );

  Future<void> _rename() async {
    final messenger = ScaffoldMessenger.of(context);
    final done = await renameAlbum(context,
        album: widget.album, albumService: widget.albumService);
    if (done == false) messenger.showSnackBar(_note(AlbumCopy.renameFailed));
  }

  void _notYet() {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(_note('Coming soon.'));
  }

  Future<void> _openAlbumInfo() async {
    final names = <String, String>{};
    for (final m in _members) {
      final e = _memberNames[m.memberToken];
      if (e != null && e.ct == m.profile.nameCt) names[m.memberToken] = e.name;
    }
    for (final r in _visible.where(_hasLeft)) {
      names[r.uploaderToken] = TalkCopy.formerMember;
    }
    final people = _members.where((m) => !m.revoked).length;
    final owner = _owner;
    final album = ModalRoute.of(context);
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AlbumInfoScreen(
        albumId: widget.album.id,
        albumName: _appState?.albumDisplayName(widget.album.id) ?? 'Album',
        createdAt: widget.album.createdAt,
        stats: AlbumStats.of(_visible, peopleCount: people),
        nameOf: (token) => names[token],
        madeBy: owner == null
            ? null
            : owner.memberToken == widget.album.memberToken
                ? AlbumCopy.madeByYou
                : names[owner.memberToken],
        onFilter: (token) {
          Navigator.of(context).popUntil((r) => r == album);
          setState(() => _filterToken = token);
        },
      ),
    ));
  }

  Future<void> _openPeek(
    MediaRecord record,
    DecryptedImagePreview preview,
    ImageProvider onScreen,
  ) async {
    final shown = Trace.start('peek.photoFrame');
    final cache = context.read<MediaCacheManager>();
    final name = _memberNames[record.uploaderToken];
    final resolved = _members
        .where((m) => m.memberToken == record.uploaderToken)
        .map((m) =>
            name != null && name.ct == m.profile.nameCt ? name.name : null)
        .firstOrNull;
    await PhotoPeek.show(
      context,
      record: record,
      uploaderName: _hasLeft(record) ? TalkCopy.formerMember : resolved,
      uploaderFace: _face(record.uploaderToken, resolved, 20),
      action: _actionFor(record),
      mine: _isMine(record),
      onDelete: () => _deleteMedia(record),
      albumTitle: _title,
      talk: _talk(),
      onOpen: (to) => _openViewer(record,
          details: to == PeekOpen.details, comments: to == PeekOpen.notes),
      onAsk: () => _askRemoval(record),
      aspectRatio: preview.aspectRatio,
      previewBuilder: (_) => Image.memory(
        preview.bytes,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, sync) {
          if (frame != null) {
            shown.end(fields: {'sync': sync});
            return child;
          }
          return Image(
            image: onScreen,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            frameBuilder: (_, child, frame, sync) {
              if (frame != null) {
                shown.end(fields: {'sync': sync, 'grid': true});
              }
              return child;
            },
          );
        },
      ),
      fullImageBuilder: (_, cacheWidth, cacheHeight, onReady) => EncryptedImage(
          record: record,
          cache: cache,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          cacheHeight: cacheHeight,
          onFirstFrame: onReady),
    );
  }

  String? _uploaderName(String token) {
    final name = _memberNames[token];
    return _members
        .where((m) => m.memberToken == token && !m.revoked)
        .map((m) =>
            name != null && name.ct == m.profile.nameCt ? name.name : null)
        .firstOrNull;
  }

  AlbumModel get _listed =>
      _appState?.albums.where((a) => a.id == widget.album.id).firstOrNull ??
      widget.album;

  bool _hasLeft(MediaRecord r) =>
      _listed.hasLeft(r.uploaderToken, photo: r.albumSeq);

  bool get _hasTalk =>
      context.read<Interactions?>()?.available(widget.album.id) ?? false;

  PhotoTalk? _talk() {
    final interactions = context.read<Interactions?>();
    if (interactions == null || !_hasTalk) return null;
    bool gone(ThreadItem i) =>
        !i.mine && _listed.hasLeft(i.author, interaction: i.seq);
    String? known(ThreadItem i) =>
        gone(i) ? null : _uploaderName(i.author) ??
            _appState?.memberDisplayName(widget.album.id, i.author);
    return PhotoTalk(
      interactions: interactions,
      albumTitle: _title,
      isOwner: () => mounted && _isOwner,
      hasLeft: gone,
      knownName: known,
      nameOf: (i) => i.mine
          ? AlbumCopy.you
          : gone(i)
              ? TalkCopy.formerMember
              : known(i) ?? AlbumCopy.unknownMember,
      faceOf: (i, size) => _face(
          i.author, i.mine ? _appState?.profileName : known(i), size,
          letter: 0.38),
      myFace: (size) => _face(widget.album.memberToken ?? '',
          _appState?.profileName, size, letter: 0.38),
    );
  }

  // Activity points at an exact upload, which may be gone by now
  void _openLinked() {
    final link = _linked;
    if (link == null || !mounted) return;
    final record =
        _visible.where((r) => r.uploadId == link.uploadId).firstOrNull;
    if (record == null) return;
    _linked = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openViewer(record, comments: link.comments);
    });
  }

  Future<void> _openViewer(MediaRecord record,
      {bool details = false, bool comments = false}) async {
    final records = _shown;
    final index = records.indexWhere((r) => r.id == record.id);
    if (index < 0) return;
    await Navigator.of(context).push(PhotoViewerRoute<void>(
      builder: (_) => PhotoViewerScreen(
        records: records,
        initialIndex: index,
        albumTitle: _title,
        startDetails: details,
        talk: _talk(),
        startComments: comments,
        hasLeft: _hasLeft,
        timeOf: context.read<ActivityTimes?>()?.photo,
        cache: context.read<MediaCacheManager>(),
        nameOf: _uploaderName,
        faceOf: (token, size) => _face(token, _uploaderName(token), size),
        isMine: _isMine,
        actionFor: _actionFor,
        onDelete: _deleteFromViewer,
        onAsk: _askRemoval,
      ),
    ));
  }

  Future<bool> _deleteFromViewer(MediaRecord record) => _deletePhoto(record);

  Future<bool> _askRemoval(MediaRecord record) async {
    final messenger = ScaffoldMessenger.of(context);
    final owner = _owner;
    if (owner == null) return false;
    return askRemoval(context, record,
        ownerToken: owner.memberToken,
        owner: _uploaderName(owner.memberToken),
        say: (text) => messenger.showSnackBar(_note(text)));
  }

  bool _isMine(MediaRecord r) {
    final me = widget.album.memberToken;
    return me != null && r.uploaderToken == me;
  }

  bool _canDelete(MediaRecord r) => _isMine(r) || _isOwner;

  // Nothing to ask before the roster names the owner
  PhotoAction _actionFor(MediaRecord r) {
    if (_canDelete(r)) return PhotoAction.delete;
    return _owner == null ? PhotoAction.none : PhotoAction.ask;
  }

  List<MediaRecord> get _shown => _filterToken == null
      ? _visible
      : _visible.where((r) => r.uploaderToken == _filterToken).toList();

  // Photos hidden by a filter or a delete never count
  (List<MediaRecord>, List<MediaRecord>) _picked(List<MediaRecord> shown) {
    final picked = [
      for (final r in shown)
        if (_selection.contains(r.id)) r
    ];
    return (picked, picked.where(_canDelete).toList());
  }

  void _startSelect() {
    if (_shown.isNotEmpty) _selection.start();
  }

  // Photos you can't delete are skipped, never sent to the server
  Future<void> _deleteSelected(List<MediaRecord> deletable, int count) async {
    final ok = await askDeletePhotos(
      context,
      key: 'select-delete',
      album: _title,
      photos: deletable,
      kept: count - deletable.length,
      others: deletable.where((r) => !_isMine(r)).length,
    );
    if (!ok || !mounted) return;
    _selection.end();
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    MediaCacheManager? cache;
    try {
      cache = context.read<MediaCacheManager>();
    } catch (_) {}
    for (final r in deletable) {
      app.hideMedia(widget.album.id, r.id, r.uploadId);
    }
    messenger.showSnackBar(
        _note(AlbumCopy.deletingPhotos(deletable.length), brief: true));
    // A few requests at a time, so a large selection doesn't flood the server
    var next = 0;
    var failed = 0;
    Future<void> worker() async {
      while (next < deletable.length) {
        final done = await deletePhoto(
          app: app,
          media: _media,
          cache: cache,
          albumId: widget.album.id,
          record: deletable[next++],
        );
        if (!done) failed++;
      }
    }

    await Future.wait(
        [for (var i = 0; i < 4 && i < deletable.length; i++) worker()]);
    if (failed > 0) {
      messenger.showSnackBar(_note(AlbumCopy.deleteManyFailed(failed)));
    }
    _onPhotosRemoved();
  }

  Future<void> _deleteMedia(MediaRecord record) async {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
    await _deletePhoto(record);
  }

  // Hidden before the request, so the grid answers at once
  Future<bool> _deletePhoto(MediaRecord record) async {
    final messenger = ScaffoldMessenger.of(context);
    MediaCacheManager? cache;
    try {
      cache = context.read<MediaCacheManager>();
    } catch (_) {}
    final done = deletePhoto(
      app: context.read<AppState>(),
      media: _media,
      cache: cache,
      albumId: widget.album.id,
      record: record,
    );
    messenger.showSnackBar(_note(AlbumCopy.deletingPhoto, brief: true));
    if (!await done) {
      messenger.showSnackBar(_note(AlbumCopy.deleteFailed));
      return false;
    }
    _onPhotosRemoved();
    return true;
  }

  // Already hidden by now, and our own delete is announced back to us as well,
  // so both share one listing
  Timer? _removals;
  void _onPhotosRemoved() {
    if (!mounted) return;
    _removals?.cancel();
    _removals = Timer(const Duration(seconds: 1), _loadMedia);
  }

  // Hidden deletes stay in _items, so a refused one returns in album order
  List<MediaRecord> get _visible {
    final app = _appState;
    if (app == null) return _items;
    final id = widget.album.id;
    return _items.where((r) => !app.hidesMedia(id, r.id, r.uploadId)).toList();
  }

  Future<void> _openLocalFirst() async {
    await _loadLocal();
    await _loadMedia();
  }

  Future<void> _loadLocal() async {
    final cache = _catalog;
    if (cache == null) return;
    final span = Trace.start('album.loadLocal',
        traceId: _openTraceId, fields: {'album': Trace.id(widget.album.id)});
    try {
      final local = await cache.listRecordsForAlbum(widget.album.id);
      span.end(fields: {'n': local.length});
      if (!mounted || local.isEmpty) return;
      setState(() {
        _items = local;
        _renderSource = 'local';
        _feed = AlbumFeedState.refreshing;
      });
      _openLinked();
    } catch (e) {
      span.fail(Trace.reasonOf(e));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = context.read<AppState>();
    if (!identical(_appState, next)) {
      _appState?.removeListener(_onAppStateChange);
      _appState = next;
      // Opening lists everything, so only what happens from here is news
      _lastSeenMediaAddedId = next.lastMediaAddedMediaId;
      _lastSeenMediaRemovedTick = next.mediaRemovedTick;
      _lastSeenMemberTick = next.memberChangeTick;
      _appState!.addListener(_onAppStateChange);
    }
    final queue = context.read<UploadQueueModel>();
    if (!identical(_uploads, queue)) {
      _uploads?.removeListener(_onUploadChange);
      _uploads?.stopObserving(widget.album.id);
      _uploads = queue;
      queue.addListener(_onUploadChange);
      queue.observeAlbum(widget.album.id);
    }
    if (!_markedOpenSeen) {
      _markedOpenSeen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_markSeen(_currentMediaGeneration()));
      });
    }
  }

  int _currentMediaGeneration() {
    final state = _appState;
    if (state == null) return widget.album.mediaGeneration;
    for (final album in state.albums) {
      if (album.id == widget.album.id) return album.mediaGeneration;
    }
    return widget.album.mediaGeneration;
  }

  void _onAppStateChange() {
    final s = _appState;
    if (s == null) return;

    if (!_accessLost && s.lastRemovedAlbumId == widget.album.id) {
      _accessLost = true;
      final nav = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      _closeAlbum(nav, ModalRoute.of(context));
      messenger.showSnackBar(_note(s.wasDeleted(widget.album.id)
          ? 'This album was deleted'
          : 'You were removed from this album'));
      return;
    }

    if (s.lastMediaRemovedAlbumId == widget.album.id &&
        s.mediaRemovedTick != _lastSeenMediaRemovedTick) {
      _lastSeenMediaRemovedTick = s.mediaRemovedTick;
      _onPhotosRemoved();
    }

    if (s.lastMemberChangedAlbumId == widget.album.id &&
        s.memberChangeTick != _lastSeenMemberTick) {
      _lastSeenMemberTick = s.memberChangeTick;
      _loadMembers();
    }

    if (s.lastMediaAddedAlbumId == widget.album.id) {
      final mid = s.lastMediaAddedMediaId;
      if (mid != null && mid != _lastSeenMediaAddedId) {
        _lastSeenMediaAddedId = mid;
        _onPhotoArrived();
      }
    }
  }

  // Someone's batch lands one photo at a time and every load lists the whole
  // album, so the first shows at once and the rest share a load
  static const _arrivalGap = Duration(seconds: 5);
  Timer? _arrivals;
  bool _moreArrived = false;

  void _onPhotoArrived() {
    if (_arrivals != null) {
      _moreArrived = true;
      return;
    }
    _loadMedia(markSeenThrough: _currentMediaGeneration());
    _arrivals = Timer(_arrivalGap, () {
      _arrivals = null;
      if (!_moreArrived) return;
      _moreArrived = false;
      _onPhotoArrived();
    });
  }

  // Ciphertext fingerprints prevent stale decrypted names after a rename
  final Map<String, ({String name, String ct})> _memberNames = {};

  // Use a neutral fallback while a renamed member's name is unresolved
  String _memberName(AlbumMember m) {
    final e = _memberNames[m.memberToken];
    if (e != null && e.ct == m.profile.nameCt) return e.name;
    return 'Member';
  }

  final LatestOnly _memberRefresh = LatestOnly();

  Future<void> _loadMembers() async {
    final token = _memberRefresh.begin();
    final members = await Trace.withId(
      _openTraceId,
      () => Trace.measure<List<AlbumMember>>(
        'album.loadMembers',
        () => RosterTally.instance.refresh(
            context.read<AppState>(), widget.album, widget.albumService),
        fields: {'album': Trace.id(widget.album.id)},
        endFields: (result) => {'n': result.length},
      ),
    );
    if (mounted && _memberRefresh.commit(token)) {
      setState(() {
        _members = members;
        // A removed member's filter has no avatar left to clear it
        if (_filterToken != null &&
            !members.any((m) => !m.revoked && m.memberToken == _filterToken)) {
          _filterToken = null;
        }
      });
      unawaited(_resolveMemberNames(members));
      unawaited(_reconcileTrust(members));
    }
  }

  // Display trust is separate from epoch signing authority and install blocks
  Map<String, TrustState> _trust = {};

  // Seen persistence must not fail a successful listing
  Future<void> _markSeen(int generation) async {
    try {
      await _seenStore()?.markSeen(widget.album.id, generation);
    } catch (_) {}
  }

  SeenStore? _seenStore() {
    try {
      return context.read<SeenStore>();
    } catch (_) {
      return null;
    }
  }

  IdentityTrust? _trustSvc() {
    try {
      return context.read<IdentityTrust>();
    } catch (_) {
      return null;
    }
  }

  Uint8List? _peerIk(AlbumMember m) {
    final b64 = m.profile.ikPub;
    if (b64 == null || b64.isEmpty) return null;
    try {
      final ik = base64.decode(base64.normalize(b64));
      return ik.length == 32 ? ik : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _reconcileTrust(List<AlbumMember> members) async {
    final trust = _trustSvc();
    final albumIdBytes = uuidToBytes(widget.album.id);
    if (trust == null || albumIdBytes == null) return;

    final peers = <PeerIdentity>[];
    for (final m in members) {
      if (m.revoked) continue;
      final ik = _peerIk(m);
      if (ik == null) continue;
      peers.add(PeerIdentity(memberToken: m.memberToken, ikPub: ik));
    }
    if (peers.isEmpty) return;

    // With a newer list on its way, this one may neither pin nor alarm
    final settled = _memberRefresh.settled;
    final check = settled ? trust.reconcile : trust.judge;
    try {
      final states = await check(albumIdBytes, peers,
          myMemberToken: widget.album.memberToken);
      if (mounted && !_accessLost) setState(() => _trust = states);
      // Fresh roster pins may be what a failed rotation was missing
      if (settled &&
          mounted &&
          _appState?.rotationFor(widget.album.id)?.failure ==
              RotationFailure.identityUnconfirmed) {
        unawaited(_retryRotation());
      }
    } catch (_) {
      // Trust display failures must not prevent viewing the album
    }
  }

  Future<void> _openSafetyNumber(AlbumMember m) async {
    final trust = _trustSvc();
    final albumIdBytes = uuidToBytes(widget.album.id);
    final ik = _peerIk(m);
    if (trust == null || albumIdBytes == null || ik == null) return;

    final state = _trust[m.memberToken] ?? TrustState.unverified;
    final digits =
        await trust.safetyNumber(albumId: albumIdBytes, peerIkPub: ik);
    if (!mounted) return;

    Future<void>? verifying;
    await showSecurityCode(
      context,
      name: _memberName(m),
      digits: digits,
      state: state,
      subtitle: _appState?.albumDisplayName(widget.album.id),
      face: _face(m.memberToken, _resolvedNames()[m.memberToken], 46),
      // Bind verification to the displayed key even if the roster changes
      onVerify: () {
        verifying = () async {
          try {
            await trust.markVerified(
                albumId: albumIdBytes, memberToken: m.memberToken, peerIkPub: ik);
          } on VerificationNotSaved {
            // Session trust survives, but a restart restores the alarm
          }
          await _reconcileTrust(_members);
        }();
      },
    );
    // The sheet closes before its verification writes finish
    await verifying?.catchError((_) {});
  }

  Future<void> _retryKeySync() async {
    final albumIdBytes = uuidToBytes(widget.album.id);
    if (albumIdBytes == null) return;
    EpochProcessor proc;
    try {
      proc = context.read<EpochProcessor>();
    } catch (_) {
      return;
    }
    await proc.catchUpAll([albumIdBytes]);
  }

  // Compare the failed install's signer key to prevent roster substitution
  Future<void> _verifyBlockingSigner(EpochBlocked block) async {
    final trust = _trustSvc();
    final albumIdBytes = uuidToBytes(widget.album.id);
    final ik = block.presentedIk;
    final token = block.senderToken;
    if (trust == null || albumIdBytes == null || ik == null || token == null) {
      return;
    }
    final tokenB64 = base64.encode(token);
    final name = _members
        .where((m) => m.memberToken == tokenB64)
        .map(_memberName)
        .firstOrNull;
    final digits =
        await trust.safetyNumber(albumId: albumIdBytes, peerIkPub: ik);
    if (!mounted) return;

    await showSecurityCode(
      context,
      name: name ?? 'this member',
      digits: digits,
      state: TrustState.changed,
      onVerify: () async {
        try {
          await trust.markVerified(
              albumId: albumIdBytes, memberToken: tokenB64, peerIkPub: ik);
        } on VerificationNotSaved {
          // Session only, a restart restores the alarm
        }
        // Verification permits a retry but only a successful install clears the block
        await _retryKeySync();
      },
    );
  }

  Future<void> _resolveMemberNames(List<AlbumMember> members) async {
    if (!mounted) return;
    final withCt =
        members.where((m) => (m.profile.nameCt ?? '').isNotEmpty).toList();
    if (withCt.isEmpty) return;
    final nameCache = context.read<NameCache>();
    final albumId = widget.album.id;

    // Batch cache misses to share one MK unwrap per epoch
    final fromCache = <String, ({String name, String ct})>{};
    final misses = <({String token, Uint8List tokenBytes, String nameCt})>[];
    for (final m in withCt) {
      final ct = m.profile.nameCt!;
      final cached =
          nameCache.get(NameCache.memberKey(albumId, m.memberToken), ct);
      if (cached != null) {
        fromCache[m.memberToken] = (name: cached, ct: ct);
        continue;
      }
      final Uint8List tokenBytes;
      try {
        tokenBytes = base64.decode(base64.normalize(m.memberToken));
      } catch (_) {
        continue;
      }
      misses.add((token: m.memberToken, tokenBytes: tokenBytes, nameCt: ct));
    }
    if (fromCache.isNotEmpty && mounted) {
      setState(() => _memberNames.addAll(fromCache));
    }
    if (misses.isEmpty) return;

    final albumIdBytes = uuidToBytes(albumId);
    if (albumIdBytes == null) return;
    final ks = context.read<AlbumKeyStore>();
    final resolved = await SealedName.openMemberNames(ks, albumIdBytes, misses);
    // An album wipe may finish during decryption, so reject late results
    if (!mounted || _accessLost) return;
    if (resolved.isEmpty) return;
    final ctByToken = {for (final m in misses) m.token: m.nameCt};
    final applied = <String, ({String name, String ct})>{};
    resolved.forEach((token, name) {
      final ct = ctByToken[token];
      if (ct == null) return;
      nameCache.put(NameCache.memberKey(albumId, token), name, ct);
      applied[token] = (name: name, ct: ct);
    });
    if (mounted && applied.isNotEmpty) {
      setState(() => _memberNames.addAll(applied));
    }
  }

  // Surfaced as a banner so a substituted key is noticed without tapping a chip
  List<AlbumMember> get _changedKeyMembers => _members
      .where((m) => !m.revoked && _trust[m.memberToken] == TrustState.changed)
      .toList();

  AlbumMember? get _me {
    final myToken = widget.album.memberToken;
    if (myToken == null) return null;
    for (final m in _members) {
      if (m.memberToken == myToken) return m;
    }
    return null;
  }

  // The co admin role is dormant and grants nothing
  bool get _viewerIsAdmin => _me?.role == 'admin';

  Future<void> _retryRotation() async {
    final albumIdBytes = uuidToBytes(widget.album.id);
    if (albumIdBytes == null) return;
    RotationRecoveryScheduler scheduler;
    try {
      scheduler = context.read<RotationRecoveryScheduler>();
    } catch (_) {
      return;
    }
    await scheduler.request(albumIdBytes);
  }

  Future<void> _openAddMember() async {
    final albumIdBytes = uuidToBytes(widget.album.id);
    if (albumIdBytes == null) return;
    final initiator = context.read<InviteInitiator>();
    final state = context.read<AppState>();
    final added = await AddPeopleSheet.show(
      context,
      albumId: widget.album.id,
      albumTitle: state.albumDisplayName(widget.album.id) ?? 'this album',
      members: [
        for (final a in _avatars())
          if (!a.pending) a
      ],
      myMiuchioId: state.miuchioId,
      onInvite: (miuchioId) => initiator.inviteExistingUser(
          miuchioId: miuchioId, albumId: albumIdBytes),
    );
    if (added && mounted) await _loadMembers();
  }

  Map<String, String> _resolvedNames() => {
        for (final m in _members)
          if (_memberNames[m.memberToken] case final e?
              when e.ct == m.profile.nameCt)
            m.memberToken: e.name,
      };

  // A member who has not published a name has not opened the album yet
  List<AvatarMember> _avatars() {
    final names = _resolvedNames();
    return [
      for (final m in _members)
        if (!m.revoked)
          AvatarMember(
            token: m.memberToken,
            name: names[m.memberToken],
            pending: m.profile.nameCt == null &&
                m.memberToken != widget.album.memberToken,
            self: m.memberToken == widget.album.memberToken,
            verified: _trust[m.memberToken] == TrustState.verified,
          ),
    ];
  }

  List<AvatarMember> _previewAvatars(AppState state) => [
        for (final m in widget.album.memberPreviews)
          AvatarMember(
            token: m.memberToken,
            name: state.memberDisplayName(widget.album.id, m.memberToken),
            self: m.memberToken == widget.album.memberToken,
          ),
      ];

  // A failed refresh must not blank cached rows
  final LatestOnly _feedRefresh = LatestOnly();

  Future<void> _loadMedia({int? markSeenThrough}) async {
    if (mounted && _items.isNotEmpty) {
      setState(() => _feed = AlbumFeedState.refreshing);
    }
    final token = _feedRefresh.begin();
    final span = Trace.start('album.loadMedia',
        traceId: _openTraceId, fields: {'album': Trace.id(widget.album.id)});
    try {
      final app = context.read<AppState>();
      final removals = app.removalsOf(widget.album.id);
      final items = await Trace.withId(
          _openTraceId,
          () => _media.refreshListing(app.userId, widget.album.id,
              app.mediaStamp(widget.album.id)));
      // A failed newer request must not discard this successful listing
      final current = _feedRefresh.commit(token);
      span.end(fields: {'n': items.length, 'stale': !current});
      // Writing after the album was wiped would bring its records back
      if (!current || app.removalsOf(widget.album.id) != removals) return;
      // Reconcile only from the complete server listing. The catalog refuses
      // photos already confirmed deleted
      unawaited(_reconcileLocal(items));
      if (!mounted) return;
      final hadRenderableItems = _items.isNotEmpty;
      setState(() {
        _items = items;
        if (!hadRenderableItems && items.isNotEmpty) {
          _renderSource = 'network';
        }
        _feed = items.isEmpty
            ? AlbumFeedState.confirmedEmpty
            : AlbumFeedState.showingCached;
      });
      _openLinked();
      if (_linked != null) {
        _linked = null;
        ScaffoldMessenger.of(context).showSnackBar(_note(TalkCopy.gone));
      }
      final landed = {for (final item in items) item.id};
      // Release overlays before the best effort seen write
      _uploads?.recordsLanded(widget.album.id, landed);
      if (markSeenThrough != null) {
        await _markSeen(markSeenThrough);
      }
    } catch (e) {
      span.fail(Trace.reasonOf(e), fields: {'held_items': _items.length});
      if (!mounted || !_feedRefresh.isCurrent(token)) return;
      setState(() => _feed = AlbumFeedState.staleOffline);
    }
  }

  UploadQueueModel? _uploads;
  // Mixed batches can settle again after failed items are retried
  final Map<String, int> _reconciledThrough = {};

  // Uploaders must refresh because they do not receive media_added events
  void _onUploadChange() {
    final queue = _uploads;
    if (queue == null || !mounted) return;
    for (final batch in queue.state.batches) {
      if (batch.albumId != widget.album.id) continue;
      if (!batch.settled || batch.doneCount == 0) continue;
      if ((_reconciledThrough[batch.batchId] ?? 0) >= batch.doneCount) continue;
      _reconciledThrough[batch.batchId] = batch.doneCount;
      unawaited(_loadMedia(
          markSeenThrough:
              batch.mediaGeneration > 0 ? batch.mediaGeneration : null));
    }
  }

  // Keep overlays until the refreshed records are visible
  Future<void> _dismissBatch(String batchId) async {
    _reconciledThrough.remove(batchId);
    _uploads?.requestDismiss(batchId);
    await _loadMedia();
  }

  void _onFirstThumbnailPaint() {
    if (_firstThumbnailReported) return;
    _firstThumbnailReported = true;
    _openClock.stop();
    Trace.event('album.firstThumbnailPaint', fields: {
      'tid': _openTraceId,
      'album': Trace.id(widget.album.id),
      'after_open_ms': _openClock.elapsedMilliseconds,
      'source': _renderSource,
    });
  }

  Future<void> _reconcileLocal(List<MediaRecord> items) async {
    final cache = _catalog;
    if (cache == null) return;
    try {
      await cache.reconcileAlbum(widget.album.id, items);
    } catch (_) {
      // A cache write failure must not hide a valid server response
    }
  }

  // Bounds plaintext picker copies held by one batch
  static const int _maxBatch = 30;

  bool _picking = false;

  Future<void> _pickAndUpload() async {
    final List<XFile> picked;
    // Guard only the system picker so the sheet can open it again
    if (_picking) return;
    _picking = true;
    try {
      picked = await (widget.pickImages ?? _systemPicker)(limit: _maxBatch);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(_note("Couldn't open your photos."));
      }
      return;
    } finally {
      _picking = false;
    }
    if (picked.isEmpty || !mounted) return;
    await _enqueuePicked(picked);
  }

  Future<void> _enqueuePicked(List<XFile> picked) async {
    final model = context.read<UploadQueueModel>();
    final messenger = ScaffoldMessenger.of(context);

    // Some platforms ignore the picker limit, so delete overflow copies
    final taking =
        picked.length > _maxBatch ? picked.sublist(0, _maxBatch) : picked;
    if (picked.length > taking.length) {
      unawaited(model
          .discardUnused([for (final x in picked.skip(_maxBatch)) x.path]));
    }
    final staged = await model.stage([
      for (final x in taking)
        PickedSource(path: x.path, mimeType: x.mimeType ?? 'image/jpeg'),
    ]);
    // Discard staged plaintext if the screen closed
    if (!mounted) {
      unawaited(model.discardUnused([for (final s in staged) s.path]));
      return;
    }
    model.startBatch(
      albumId: widget.album.id,
      sources: staged,
    );
    if (picked.length > _maxBatch) {
      messenger.showSnackBar(_note('Adding the first $_maxBatch. Add the rest after.'));
    }
    // The new tiles develop at the top, the pill opens the details
    if (_scroll.hasClients) {
      unawaited(_scroll.animateTo(0,
          duration: Warm.springSnappy, curve: Warm.easeOut));
    }
  }

  @override
  void dispose() {
    _appState?.removeListener(_onAppStateChange);
    _uploads?.removeListener(_onUploadChange);
    _uploads?.stopObserving(widget.album.id);
    _arrivals?.cancel();
    _removals?.cancel();
    _scroll.dispose();
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.album.id;
    // Rebuild for this album's state only, not every app wide notification
    context.select<AppState, Object>((s) => (
          s.isSyncing(id),
          s.keyBlockFor(id),
          s.rotationFor(id)?.phase,
          s.rotationFor(id)?.failure,
          s.albumDisplayName(id),
          s.hiddenMediaVersion,
          [
            for (final m in widget.album.memberPreviews)
              s.memberDisplayName(id, m.memberToken) ?? '',
          ].join('\u0000'),
        ));
    final state = _appState!;
    final syncing = state.isSyncing(widget.album.id);
    // Uploads stay blocked until catch up reaches the refused epoch
    final keyBlock = state.keyBlockFor(widget.album.id);
    final rotation = state.rotationFor(widget.album.id);
    if (_addPending && !syncing && keyBlock == null) {
      _addPending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_pickAndUpload());
      });
    }

    final memberDisplayNames = _resolvedNames();
    final title = state.albumDisplayName(widget.album.id) ?? 'Album';
    // Shelf previews reserve the roster's space to prevent a layout jump
    final loaded = _members.isNotEmpty;
    final avatars = loaded ? _avatars() : _previewAvatars(state);
    final invited = loaded ? avatars.where((a) => a.pending).length : 0;
    final visible = _visible;
    final shown = _filterToken == null
        ? visible
        : visible.where((r) => r.uploaderToken == _filterToken).toList();
    final stats = AlbumStats.of(visible,
        peopleCount: loaded
            ? avatars.length - invited
            : widget.album.activeMemberCount);

    final page = Scaffold(
      backgroundColor: Warm.ground,
      body: Stack(
        children: [
          PhotoDragSelect(
            selection: _selection,
            scroll: _scroll,
            order: () => [for (final r in _shown) r.id],
            bottomEdge:
                AlbumFoot.clearance + MediaQuery.paddingOf(context).bottom,
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverToBoxAdapter(
                  child: SafeArea(
                    bottom: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _AlbumTopRow(
                          onBack: () => Navigator.of(context).maybePop(),
                          onSelect: shown.isEmpty ? null : _startSelect,
                          onSettings: _openSettings,
                        ),
                        AlbumHeader(
                          albumId: widget.album.id,
                          title: title,
                          summary: stats.summary(invited: invited),
                          members: avatars,
                          filterToken: _filterToken,
                          filterName: _filterToken == null
                              ? null
                              : memberDisplayNames[_filterToken],
                          filterCount: shown.length,
                          onTapMember: _toggleFilter,
                          onClearFilter: () =>
                              setState(() => _filterToken = null),
                          onAdd: _viewerIsAdmin ? _openAddMember : null,
                          onPeople: _openPeople,
                          onRename: _viewerIsAdmin ? _rename : null,
                          folded: _collapsed,
                        ),
                      ],
                    ),
                  ),
                ),
                if (keyBlock != null)
                  SliverToBoxAdapter(
                    child: KeyBlockBanner(
                      block: keyBlock,
                      onVerify: () => _verifyBlockingSigner(keyBlock),
                      onRetry: _retryKeySync,
                    ),
                  ),
                if (rotation != null && keyBlock == null)
                  SliverToBoxAdapter(
                    child:
                        RotationBanner(status: rotation, onRetry: _retryRotation),
                  ),
                if (_changedKeyMembers.isNotEmpty)
                  SliverToBoxAdapter(
                    child: KeyChangeBanner(
                      members: _changedKeyMembers,
                      nameOf: _memberName,
                      onTap: _openSafetyNumber,
                    ),
                  ),
                if (syncing && _items.isNotEmpty)
                  const SliverToBoxAdapter(child: AlbumSyncingBanner()),
                if (_feed == AlbumFeedState.staleOffline && _items.isNotEmpty)
                  SliverToBoxAdapter(
                      child: AlbumStaleBanner(onRetry: () => _loadMedia())),
                Selector<UploadQueueModel, List<PendingOverlay>>(
                  selector: (_, queue) => [
                    for (final o in queue.overlaysFor(widget.album.id))
                      (id: o.id, mediaId: o.mediaId.value),
                  ],
                  shouldRebuild: (a, b) => !listEquals(a, b),
                  builder: (context, overlays, _) {
                    if (syncing && _items.isEmpty && overlays.isEmpty) {
                      return const SliverFillRemaining(
                          hasScrollBody: false, child: _SyncingPlaceholder());
                    }
                    return AlbumMediaGrid(
                      items: shown,
                      overlays: _filterToken == null ? overlays : const [],
                      state: _feed,
                      onRetry: _loadMedia,
                      traceId: _openTraceId,
                      onFirstThumbnailPaint: _onFirstThumbnailPaint,
                      onPeek: _openPeek,
                      onOpen: _openViewer,
                      selection: _selection,
                      empty: _filterToken == null
                          ? FirstPhoto(
                              batch: _maxBatch,
                              onAdd: (syncing || keyBlock != null)
                                  ? null
                                  : _pickAndUpload,
                              onInvite: _isOwner ? _openAddMember : null)
                          : FilterEmpty(
                              name: _uploaderName(_filterToken!),
                              onClear: () =>
                                  setState(() => _filterToken = null)),
                    );
                  },
                ),
                // Keep the final row above the foot bar
                const SliverToBoxAdapter(
                    child: SizedBox(height: AlbumFoot.clearance)),
              ],
            ),
          ),
          ListenableBuilder(
            listenable: _selection,
            builder: (context, _) {
              if (!_selection.active) {
                return AlbumFoot(
                  // The first photo has its own button
                  showAdd: shown.isNotEmpty ||
                      context
                          .watch<UploadQueueModel>()
                          .overlaysFor(widget.album.id)
                          .isNotEmpty,
                  onAdd: (syncing || keyBlock != null) ? null : _pickAndUpload,
                  pill: UploadPill(
                      albumId: widget.album.id,
                      onPickMore: _pickAndUpload,
                      onDismiss: _dismissBatch),
                );
              }
              final (picked, deletable) = _picked(shown);
              return SelectFoot(
                count: picked.length,
                deletable: deletable.length,
                onDelete: () => _deleteSelected(deletable, picked.length),
                onDownload: _notYet,
              );
            },
          ),
          AlbumTopBar(
            title: title,
            visible: _collapsed,
            onBack: () => Navigator.of(context).maybePop(),
            onMore: _openSettings,
          ),
          ListenableBuilder(
            listenable: _selection,
            builder: (context, _) {
              final (picked, deletable) = _picked(shown);
              final all = shown.isNotEmpty && picked.length == shown.length;
              return SelectTopBar(
                visible: _selection.active,
                count: picked.length,
                deletable: deletable.length,
                allSelected: all,
                onClose: _selection.end,
                onSelectAll: () => _selection
                    .replace(all ? const {} : {for (final r in shown) r.id}),
              );
            },
          ),
        ],
      ),
    );
    // Back leaves select mode before it leaves the album
    return ListenableBuilder(
      listenable: _selection,
      builder: (context, page) => PopScope(
        canPop: !_selection.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _selection.end();
        },
        child: page!,
      ),
      child: page,
    );
  }
}

// Lift snackbars above the foot bar
SnackBar _note(String text, {bool brief = false}) => SnackBar(
      content: Text(text),
      duration: brief ? const Duration(seconds: 1) : const Duration(seconds: 4),
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, AlbumFoot.clearance),
    );

class _AlbumTopRow extends StatelessWidget {
  final VoidCallback onBack;
  // Null while there is nothing to select
  final VoidCallback? onSelect;
  final VoidCallback onSettings;

  const _AlbumTopRow({
    required this.onBack,
    required this.onSelect,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Row(
        children: [
          AlbumIconButton(
            icon: Icons.chevron_left_rounded,
            tooltip: AlbumCopy.back,
            onTap: onBack,
          ),
          const Spacer(),
          _SelectPill(onTap: onSelect),
          const SizedBox(width: 6),
          AlbumIconButton(
            icon: Icons.settings_outlined,
            tooltip: AlbumCopy.settings,
            onTap: onSettings,
          ),
        ],
      ),
    );
  }
}

class _SelectPill extends StatelessWidget {
  final VoidCallback? onTap;

  const _SelectPill({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: AlbumCopy.selectPhotos,
      excludeSemantics: true,
      child: PressableScale(
        onTap: onTap,
        child: Container(
          key: const Key('album-select'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: Warm.groundLift,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            AlbumCopy.select,
            style: Warm.rowTitle.copyWith(
                fontSize: 13.5,
                color: onTap == null ? Warm.inkFaint : Warm.ink),
          ),
        ),
      ),
    );
  }
}

class _SyncingPlaceholder extends StatelessWidget {
  const _SyncingPlaceholder();
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(strokeWidth: 2),
          const SizedBox(height: 12),
          Text('Getting the album ready…',
              style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}
