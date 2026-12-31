import 'package:miuchio/data/models/album_summary.dart';
import 'package:miuchio/data/models/cover_ref.dart';

class AlbumModel {
  final String id;
  // Raw encrypted title, never rendered directly
  final String? nameCt;
  final DateTime createdAt;
  final DateTime updatedAt;
  // Caller token when returned by an album scoped endpoint
  final String? memberToken;
  final String? myRole;
  // Rises each time this account is added back, so an old acceptance lapses
  final int joins;

  final int mediaCount;
  final int activeMemberCount;
  final DateTime? latestActivityAt;
  final int mediaGeneration;
  final List<PreviewMedia> previewMedia;
  final List<MemberPreview> memberPreviews;
  // Only the owner gets requests. Both are null when restored from disk,
  // since they are kept out of the unencrypted shelf cache
  final List<RemovalRequest>? removalRequests;
  final List<OwnerRemoval>? ownerRemovals;

  // False when summary values are unknown rather than zero
  final bool hasSummary;
  // Uploads stay frozen until the album's next epoch commits
  final bool rotationRequired;
  // Null while the newest photo leads
  final CoverRef? cover;
  // Null while the server does not offer comments and hearts
  final int? interactionGeneration;
  // The newest photo when the roster was read, live events move only the count
  final int rosterGeneration;
  // Whether the server knows this stay was accepted. Null from disk or an
  // older server
  final bool? accepted;

  AlbumModel({
    required this.id,
    required this.nameCt,
    required this.createdAt,
    required this.updatedAt,
    this.memberToken,
    this.myRole,
    this.joins = 1,
    this.mediaCount = 0,
    this.activeMemberCount = 0,
    this.latestActivityAt,
    this.mediaGeneration = 0,
    this.previewMedia = const [],
    this.memberPreviews = const [],
    this.removalRequests,
    this.ownerRemovals,
    this.hasSummary = false,
    this.rotationRequired = false,
    this.cover,
    this.interactionGeneration,
    this.rosterGeneration = 0,
    this.accepted,
  });

  // Only a complete roster read after they acted can show that someone left
  bool hasLeft(String memberToken, {int? photo, int? interaction}) {
    final roster = interactionGeneration ?? 0;
    final known = photo != null && photo <= rosterGeneration ||
        interaction != null && interaction <= roster;
    return known &&
        hasSummary &&
        activeMemberCount > 0 &&
        memberPreviews.length >= activeMemberCount &&
        !memberPreviews.any((m) => m.memberToken == memberToken);
  }

  AlbumModel copyWith({
    String? nameCt,
    int? mediaCount,
    DateTime? latestActivityAt,
    int? mediaGeneration,
    List<PreviewMedia>? previewMedia,
    bool? hasSummary,
    bool? rotationRequired,
  }) =>
      AlbumModel(
        id: id,
        nameCt: nameCt ?? this.nameCt,
        createdAt: createdAt,
        updatedAt: updatedAt,
        memberToken: memberToken,
        myRole: myRole,
        joins: joins,
        mediaCount: mediaCount ?? this.mediaCount,
        activeMemberCount: activeMemberCount,
        latestActivityAt: latestActivityAt ?? this.latestActivityAt,
        mediaGeneration: mediaGeneration ?? this.mediaGeneration,
        previewMedia: previewMedia ?? this.previewMedia,
        memberPreviews: memberPreviews,
        removalRequests: removalRequests,
        ownerRemovals: ownerRemovals,
        hasSummary: hasSummary ?? this.hasSummary,
        rotationRequired: rotationRequired ?? this.rotationRequired,
        cover: cover,
        interactionGeneration: interactionGeneration,
        rosterGeneration: rosterGeneration,
        accepted: accepted,
      );

  factory AlbumModel.fromJson(Map<String, dynamic> json) {
    return AlbumModel(
      id: json['id'] ?? '',
      nameCt: json['name_ct'] as String?,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.parse(json['updated_at'])
          : DateTime.now(),
      memberToken: json['member_token'] as String?,
      myRole: json['role'] as String?,
      joins: (json['joins'] as num?)?.toInt() ?? 1,
      hasSummary: json.containsKey('media_generation'),
      mediaCount: json['media_count'] as int? ?? 0,
      activeMemberCount: json['active_member_count'] as int? ?? 0,
      latestActivityAt: json['latest_activity_at'] != null
          ? DateTime.tryParse(json['latest_activity_at'])
          : null,
      mediaGeneration: (json['media_generation'] as num?)?.toInt() ?? 0,
      previewMedia: _list(json['preview_media'], PreviewMedia.tryFromJson),
      memberPreviews: _list(json['member_previews'], MemberPreview.tryFromJson),
      removalRequests: json.containsKey('removal_requests')
          ? _list(json['removal_requests'], RemovalRequest.tryFromJson)
          : null,
      ownerRemovals: json.containsKey('owner_removals')
          ? _list(json['owner_removals'], OwnerRemoval.tryFromJson)
          : null,
      rotationRequired: json['rotation_required'] as bool? ?? false,
      cover: CoverRef.tryFromJson(json['cover']),
      interactionGeneration: (json['interaction_generation'] as num?)?.toInt(),
      rosterGeneration:
          ((json['roster_generation'] ?? json['media_generation']) as num?)
                  ?.toInt() ??
              0,
      accepted: json['accepted'] as bool?,
    );
  }

  // media_generation preserves hasSummary across disk round trips
  Map<String, dynamic> toJson() => {
        'id': id,
        'name_ct': nameCt,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'member_token': memberToken,
        'role': myRole,
        'joins': joins,
        'media_count': mediaCount,
        'active_member_count': activeMemberCount,
        'latest_activity_at': latestActivityAt?.toIso8601String(),
        if (hasSummary) 'media_generation': mediaGeneration,
        'preview_media': [for (final p in previewMedia) p.toJson()],
        'member_previews': [for (final m in memberPreviews) m.toJson()],
        'rotation_required': rotationRequired,
        if (cover != null) 'cover': cover!.toJson(),
        if (interactionGeneration != null)
          'interaction_generation': interactionGeneration,
        'roster_generation': rosterGeneration,
      };

  // Drop malformed summary rows without failing the album list
  static List<T> _list<T>(
      dynamic raw, T? Function(Map<String, dynamic>) parse) {
    if (raw is! List) return const [];
    final out = <T>[];
    for (final e in raw) {
      if (e is! Map<String, dynamic>) continue;
      final v = parse(e);
      if (v != null) out.add(v);
    }
    return out;
  }
}
