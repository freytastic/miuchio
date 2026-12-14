import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'package:miuchio/diagnostics/debug_log.dart';
import 'package:miuchio/diagnostics/debug_log_export.dart';
import 'package:miuchio/ui/settings/debug_log_copy.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/count_filter.dart';
import 'package:miuchio/ui/widgets/panel.dart';
import 'package:miuchio/ui/widgets/pressable_scale.dart';
import 'package:miuchio/ui/widgets/warm_button.dart';

const _page = 5;

TextStyle _mono(double size, double height, Color color) => TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const ['Menlo', 'Courier'],
      fontSize: size,
      height: height,
      color: color,
    );

// Five at a time, newest first. A tap opens the raw line
class DebugLogPage extends StatefulWidget {
  const DebugLogPage({super.key});

  @override
  State<DebugLogPage> createState() => _DebugLogPageState();
}

class _DebugLogPageState extends State<DebugLogPage> {
  final _scroll = ScrollController();
  bool _problems = false;
  int _at = 0;
  DebugEntry? _open;

  @override
  void initState() {
    super.initState();
    DebugLog.changes.addListener(_changed);
  }

  @override
  void dispose() {
    DebugLog.changes.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _go(int page) {
    setState(() {
      _at = page;
      _open = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  List<DebugEntry> _shown(List<DebugEntry> all) => [
        for (final e in all.reversed)
          if (!_problems || e.level != DebugLevel.info) e
      ];

  Future<void> _options(List<DebugEntry> all, List<DebugEntry> shown) =>
      showPanel<void>(
        context,
        (_) => _OptionsPanel(
          all: all.length,
          // The export reads oldest first
          shown: shown.reversed.toList(),
          problems: _problems,
          onCleared: () {
            setState(() => _problems = false);
            _go(0);
          },
        ),
      );

  Future<void> _jump(List<DebugEntry> shown, int pages) async {
    final to = await showPanel<int>(
      context,
      (_) => _JumpPanel(
        shown: shown,
        pages: pages,
        at: _at,
        day: (e) => _dayLabel(context, e.last, DateTime.now()),
      ),
    );
    if (to != null && mounted) _go(to);
  }

  @override
  Widget build(BuildContext context) {
    final all = DebugLog.entries;
    final bad = all.where((e) => e.level != DebugLevel.info).length;
    final shown = _shown(all);
    final pages = (shown.length / _page).ceil();
    // New entries or a clear can leave the page past the end
    final at = pages == 0 ? 0 : _at.clamp(0, pages - 1);
    final from = at * _page;
    final rows = shown.skip(from).take(_page).toList();
    final now = DateTime.now();
    final bottom = MediaQuery.paddingOf(context).bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Warm.overlayOnGround,
      child: Scaffold(
        backgroundColor: Warm.ground,
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Warm.groundLift, Warm.ground],
              stops: [0, 0.45],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(35, 16, 35, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Transform.translate(
                      offset: const Offset(-8, 0),
                      child: SizedBox(
                        width: double.infinity,
                        child: Row(children: [
                          const WarmBack(),
                          const Spacer(),
                          Transform.translate(
                            offset: const Offset(16, 0),
                            child: _More(onTap: () => _options(all, shown)),
                          ),
                        ]),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(DebugLogCopy.title, style: Warm.logTitle),
                    const SizedBox(height: 6),
                    Text(DebugLogCopy.lead, style: Warm.logLead),
                    CountFilter(
                      label: DebugLogCopy.entriesLabel,
                      total: all.length,
                      subset: DebugLogCopy.problems,
                      count: bad,
                      filtered: _problems,
                      onChanged: (v) {
                        setState(() => _problems = v);
                        _go(0);
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: _scroll,
                  physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics()),
                  padding: EdgeInsets.fromLTRB(
                      33, 0, 33, 22 + (pages > 1 ? 0 : bottom)),
                  children: [
                    if (rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 50),
                        child: Text(
                            _problems
                                ? DebugLogCopy.problemsEmpty
                                : DebugLogCopy.empty,
                            textAlign: TextAlign.center,
                            style: Warm.logLead.copyWith(fontSize: 15)),
                      ),
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i == 0 ||
                          _dayLabel(context, rows[i - 1].last, now) !=
                              _dayLabel(context, rows[i].last, now))
                        _Day(_dayLabel(context, rows[i].last, now)),
                      _EntryRow(
                        entry: rows[i],
                        open: identical(_open, rows[i]),
                        onTap: () => setState(() =>
                            _open = identical(_open, rows[i]) ? null : rows[i]),
                      ),
                    ],
                  ],
                ),
              ),
              if (pages > 1)
                _Pages(
                  label: DebugLogCopy.range(
                      from + 1, from + rows.length, shown.length),
                  onNewer: at == 0 ? null : () => _go(at - 1),
                  onOlder: at == pages - 1 ? null : () => _go(at + 1),
                  onJump: () => _jump(shown, pages),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

String _dayLabel(BuildContext context, DateTime t, DateTime now) {
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return MaterialLocalizations.of(context).formatShortMonthDay(t);
}

String _clock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _More extends StatelessWidget {
  final VoidCallback onTap;

  const _More({required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: DebugLogCopy.options,
        child: PressableScale(
          onTap: onTap,
          child: SizedBox.square(
            dimension: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 3; i++) ...[
                  if (i > 0) const SizedBox(width: 3),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: const BoxDecoration(
                        color: Warm.ink, shape: BoxShape.circle),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
}

class _Day extends StatelessWidget {
  final String label;

  const _Day(this.label);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: Row(children: [
          Text(label, style: Warm.logDay),
          const SizedBox(width: 14),
          const Expanded(child: Divider(height: 1, color: Warm.inkGhost)),
        ]),
      );
}

class _EntryRow extends StatelessWidget {
  final DebugEntry entry;
  final bool open;
  final VoidCallback onTap;

  const _EntryRow({
    required this.entry,
    required this.open,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final cause = DebugLogCopy.cause(e);
    final start = _clock(e.first);
    final end = _clock(e.last);
    final span = start == end ? start : '$start to $end';
    final when = e.count > 1 ? '$span · ${DebugLogCopy.times(e.count)}' : start;
    return Semantics(
      button: true,
      expanded: open,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Mark(e.level),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(DebugLogCopy.headline(e), style: Warm.logHead),
                    if (cause != null) ...[
                      const SizedBox(height: 4),
                      Text(cause, style: Warm.logCause),
                    ],
                    const SizedBox(height: 4),
                    Text(when, style: Warm.logWhen),
                    if (open)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECE6DD),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: SelectableText(debugLine(e),
                            style: _mono(12, 1.6, const Color(0xFF534337))),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 11),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.ease,
                  child: const Icon(Icons.chevron_right_rounded,
                      size: 17, color: Warm.inkSoft),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  final DebugLevel level;

  const _Mark(this.level);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: switch (level) {
        DebugLevel.info => 'Info',
        DebugLevel.warn => 'Warning',
        DebugLevel.error => 'Error',
      },
      child: SizedBox(
        width: 17,
        height: 19,
        child: Center(
          child: switch (level) {
            DebugLevel.info => Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                    color: Color(0xFFB2A89C), shape: BoxShape.circle),
              ),
            DebugLevel.warn => const Icon(Icons.error_outline_rounded,
                size: 17, color: Color(0xFF99622D)),
            DebugLevel.error => const Icon(Icons.error_rounded,
                size: 17, color: Color(0xFFB1432B)),
          },
        ),
      ),
    );
  }
}

class _Pages extends StatelessWidget {
  final String label;
  final VoidCallback? onNewer;
  final VoidCallback? onOlder;
  final VoidCallback onJump;

  const _Pages({
    required this.label,
    required this.onNewer,
    required this.onOlder,
    required this.onJump,
  });

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    Widget step(String text, IconData icon, VoidCallback? onTap,
            {required bool lead}) =>
        Opacity(
          opacity: onTap == null ? 0.38 : 1,
          child: PressableScale(
            onTap: onTap,
            child: SizedBox(
              height: 44,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (lead) Icon(icon, size: 18, color: Warm.ink),
                if (lead) const SizedBox(width: 2),
                Text(text, style: Warm.logPage),
                if (!lead) const SizedBox(width: 2),
                if (!lead) Icon(icon, size: 18, color: Warm.ink),
              ]),
            ),
          ),
        );
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 25),
      padding: EdgeInsets.only(top: 10, bottom: bottom < 16 ? 16 : bottom),
      decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Warm.inkGhost))),
      child: Row(children: [
        step(DebugLogCopy.newer, Icons.chevron_left_rounded, onNewer,
            lead: true),
        const Spacer(),
        Semantics(
          button: true,
          label: DebugLogCopy.jumpLabel,
          child: PressableScale(
            onTap: onJump,
            child: Container(
              height: 35,
              padding: const EdgeInsets.only(left: 14, right: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFEBE5DC),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(label,
                    style: Warm.logPage.copyWith(
                        fontSize: 13,
                        fontFeatures: const [FontFeature.tabularFigures()])),
                const SizedBox(width: 2),
                const RotatedBox(
                  quarterTurns: 1,
                  child: Icon(Icons.chevron_right_rounded,
                      size: 15, color: Warm.ink),
                ),
              ]),
            ),
          ),
        ),
        const Spacer(),
        step(DebugLogCopy.older, Icons.chevron_right_rounded, onOlder,
            lead: false),
      ]),
    );
  }
}

enum _Step { options, share, clear }

class _OptionsPanel extends StatefulWidget {
  final int all;
  final List<DebugEntry> shown;
  final bool problems;
  final VoidCallback onCleared;

  const _OptionsPanel({
    required this.all,
    required this.shown,
    required this.problems,
    required this.onCleared,
  });

  @override
  State<_OptionsPanel> createState() => _OptionsPanelState();
}

class _OptionsPanelState extends State<_OptionsPanel> {
  _Step _step = _Step.options;
  String? _text;
  bool _failed = false;

  Future<void> _review() async {
    setState(() {
      _failed = false;
      _step = _Step.share;
    });
    final device = await DeviceSummary.load();
    if (!mounted) return;
    setState(() =>
        _text = buildDebugLogExport(widget.shown, device, now: DateTime.now()));
  }

  // Shares exactly the text on screen
  Future<void> _share(BuildContext anchor) async {
    final text = _text;
    if (text == null) return;
    setState(() => _failed = false);
    final navigator = Navigator.of(context);
    // iPad anchors the share popover to the button
    final box = anchor.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        subject: DebugLogCopy.shareSubject,
        sharePositionOrigin:
            box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
      if (mounted) navigator.pop();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _clear() async {
    final navigator = Navigator.of(context);
    await DebugLog.clear();
    widget.onCleared();
    if (mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final h2 = Warm.axTitle.copyWith(fontSize: 20);
    return PanelBody(
      step: _step,
      onBack: _step == _Step.options
          ? null
          : () => setState(() => _step = _Step.options),
      child: switch (_step) {
        _Step.options => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(DebugLogCopy.optionsTitle,
                  textAlign: TextAlign.center, style: h2),
              Padding(
                padding: const EdgeInsets.only(top: 9, bottom: 17),
                child: Text(DebugLogCopy.limits,
                    textAlign: TextAlign.center, style: Warm.axCopy),
              ),
              _Option(
                icon: Icons.ios_share_rounded,
                label: widget.problems
                    ? DebugLogCopy.shareProblems
                    : DebugLogCopy.shareLog,
                onTap: widget.shown.isEmpty ? null : _review,
              ),
              const Divider(height: 1, color: Warm.axLine),
              _Option(
                icon: Icons.delete_outline_rounded,
                label: DebugLogCopy.clearAll,
                red: true,
                onTap: widget.all == 0
                    ? null
                    : () => setState(() => _step = _Step.clear),
              ),
            ],
          ),
        _Step.share => Padding(
            padding: const EdgeInsets.only(top: 36),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(DebugLogCopy.reviewTitle,
                    textAlign: TextAlign.center, style: h2),
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Text(
                      DebugLogCopy.reviewBody(
                          widget.shown.length, widget.problems),
                      textAlign: TextAlign.center,
                      style: Warm.axCopy),
                ),
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 16),
                  constraints: BoxConstraints(
                      maxHeight: (MediaQuery.sizeOf(context).height * 0.38)
                          .clamp(0, 320)),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECE6DD),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: _text == null
                          ? const SizedBox(height: 40)
                          : SelectableText(_text!,
                              style: _mono(12, 1.6, const Color(0xFF534337))),
                    ),
                  ),
                ),
                if (_failed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 17),
                    child: Text(DebugLogCopy.shareFailed,
                        textAlign: TextAlign.center,
                        style: Warm.axCopy.copyWith(color: Warm.axDanger)),
                  ),
                Builder(
                  builder: (anchor) => PanelButton(DebugLogCopy.share,
                      buttonKey: const Key('log-share'),
                      onTap: _text == null ? null : () => _share(anchor)),
                ),
              ],
            ),
          ),
        _Step.clear => Padding(
            padding: const EdgeInsets.only(top: 36),
            child: Column(children: [
              Text(DebugLogCopy.clearTitle,
                  textAlign: TextAlign.center, style: h2),
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Text(DebugLogCopy.clearBody(widget.all),
                    textAlign: TextAlign.center, style: Warm.axCopy),
              ),
              PanelActions(
                quiet: DebugLogCopy.cancel,
                onQuiet: () => Navigator.of(context).pop(),
                main: DebugLogCopy.clear,
                mainKey: const Key('log-clear'),
                onMain: _clear,
              ),
            ]),
          ),
      },
    );
  }
}

class _Option extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool red;
  final VoidCallback? onTap;

  const _Option({
    required this.icon,
    required this.label,
    this.red = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = red ? Warm.axDanger : Warm.ink;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: PanelTap(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 13),
            Expanded(
              child: Text(label,
                  style: Warm.axRowTitle.copyWith(fontSize: 15, color: color)),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 17, color: Warm.axMuted),
          ]),
        ),
      ),
    );
  }
}

// Pops the chosen page. A list when it fits, a slider past seven pages
class _JumpPanel extends StatefulWidget {
  final List<DebugEntry> shown;
  final int pages;
  final int at;
  final String Function(DebugEntry) day;

  const _JumpPanel({
    required this.shown,
    required this.pages,
    required this.at,
    required this.day,
  });

  @override
  State<_JumpPanel> createState() => _JumpPanelState();
}

class _JumpPanelState extends State<_JumpPanel> {
  late int _seek = widget.at;

  String _span(int i) => DebugLogCopy.span(
      i * _page + 1, ((i + 1) * _page).clamp(0, widget.shown.length));

  @override
  Widget build(BuildContext context) {
    final n = widget.shown.length;
    final height = MediaQuery.sizeOf(context).height;
    return PanelBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(DebugLogCopy.jumpTitle,
              textAlign: TextAlign.center,
              style: Warm.axTitle.copyWith(fontSize: 20)),
          if (widget.pages > 7)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Column(children: [
                Text(DebugLogCopy.pageOf(_seek + 1, widget.pages),
                    style: Warm.axRowTitle),
                SizedBox(
                  height: 44,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: Warm.cta,
                      inactiveTrackColor: const Color(0xFFE9E2D9),
                      thumbColor: Warm.cta,
                      overlayColor: Warm.cta.withValues(alpha: 0.08),
                      trackHeight: 4,
                    ),
                    child: Slider(
                      min: 0,
                      max: widget.pages - 1.0,
                      divisions: widget.pages - 1,
                      value: _seek.toDouble(),
                      onChanged: (v) {
                        if (v.round() != _seek) HapticFeedback.selectionClick();
                        setState(() => _seek = v.round());
                      },
                    ),
                  ),
                ),
                Text(
                    '${widget.day(widget.shown[_seek * _page])} · '
                    '${_span(_seek)} of $n',
                    style: Warm.axCopy),
                const SizedBox(height: 17),
                SizedBox(
                  width: double.infinity,
                  child: PanelButton(DebugLogCopy.goTo(_seek + 1),
                      onTap: () => Navigator.of(context).pop(_seek)),
                ),
              ]),
            )
          else
            ConstrainedBox(
              constraints:
                  BoxConstraints(maxHeight: (height * 0.46).clamp(0, 380)),
              child: Padding(
                padding: const EdgeInsets.only(top: 17),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: widget.pages,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: Warm.axLine),
                  itemBuilder: (context, i) => PanelTap(
                    onTap: () => Navigator.of(context).pop(i),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 56),
                      child: Row(children: [
                        Text(_span(i),
                            style: Warm.axRowTitle.copyWith(
                                fontSize: 15,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ])),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Text(widget.day(widget.shown[i * _page]),
                              style: Warm.axBody
                                  .copyWith(fontSize: 13, color: Warm.axMuted)),
                        ),
                        if (i == widget.at)
                          const Icon(Icons.check_rounded,
                              size: 18, color: Warm.ink),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
