import 'package:flutter/material.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/album/album_panels.dart';
import 'package:miuchio/ui/theme/warm_tokens.dart';

import 'settings_copy.dart';

// One kind of thing you added, and whether it stays when you go
class KeepOrDelete extends StatelessWidget {
  final String title;
  final bool delete;
  final String outcome;
  final ValueChanged<bool> onChanged;

  const KeepOrDelete({
    super.key,
    required this.title,
    required this.delete,
    required this.outcome,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Warm.axRowTitle),
          const SizedBox(height: 11),
          KeepDeleteSegment(delete: delete, onChanged: onChanged, roomy: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(5, 11, 5, 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 14 * 1.48 * 2),
              child:
                  Text(outcome, style: Warm.prefsLead.copyWith(fontSize: 14)),
            ),
          ),
        ],
      );
}

// Asked on every account deletion, the leave setting never answers for it
class DeletionChoices extends StatelessWidget {
  final int staying;
  final LeaveChoice choice;
  final ValueChanged<LeaveChoice> onChanged;

  const DeletionChoices({
    super.key,
    required this.staying,
    required this.choice,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(SettingsCopy.staying(staying), style: Warm.pageSubhead),
          const SizedBox(height: 16),
          KeepOrDelete(
            key: const Key('deletion-photos'),
            title: SettingsCopy.yourPhotos,
            delete: choice.photos,
            outcome: choice.photos
                ? SettingsCopy.deletionPhotosGo
                : SettingsCopy.deletionPhotosStay,
            onChanged: (v) => onChanged(choice.copyWith(photos: v)),
          ),
          const SizedBox(height: 20),
          KeepOrDelete(
            key: const Key('deletion-talk'),
            title: SettingsCopy.yourTalk,
            delete: choice.interactions,
            outcome: choice.interactions
                ? SettingsCopy.talkWithBody
                : SettingsCopy.talkStayBody,
            onChanged: (v) => onChanged(choice.copyWith(interactions: v)),
          ),
          if (choice != LeaveChoice.everything)
            Padding(
              padding: const EdgeInsets.fromLTRB(5, 18, 5, 0),
              child: Semantics(
                liveRegion: true,
                child: Text(SettingsCopy.keptForGood,
                    style: Warm.prefsLead
                        .copyWith(fontSize: 14, color: Warm.axDanger)),
              ),
            ),
        ],
      );
}
