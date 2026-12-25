import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:miuchio/data/storage/activity_store.dart';
import 'package:miuchio/domain/activity/activity_event.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/bell_glyph.dart';
import 'package:miuchio/ui/widgets/glides.dart';

import 'activity_copy.dart';
import 'activity_row.dart';

// Null when the album is not on the shelf, else whether it is still unopened
typedef ActivityShelf = bool? Function(String albumId);

const _easeOut = Cubic(0, 0, 0.58, 1);
const _easeIn = Cubic(0.42, 0, 1, 1);
const _fold = Duration(milliseconds: 230);
const _foldCurve = Cubic(0.22, 0.82, 0.3, 1);

// One page by day with one row per album. Security history trades places
// with it in the same spot
class ActivityScreen extends StatefulWidget {
  final ActivityFeed store;
  final ActivityNames names;
  final ActivityShelf shelf;
  final Future<void> Function()? refresh;
  final ActivityThumb? thumb;
  final void Function(String albumId)? onOpenAlbum;
  // Only persisted verification resolves the alerted key
  final Future<void> Function(SafetyNumberChanged event)? onCompare;
  // True once the owner deleted or kept the photo, asked about by every
  // request in the group
  final Future<bool> Function(List<RemovalRequested> group,
      {required bool delete})? onRemoval;
  final void Function(bool unread)? onUnreadChanged;
  // Background comparisons that may have changed the store
  final Stream<void>? changes;

  const ActivityScreen({
    super.key,
    required this.store,
    required this.names,
    required this.shelf,
    this.refresh,
    this.thumb,
    this.onOpenAlbum,
    this.onCompare,
    this.onRemoval,
    this.onUnreadChanged,
    this.changes,
  });

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen>
    with TickerProviderStateMixin {
  late final Glides _g = Glides(this);
  // 0 shows the timeline, 1 the security history
  late final _paneOpacity = [_g.add(1), _g.add(0)];
  late final _paneDx = [_g.add(0), _g.add(14)];
  late final _labelOpacity = [_g.add(1), _g.add(0)];
  late final _labelDy = [_g.add(0), _g.add(4)];
  final _scrolls = [ScrollController(), ScrollController()];

  bool _security = false;
  List<StoredActivity> _rows = const [];
  bool _loading = true;
  StreamSubscription<void>? _changed;
  // Only the newest read may land, a slow earlier one must not undo it
  int _reads = 0;
  // Photos whose Delete or Keep is still in flight
  final Set<String> _answering = {};

  @override
  void initState() {
    super.initState();
    _load();
    _changed = widget.changes?.listen((_) => unawaited(_reread()));
  }

  @override
  void dispose() {
    _changed?.cancel();
    _g.dispose();
    for (final s in _scrolls) {
      s.dispose();
    }
    super.dispose();
  }

  void _swap() {
    setState(() => _security = !_security);
    final still = MediaQuery.disableAnimationsOf(context);
    Duration d(int ms) => still ? Duration.zero : Duration(milliseconds: ms);
    for (final i in [0, 1]) {
      final on = (i == 1) == _security;
      final side = i == 0 ? -14.0 : 14.0;
      _paneOpacity[i].to(on ? 1 : 0, d(on ? 150 : 105),
          delay: on ? d(65) : Duration.zero, curve: on ? _easeOut : _easeIn);
      _paneDx[i].to(on ? 0 : side, d(on ? 235 : 160),
          curve: on ? const Cubic(0.22, 0.75, 0.25, 1) : _easeIn);
      // The Security label shows on the timeline, Activity on security
      final label = (i == 0) != _security;
      _labelOpacity[i].to(label ? 1 : 0, d(label ? 135 : 80),
          delay: label ? d(60) : Duration.zero,
          curve: label ? _easeOut : _easeIn);
      _labelDy[i].to(label ? 0 : (i == 0 ? -4 : 4), d(label ? 210 : 150),
          curve: label ? const Cubic(0.2, 0.8, 0.25, 1) : _easeIn);
    }
  }

  void _back() => _security ? _swap() : Navigator.of(context).maybePop();

  Future<void> _seen(List<String> ids) async {
    final fresh = ids.toSet();
    if (fresh.isEmpty) return;
    setState(() {
      _rows = [
        for (final r in _rows)
          fresh.contains(r.event.id) && !r.seen
              ? StoredActivity(
                  event: r.event, seen: true, dismissed: r.dismissed)
              : r,
      ];
    });
    widget.onUnreadChanged?.call(_rows.any((r) => !r.seen));
    await widget.store.markSeen(fresh);
  }

  Future<void> _load() async {
    try {
      await widget.refresh?.call();
    } catch (_) {
      // Show stored activity even if refresh fails
    }
    if (!mounted) return;
    await _reread();
    if (mounted) widget.onUnreadChanged?.call(_rows.any((r) => !r.seen));
  }

  Future<void> _reread() async {
    final ticket = ++_reads;
    final rows = await widget.store.read();
    if (!mounted || ticket != _reads) return;
    setState(() {
      _rows = rows;
      _loading = false;
    });
  }

  Future<void> _compare(SafetyNumberChanged e) async {
    await widget.onCompare?.call(e);
    if (mounted) await _reread();
  }

  Future<void> _answer(List<RemovalRequested> group, bool delete) async {
    final photo = _photoKey(group.first);
    if (!_answering.add(photo)) return;
    setState(() {});
    try {
      final answered = await widget.onRemoval?.call(group, delete: delete);
      if (answered != true || !mounted) return;
      await _reread();
      if (mounted) widget.onUnreadChanged?.call(_rows.any((r) => !r.seen));
    } finally {
      _answering.remove(photo);
      if (mounted) setState(() {});
    }
  }

  void _go(ActivityEvent e) {
    if (e is SafetyNumberChanged && !e.verified) {
      unawaited(_compare(e));
      return;
    }
    if (widget.shelf(e.albumId) != null) widget.onOpenAlbum?.call(e.albumId);
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final gutter = MediaQuery.sizeOf(context).width <= 365 ? 23.0 : 34.0;
    final alarm = _rows.any((r) => _unverified(r.event));
    final panes = [
      for (final i in [0, 1])
        RepaintBoundary(
          child: _Pane(
            controller: _scrolls[i],
            security: i == 1,
            live: (i == 1) == _security,
            loading: _loading,
            rows: _rows,
            gutter: gutter,
            names: widget.names,
            shelf: widget.shelf,
            thumb: widget.thumb,
            onGo: _go,
            onCompare: (e) => unawaited(_compare(e)),
            onRemoval: (e, delete) => unawaited(_answer(e, delete)),
            answering: _answering,
            onSeen: _seen,
          ),
        ),
    ];

    return PopScope(
      canPop: !_security,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _swap();
      },
      child: Scaffold(
        backgroundColor: Warm.ground,
        body: DecoratedBox(
          decoration: const BoxDecoration(gradient: Warm.acGround),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(gutter - 7, top + 6, gutter, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Semantics(
                      button: true,
                      label: ActivityCopy.back,
                      child: GestureDetector(
                        key: const ValueKey('activity-back'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _back,
                        child: const SizedBox.square(
                          dimension: 40,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Icon(Icons.chevron_left_rounded,
                                size: 28, color: Warm.ink),
                          ),
                        ),
                      ),
                    ),
                    ActivityPress(
                      label: _security
                          ? ActivityCopy.activity
                          : ActivityCopy.security,
                      onTap: _swap,
                      // Both targets stay painted, so their text would join
                      // the label as "Security Activity"
                      child: ExcludeSemantics(
                        child: AnimatedBuilder(
                          animation: _g,
                          builder: (_, __) => _Switch(
                            alarm: alarm,
                            opacity: [for (final o in _labelOpacity) o.value],
                            dy: [for (final y in _labelDy) y.value],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ClipRect(
                  child: Stack(children: [
                    for (final i in [0, 1])
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: (i == 1) != _security,
                          child: ExcludeSemantics(
                            excluding: (i == 1) != _security,
                            child: AnimatedBuilder(
                              animation: _g,
                              builder: (_, child) => Opacity(
                                opacity: _paneOpacity[i].value,
                                child: Transform.translate(
                                  offset: Offset(_paneDx[i].value, 0),
                                  child: child,
                                ),
                              ),
                              child: panes[i],
                            ),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Security and Activity in one spot, the one you would go to showing
class _Switch extends StatelessWidget {
  final bool alarm;
  final List<double> opacity;
  final List<double> dy;

  const _Switch({required this.alarm, required this.opacity, required this.dy});

  @override
  Widget build(BuildContext context) {
    Widget target(int i, List<Widget> children) => IgnorePointer(
          child: Opacity(
            opacity: opacity[i],
            child: Transform.translate(
              offset: Offset(0, dy[i]),
              child: Row(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        );
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 82),
      child: SizedBox(
        height: 44,
        child: DefaultTextStyle(
          style: Warm.acSwitch,
          child: Stack(
            alignment: Alignment.centerRight,
            children: [
              target(0, [
                const Icon(Icons.lock_outline_rounded,
                    size: 15, color: Color(0xFF65594F)),
                const SizedBox(width: 6),
                const Text(ActivityCopy.security),
                if (alarm) ...[
                  const SizedBox(width: 7),
                  Container(
                    key: const ValueKey('security-alarm'),
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                        color: Warm.warn, shape: BoxShape.circle),
                  ),
                ],
              ]),
              target(1, [
                const BellGlyph(size: 15, color: Color(0xFF65594F)),
                const SizedBox(width: 6),
                const Text(ActivityCopy.activity),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pane extends StatelessWidget {
  final ScrollController controller;
  final bool security;
  final bool live;
  final bool loading;
  final List<StoredActivity> rows;
  final double gutter;
  final ActivityNames names;
  final ActivityShelf shelf;
  final ActivityThumb? thumb;
  final void Function(ActivityEvent e) onGo;
  final void Function(SafetyNumberChanged e) onCompare;
  final void Function(List<RemovalRequested> group, bool delete) onRemoval;
  final Set<String> answering;
  final void Function(List<String> ids) onSeen;

  const _Pane({
    required this.controller,
    required this.security,
    required this.live,
    required this.loading,
    required this.rows,
    required this.gutter,
    required this.names,
    required this.shelf,
    required this.thumb,
    required this.onGo,
    required this.onCompare,
    required this.onRemoval,
    required this.answering,
    required this.onSeen,
  });

  Widget _seen(List<StoredActivity> of, Widget child) => _Seen(
        ids: [
          for (final r in of)
            if (!r.seen) r.event.id
        ],
        live: live,
        onSeen: onSeen,
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final alarms = security
        ? [
            for (final r in rows)
              if (_unverified(r.event)) r
          ]
        : const <StoredActivity>[];
    // Answered on the spot, so they sit above the days rather than in them,
    // one card per photo however many asked
    final requests = security
        ? const <List<StoredActivity>>[]
        : _groupBy(
            [
              for (final r in rows)
                if (r.event is RemovalRequested &&
                    shelf(r.event.albumId) != null)
                  r
            ],
            (r) => _photoKey(r.event as RemovalRequested),
          ).map((g) => g.$2).toList();
    final rest = [
      for (final r in rows)
        if (!alarms.contains(r) &&
            r.event is! RemovalRequested &&
            (security
                ? r.event.lane == ActivityLane.security
                : r.event is! SafetyNumberChanged))
          r
    ];
    final days = _groupBy(rest, (r) => dayLabel(r.event.at));

    return CustomScrollView(
      controller: controller,
      physics:
          const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 16, gutter, 55),
          sliver: SliverList.list(children: [
            Text(
                security ? ActivityCopy.securityHistory : ActivityCopy.activity,
                style: Warm.acTitle),
            if (security) ...[
              const SizedBox(height: 9),
              Text(ActivityCopy.securityLead, style: Warm.acExplain),
            ],
            AnimatedSwitcher(
              duration: _fold,
              switchInCurve: _foldCurve,
              switchOutCurve: _foldCurve,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SizeTransition(
                    sizeFactor: a,
                    alignment: Alignment.topCenter,
                    child: child),
              ),
              child: Column(
                key: ValueKey([...alarms, ...requests.expand((g) => g)]
                    .map((r) => r.event.id)
                    .join()),
                children: [
                  for (final r in alarms)
                    _seen(
                        [r],
                        _Alarm(
                          event: r.event as SafetyNumberChanged,
                          names: names,
                          onCompare: onCompare,
                        )),
                  for (final g in requests)
                    _seen(
                        g,
                        _Request(
                          group: [for (final r in g) r.event as RemovalRequested],
                          names: names,
                          thumb: thumb,
                          busy: answering.contains(
                              _photoKey(g.first.event as RemovalRequested)),
                          onAnswer: onRemoval,
                        )),
                ],
              ),
            ),
            for (var d = 0; d < days.length; d++)
              security
                  ? _securityDay(days[d].$1, days[d].$2, d == 0)
                  : _timelineDay(context, days[d].$1, days[d].$2, d == 0),
            if (!loading &&
                rest.isEmpty &&
                alarms.isEmpty &&
                requests.isEmpty) ...[
              const SizedBox(height: 9),
              Text(ActivityCopy.empty, style: Warm.acExplain),
            ],
          ]),
        ),
      ],
    );
  }

  Widget _securityDay(String day, List<StoredActivity> of, bool first) {
    final head = Padding(
      padding: EdgeInsets.only(top: first ? 24 : 19, bottom: 4),
      child: Text(day, style: Warm.acSecurityDay),
    );
    return Container(
      margin: EdgeInsets.only(top: first ? 0 : 9),
      decoration: first
          ? null
          : const BoxDecoration(
              border: Border(
                  top: BorderSide(color: Color(0x1A3B281E), width: 0.6))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          for (final r in of) _seen([r], _item(r.event)),
        ],
      ),
    );
  }

  Widget _timelineDay(
      BuildContext context, String day, List<StoredActivity> of, bool first) {
    final narrow = MediaQuery.sizeOf(context).width <= 360;
    return Padding(
      padding: EdgeInsets.only(top: first ? 33 : 23),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Text(day, style: Warm.acDay),
              const SizedBox(width: 14),
              const Expanded(
                child: SizedBox(
                    height: 1, child: ColoredBox(color: Color(0x143B281E))),
              ),
            ]),
          ),
          for (final (albumId, list) in _groupBy(of, (r) => r.event.albumId))
            // An album not yet opened shows only that you were invited, so
            // only the invitation counts as read
            _seen(
                shelf(albumId) == true
                    ? [
                        for (final r in list)
                          if (r.event is InvitedToAlbum) r
                      ]
                    : list, () {
              final gated = shelf(albumId);
              if (gated == null) return _item(list.first.event);
              final photos = [
                for (final r in list)
                  if (r.event case final PhotosAdded p) p
              ];
              final pending = [
                for (final r in list)
                  if (r.event case MemberLeft(rotationPending: true)) r.event
              ];
              return ActivityPress(
                label: names.albumTitle(albumId),
                onTap: () => onGo(list.first.event),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 74),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    child: Row(children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(names.albumTitle(albumId),
                                style: _albumStyle(context)),
                            const SizedBox(height: 5),
                            Text(
                              gated
                                  ? ActivityCopy.invitation
                                  : list
                                      .map((r) => saidFor(r.event, names))
                                      .join(' · '),
                              style: _saidStyle(context),
                            ),
                            for (final e in pending) ...[
                              const SizedBox(height: 5),
                              Text(lineFor(e, names).aside ?? '',
                                  style: _saidStyle(context)),
                            ],
                          ],
                        ),
                      ),
                      SizedBox(width: narrow ? 9 : 14),
                      if (gated)
                        const ActivityPill(ActivityCopy.review, large: true)
                      else if (photos.isNotEmpty)
                        ActivityShots(
                          previews: [for (final p in photos) ...p.previews],
                          total: photos.fold(0, (n, p) => n + p.count),
                          thumb: thumb,
                        ),
                    ]),
                  ),
                ),
              );
            }()),
        ],
      ),
    );
  }

  static TextStyle _albumStyle(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= 365
          ? Warm.acAlbum.copyWith(fontSize: 15)
          : Warm.acAlbum;

  static TextStyle _saidStyle(BuildContext context) =>
      MediaQuery.sizeOf(context).width <= 365
          ? Warm.acSaid.copyWith(fontSize: 12.5)
          : Warm.acSaid;

  Widget _item(ActivityEvent e) {
    final gated = shelf(e.albumId);
    final onShelf = gated != null;
    if (e is InvitedToAlbum) {
      final title = names.albumTitle(e.albumId);
      return ActivityItem(
        line: LineCopy(
          lead: title,
          rest: '',
          where: gated == true
              ? ActivityCopy.invitation
              : onShelf
                  ? ActivityCopy.onShelf
                  : ActivityCopy.offShelf,
        ),
        face: _face(e),
        pill: onShelf
            ? (gated == true ? ActivityCopy.review : ActivityCopy.open)
            : null,
        onTap: onShelf ? () => onGo(e) : null,
      );
    }
    final previews = e is PhotosAdded && onShelf && gated == false
        ? ActivityShots(
            previews: e.previews,
            total: math.max(e.count, e.previews.length),
            thumb: thumb,
          )
        : null;
    return ActivityItem(
      line: lineFor(e, names),
      face: _face(e),
      note: e is RemovedFromAlbum ? removedNote : null,
      shots: previews,
      onTap: onShelf ? () => onGo(e) : null,
    );
  }

  ActivityFace _face(ActivityEvent e) {
    final token = _personToken(e);
    return ActivityFace(
      albumId: e.albumId,
      name: token == null ? null : names.memberName(e.albumId, token),
      token: token,
      glyph: token == null ? _glyph(e) : null,
      mark: token != null && e is! PhotosAdded ? _mark(e) : null,
      markWarn: e is SafetyNumberChanged && !e.verified,
    );
  }
}

class _Alarm extends StatelessWidget {
  final SafetyNumberChanged event;
  final ActivityNames names;
  final void Function(SafetyNumberChanged e) onCompare;

  const _Alarm(
      {required this.event, required this.names, required this.onCompare});

  @override
  Widget build(BuildContext context) {
    final who = names.memberName(event.albumId, event.peerToken);
    return Container(
      margin: const EdgeInsets.only(top: 20, bottom: 1),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment(-0.5, -0.87),
          end: Alignment(0.5, 0.87),
          colors: [Color(0xFFF5E9DD), Color(0xFFF3E9DF)],
        ),
        borderRadius: BorderRadius.circular(19),
        border: Border.all(
            color: const Color(0x16743609),
            width: 0.6,
            strokeAlign: BorderSide.strokeAlignInside),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.gpp_maybe_outlined,
                size: 21, color: Color(0xFF693F2E)),
            const SizedBox(width: 7),
            Expanded(
              child:
                  Text(ActivityCopy.codeChanged(who), style: Warm.acAlarmWho),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.only(left: 28, top: 2),
            child: Text(
                '${names.albumTitle(event.albumId)} · ${dayLabel(event.at)}',
                style: Warm.acAlarmWhere),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Text(ActivityCopy.compareBody(who), style: Warm.acAlarmBody),
          ),
          ActivityPress(
            label: ActivityCopy.compare,
            onTap: () => onCompare(event),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 17),
              decoration: BoxDecoration(
                color: Warm.cta,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Center(
                widthFactor: 1,
                child: Text(ActivityCopy.compare, style: Warm.acAction),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Request extends StatelessWidget {
  final List<RemovalRequested> group;
  final ActivityNames names;
  final ActivityThumb? thumb;
  final bool busy;
  final void Function(List<RemovalRequested> group, bool delete) onAnswer;

  const _Request({
    required this.group,
    required this.names,
    required this.thumb,
    required this.busy,
    required this.onAnswer,
  });

  @override
  Widget build(BuildContext context) {
    final event = group.first;
    final line = requestLine(group, names);
    final t = thumb;
    Widget button(String label, bool delete, Color fill, TextStyle style) =>
        ActivityPress(
          label: label,
          onTap: busy ? null : () => onAnswer(group, delete),
          child: Container(
            key: ValueKey('request-${delete ? 'delete' : 'keep'}'),
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 17),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Center(widthFactor: 1, child: Text(label, style: style)),
          ),
        );
    return Container(
      margin: const EdgeInsets.only(top: 20, bottom: 1),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF3ECE3),
        borderRadius: BorderRadius.circular(19),
        border: Border.all(
            color: const Color(0x163B281E),
            width: 0.6,
            strokeAlign: BorderSide.strokeAlignInside),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox.square(
                dimension: 52,
                child: ColoredBox(
                  color: const Color(0xFFEBE5DB),
                  child: t == null ? null : t(event.record),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(TextSpan(children: [
                    TextSpan(text: line.lead, style: Warm.acLead),
                    TextSpan(text: line.rest, style: Warm.acLine),
                  ])),
                  const SizedBox(height: 2),
                  Text('${line.where} · ${dayLabel(event.at)}',
                      style: Warm.acMuted),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            button(ActivityCopy.deletePhoto, true, Warm.cta, Warm.acAction),
            const SizedBox(width: 8),
            button(ActivityCopy.keepPhoto, false, const Color(0xFFEAE3DA),
                Warm.acPill),
          ]),
        ],
      ),
    );
  }
}

// Marks its events read once most of it has stayed in view for a moment,
// and only while its pane is the one showing
class _Seen extends StatefulWidget {
  final List<String> ids;
  final bool live;
  final void Function(List<String> ids) onSeen;
  final Widget child;

  const _Seen({
    required this.ids,
    required this.live,
    required this.onSeen,
    required this.child,
  });

  @override
  State<_Seen> createState() => _SeenState();
}

class _SeenState extends State<_Seen> {
  Timer? _timer;
  ScrollPosition? _position;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_check);
      _position = position?..addListener(_check);
    }
    _later();
  }

  @override
  void didUpdateWidget(covariant _Seen old) {
    super.didUpdateWidget(old);
    _later();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _position?.removeListener(_check);
    super.dispose();
  }

  void _later() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());

  void _check() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    final view =
        Scrollable.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    var shown = false;
    if (widget.live &&
        widget.ids.isNotEmpty &&
        box != null &&
        view != null &&
        box.hasSize &&
        view.hasSize &&
        box.size.height > 0) {
      final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
      final visible =
          math.min(top + box.size.height, view.size.height) - math.max(top, 0);
      shown = visible / box.size.height >= 0.55;
    }
    if (!shown) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer(const Duration(milliseconds: 650), () {
        if (mounted) widget.onSeen(widget.ids);
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

bool _unverified(ActivityEvent e) => e is SafetyNumberChanged && !e.verified;

List<(K, List<T>)> _groupBy<K, T>(List<T> list, K Function(T) key) {
  final out = <(K, List<T>)>[];
  final at = <K, List<T>>{};
  for (final t in list) {
    final k = key(t);
    final into = at[k];
    if (into != null) {
      into.add(t);
    } else {
      final fresh = [t];
      at[k] = fresh;
      out.add((k, fresh));
    }
  }
  return out;
}

String _photoKey(RemovalRequested e) => '${e.albumId}:${e.mediaId}';

String? _personToken(ActivityEvent e) => switch (e) {
      SafetyNumberChanged() => e.peerToken,
      MemberJoined() => e.memberToken,
      CoverChanged() => e.setBy,
      MemberLeft() => e.memberToken,
      PhotosAdded() => e.uploaderToken,
      _ => null,
    };

// What happened, as a small mark on the face, since the person is the face
IconData? _mark(ActivityEvent e) => switch (e) {
      MemberJoined() => Icons.person_add_alt_rounded,
      MemberLeft() => Icons.logout_rounded,
      CoverChanged() => Icons.photo_outlined,
      SafetyNumberChanged() => Icons.fingerprint_rounded,
      _ => null,
    };

// Events about you have no face, so their glyph stands in for one
IconData? _glyph(ActivityEvent e) => switch (e) {
      OwnerChanged() => Icons.verified_user_outlined,
      InvitedToAlbum() => Icons.photo_album_outlined,
      RemovedFromAlbum() => Icons.block_rounded,
      PhotosRemovedByOwner() => Icons.delete_outline_rounded,
      _ => null,
    };
