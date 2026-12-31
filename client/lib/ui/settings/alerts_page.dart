import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:miuchio/domain/alerts/alerts.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';
import 'package:miuchio/ui/widgets/bell_glyph.dart';
import 'package:miuchio/ui/widgets/grouped_list.dart';
import 'package:miuchio/ui/widgets/panel.dart';
import 'package:provider/provider.dart';

import 'alert_example.dart';
import 'prefs_page.dart';
import 'settings_copy.dart';

class AlertsPage extends StatefulWidget {
  const AlertsPage({super.key});

  @override
  State<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends State<AlertsPage> {
  late final Alerts _alerts = context.read<Alerts>();

  @override
  void initState() {
    super.initState();
    unawaited(_alerts.look());
  }

  Future<void> _save(Future<bool> change) async {
    unawaited(HapticFeedback.selectionClick());
    final messenger = ScaffoldMessenger.of(context);
    if (await change) return;
    messenger.showSnackBar(const SnackBar(
      content: Text(SettingsCopy.saveFailed),
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<AlertsState>(
        stream: _alerts.changes,
        initialData: _alerts.state,
        builder: (context, snap) => _page(context, snap.data!),
      );

  Widget _page(BuildContext context, AlertsState s) {
    final still = MediaQuery.disableAnimationsOf(context);
    final open = s.access == AlertAccess.ask || s.access == AlertAccess.allowed;
    return PrefsPage(
      title: SettingsCopy.alertsTitle,
      children: [
        const PrefsLead(SettingsCopy.alertsLead),
        AlertExample(types: s.types, on: s.on),
        GroupCard(children: [
          _SwitchRow(
            on: s.on,
            onChanged: open ? (v) => _save(_alerts.turn(v)) : null,
            minHeight: 58,
            lead: const BellGlyph(size: 20, color: Warm.inkSoft),
            child: Text(SettingsCopy.allowAlerts, style: Warm.rowTitle),
          ),
        ]),
        if (s.access == AlertAccess.refused)
          _Refused(onOpen: _alerts.openSettings)
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 13, 4, 0),
            child: Text(
                open ? SettingsCopy.alertsNote : SettingsCopy.alertsUnavailable,
                style: Warm.prefsLead.copyWith(fontSize: 13)),
          ),
        AnimatedSwitcher(
          duration: still ? Duration.zero : const Duration(milliseconds: 320),
          switchInCurve: const Cubic(0.2, 0.78, 0.22, 1),
          switchOutCurve: const Cubic(0.2, 0.78, 0.22, 1).flipped,
          layoutBuilder: (now, before) => Stack(
            alignment: Alignment.topCenter,
            children: [...before, if (now != null) now],
          ),
          transitionBuilder: (child, a) => SizeTransition(
            sizeFactor: a,
            alignment: Alignment.topCenter,
            child: FadeTransition(opacity: a, child: child),
          ),
          child: s.on
              ? _Types(
                  chosen: s.types,
                  onChanged: (type, v) => _save(_alerts.setType(type, v)),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _Types extends StatelessWidget {
  final List<AlertType> chosen;
  final void Function(AlertType type, bool on) onChanged;

  const _Types({required this.chosen, required this.onChanged});

  static IconData _icon(AlertType type) => switch (type) {
        AlertType.interactions => Icons.favorite_border_rounded,
        AlertType.photos => Icons.photo_outlined,
        AlertType.albums => Icons.photo_album_outlined,
        AlertType.requests => Icons.delete_outline_rounded,
        AlertType.members => Icons.people_outline_rounded,
      };

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 30, bottom: 9),
            child: Text(SettingsCopy.alertMeAbout, style: Warm.prefsCount),
          ),
          for (final type in AlertType.values)
            _SwitchRow(
              key: ValueKey(type),
              on: chosen.contains(type),
              onChanged: (v) => onChanged(type, v),
              minHeight: 66,
              lead: Icon(_icon(type), size: 21, color: Warm.inkSoft),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(SettingsCopy.alert(type).title, style: Warm.prefsAlert),
                  const SizedBox(height: 3),
                  Text(SettingsCopy.alert(type).when,
                      style: Warm.prefsSince
                          .copyWith(letterSpacing: 0, height: 1.2)),
                ],
              ),
            ),
          const SizedBox(height: 22),
          const PrefsMore(
              title: SettingsCopy.alertSound,
              body: SettingsCopy.alertSoundBody),
        ],
      );
}

class _SwitchRow extends StatelessWidget {
  final bool on;
  final ValueChanged<bool>? onChanged;
  final double minHeight;
  final Widget lead;
  final Widget child;

  const _SwitchRow({
    super.key,
    required this.on,
    required this.onChanged,
    required this.minHeight,
    required this.lead,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onChanged == null ? null : () => onChanged!(!on),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              // The switch brings 4 of its own around the track
              padding: const EdgeInsets.only(left: kRowPad, right: 8),
              child: Row(children: [
                SizedBox(width: kRowLead, child: Center(child: lead)),
                const SizedBox(width: kRowGap),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: child,
                  ),
                ),
                const SizedBox(width: 10),
                CupertinoSwitch(
                  value: on,
                  activeTrackColor: Warm.ink,
                  onChanged: onChanged,
                ),
              ]),
            ),
          ),
        ),
      );
}

class _Refused extends StatelessWidget {
  final VoidCallback onOpen;

  const _Refused({required this.onOpen});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
        child: Row(children: [
          Expanded(
            child: Text(SettingsCopy.alertsRefused,
                style: Warm.prefsLead.copyWith(fontSize: 13.5)),
          ),
          const SizedBox(width: 14),
          PanelTap(
            label: SettingsCopy.openSettings,
            onTap: onOpen,
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 15),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFEAE4DA),
                borderRadius: BorderRadius.circular(19),
              ),
              child: Text(SettingsCopy.openSettings, style: Warm.prefsUnblock),
            ),
          ),
        ]),
      );
}
