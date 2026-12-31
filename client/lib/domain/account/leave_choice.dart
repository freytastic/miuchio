// What someone deletes for everyone when they go, the rest stays in the album
class LeaveChoice {
  final bool photos;
  final bool interactions;

  const LeaveChoice({this.photos = false, this.interactions = false});

  static const everything = LeaveChoice(photos: true, interactions: true);

  LeaveChoice copyWith({bool? photos, bool? interactions}) => LeaveChoice(
        photos: photos ?? this.photos,
        interactions: interactions ?? this.interactions,
      );

  @override
  bool operator ==(Object other) =>
      other is LeaveChoice &&
      other.photos == photos &&
      other.interactions == interactions;

  @override
  int get hashCode => Object.hash(photos, interactions);
}
