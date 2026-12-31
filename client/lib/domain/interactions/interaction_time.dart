// When an interaction says it was sent, checked against this phone's own clock
class InteractionTime {
  final DateTime at;
  // The claim was not believable, so this is when the phone first saw it
  final bool seen;

  const InteractionTime._(this.at, {required this.seen});

  static const Duration _ahead = Duration(minutes: 5);
  // Albums are created on an hour the server rounded down, and phones drift
  static const Duration _before = Duration(hours: 1);

  factory InteractionTime.of({
    required int sentAt,
    required DateTime seenAt,
    required DateTime albumCreatedAt,
  }) {
    final latest = seenAt.add(_ahead).millisecondsSinceEpoch ~/ 1000;
    final earliest =
        albumCreatedAt.subtract(_before).millisecondsSinceEpoch ~/ 1000;
    if (sentAt < earliest || sentAt > latest) {
      return InteractionTime._(seenAt, seen: true);
    }
    return InteractionTime._(
        DateTime.fromMillisecondsSinceEpoch(sentAt * 1000, isUtc: true),
        seen: false);
  }
}
