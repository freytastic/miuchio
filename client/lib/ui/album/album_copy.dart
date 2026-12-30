import 'package:miuchio/domain/account/leave_choice.dart';

abstract final class AlbumCopy {
  static const back = 'Back to albums';

  static const select = 'Select';
  static const download = 'Download';
  static const addPhotos = 'Add photos';

  static const selectPhotos = 'Select photos';
  static const selectAll = 'Select all';
  static const selectNone = 'Clear';
  static const selectClose = 'Stop selecting';

  static String selectedCount(int count, int mine) {
    if (count == 0) return selectPhotos;
    if (mine == count) return '$count selected';
    if (mine == 0) return '$count selected · none yours';
    return '$count selected · $mine yours';
  }

  static String deleteSelected(int count, int mine) {
    if (mine == 0) return 'Delete';
    if (mine == count) return 'Delete $mine';
    return 'Delete $mine of $count';
  }

  static String deletePhotosTitle(int n) =>
      n == 1 ? 'Delete this photo?' : 'Delete $n photos?';

  static String deletePhotosBody(int n, String album) =>
      '${n == 1 ? 'This photo' : 'These photos'} will disappear from “$album” '
      'for everyone. You can’t undo this.';

  static String deletePhotosKept(int n) => n == 1
      ? 'The other photo belongs to someone else and will stay.'
      : 'The other $n photos aren’t yours and will stay.';

  static const deletePhotosOthers =
      'They’ll be told if they’re still in the album.';

  static String deletingPhotos(int n) =>
      n == 1 ? deletingPhoto : 'Deleting $n photos for everyone';

  static String deleteManyFailed(int n) =>
      n == 1 ? deleteFailed : "Couldn't delete $n photos.";
  static const downloadAlbum = 'Download album';
  static const people = 'People';
  static const albumInfo = 'Album info';
  static const settings = 'Album settings';
  static const coverNewest = 'Newest photo as cover';
  static const changeCover = 'Change cover';
  static const previewCover = 'Preview cover';
  static const albumPhotos = 'Album photos';
  static const useAsCover = 'Use as cover';
  static const thisAlbum = 'This album';
  static String seeAll(int n) => 'See all $n';
  static const noCoverPhotos = 'No photos in this album yet.';
  static String photoNumber(int i) => 'Photo $i';
  static const openingPhoto = 'Opening photo…';
  static const fromPhone = 'Choose from phone';
  static const coverFailed = "Couldn't change the cover. Try again.";
  static const coverUnusable = 'Couldn’t open that photo. Try another one.';
  static String peopleCount(int n) => n == 1 ? '1 person' : '$n people';
  static const openAlbum = 'Open album';
  static const addSomeone = 'Add someone';

  static const addTitle = 'Add someone';
  static String addTo(String album) => 'to $album';
  static const addHelp =
      "Ask for their Miuchio ID. It's on their profile, under their name.";
  static const addPaste = 'Paste';
  static const addGo = 'Add to album';
  static const addFinding = 'Finding them…';
  static const addYours = 'They need yours? ';
  static const addCopy = 'Copy';
  static const addCopied = 'Copied';
  static const addUnknown = 'No one has this ID. Check it with them.';
  static const addSelf = "That's your own ID. Theirs is on their profile.";
  static const addAlready = "They're already in this album.";
  static const addFull = 'This album is full. It can hold 10 people.';
  static const addRotating =
      'This album is being updated. Try again in a minute.';
  static const addFailed = "Couldn't add them right now. Try again.";
  static const addDoneTitle = 'Invited';
  static String addDoneBody(String album) =>
      ' can open $album the next time they open Miuchio, with every photo '
      'already in it.';
  static const addDoneNote = 'Their name shows up here once they open it.';
  static const addAnother = 'Add another';
  static const addDone = 'Done';
  static const invitedPending = "Invited, hasn't opened it yet";
  static const invitedShort = 'Invited';
  static const addShort = 'Add';
  static const you = 'You';
  static String showEveryone(int people) =>
      'Show everyone in this album, $people ${people == 1 ? 'person' : 'people'}';

  static const laterBadge = 'Soon';

  static String onlyTheirPhotos(String? name) =>
      name == null ? 'Only their photos' : "Only $name's photos";

  static String filteredBy(String? name, int count) {
    final whose = name == null ? 'Their' : "$name's";
    return '$whose photos · $count';
  }

  static const clearFilter = 'Show everyone';

  static String nothingFrom(String? name) =>
      name == null ? 'No photos from them' : 'No photos from $name';
  static const firstPhoto = 'Add the first photo';
  static const anyoneAdds = 'Everyone in this album can add photos.';
  static const inviteSomeone = 'Invite someone';
  static String batchLimit(int most) =>
      'You can add up to $most photos at a time.';

  static const infoTitle = 'Album info';
  static const infoCreated = 'Created';
  static const infoPhotos = 'Photos';
  static const infoSize = 'Size';
  static const infoPeople = 'People';
  static const noPhotosYet = 'No photos yet';
  static String photoUnit(int n) => n == 1 ? 'photo' : 'photos';
  static String lastPhoto(String when) => 'Last photo $when';
  // "You and Bob", "You, Bob and 3 others": the names say who, not a count
  static String whoCanSee(List<String> names, int total) {
    final shown = names.take(2).toList();
    final rest = (total > names.length ? total : names.length) - shown.length;
    if (rest > 0) {
      return '${shown.join(', ')} and $rest other${rest == 1 ? '' : 's'}';
    }
    if (shown.length == 1) return '${shown.single} only';
    return shown.join(' and ');
  }

  static const infoStorage = 'Who added what';
  static const infoStorageEmpty = 'Nothing has been added yet.';

  static const delete = 'Delete';
  static const details = 'Details';
  static const deleteCancel = 'Keep';
  static const deleteFailed = "Couldn't delete that photo.";
  static const deletingPhoto = 'Deleting the photo for everyone';
  static const unknownMember = 'Someone';

  static const deleteForEveryone = 'Delete for everyone';
  static const factAlbum = 'Album';
  static const factPosition = 'Position';
  static const factFile = 'File';
  static String position(int at, int of) => '$at of $of';
  static const privateNote = 'Location and camera details removed';

  static const renameAlbum = 'Rename album';
  static const renameCancel = 'Cancel';
  static const renameSave = 'Save';
  static const renameHint = 'Album name';
  static const nameMax = 38;
  static const renameFailed = "Couldn't rename the album. Try again.";

  static const leaveAlbum = 'Leave album';
  static const keepPhotos = 'Keep my photos';
  static const keepPhotosNote = 'Everyone in the album can still see them. '
      'They still count toward your storage.';
  static const deletePhotos = 'Delete my photos';
  static const deletePhotosNote = "They're deleted for everyone. Copies people "
      'saved stay on their phones.';
  // Beside a picture of the album, the notes only add what it can't show
  static const keepPhotosShort = 'Still count toward your storage.';
  static const deletePhotosShort = 'Copies people saved stay on their phones.';
  static const leaveYours = 'You';
  static const leaveKeptSay = 'Everyone can still see them';
  static const leaveGoneSay = 'Gone for everyone';
  static const leaveFailed = "Couldn't leave the album.";
  static const transferOwnership = 'Transfer ownership';
  static const transferNote = 'Choose a new owner, then leave.';
  static const deleteForEveryoneRow = 'Remove the album and all its photos.';
  static String albumCounts(int photos, int people) =>
      '$photos ${photos == 1 ? 'photo' : 'photos'} · $people people';
  static const chooseOwner = 'Choose an owner';
  static String chooseOwnerBody(String title) => 'Who should take over $title?';
  static String deleteAlbumAsk(String title) => 'Delete $title?';
  static const deleteAlbumNote = 'Everyone will lose this album and all its '
      'photos. This can’t be undone.';
  static const keep = 'Keep';
  static const blockAndLeaveTitle = 'Block and leave?';
  static const transferAndLeaveTitle = 'Transfer and leave?';
  static String leaveAsk(String title) => 'Leave “$title”?';
  static String leaveBlocking(String name, String title) =>
      'You’ll block $name and leave “$title”.';
  static String leaveHeir(String name, String title) =>
      '$name will own $title.';
  static const leaveComeBack = 'You’ll need a new invite to come back.';
  static String yourPhotos(int n) => n == 1 ? 'Your photo' : 'Your $n photos';
  static const keepInAlbum = 'Keep in album';
  static const deleteForAll = 'Delete for all';
  static const leaveDeletes = 'Everyone loses these photos and everything on '
      'them. Copies saved on phones stay there.';
  static const leaveKeeps = 'Your photos stay visible to everyone and still '
      'count toward your storage.';
  static const stay = 'Stay';
  static const yourTalk = 'Your comments and hearts';
  static const talkDeletes = 'They disappear for everyone, on every photo in '
      'this album.';
  static String talkKeeps({required bool photosGo}) =>
      '${photosGo ? 'The ones on other photos' : 'They'} stay under “Former '
      'member”. You can’t remove them once you’ve left.';
  static String blockLeaveDelete(String what) => 'Block, leave & delete $what';
  static const blockAndLeave = 'Block and leave';
  static String leaveAndDelete(String what) => 'Leave & delete $what';
  // Null when nothing of yours goes with you
  static String? goingToo({required bool photos, required bool talk}) =>
      switch ((photos, talk)) {
        (true, true) => 'all',
        (true, false) => 'photos',
        (false, true) => 'comments',
        _ => null,
      };
  static const transferAndLeave = 'Transfer and leave';
  static const left = 'You left the album';
  static String leftDeleted(LeaveChoice gone) => switch (gone) {
        LeaveChoice(photos: true, interactions: true) =>
          'Left and deleted what you added',
        LeaveChoice(photos: true) => 'Left and deleted your photos',
        LeaveChoice(interactions: true) =>
          'Left and deleted your comments and hearts',
        _ => left,
      };
  static String nowOwner(String name) => '$name is now the owner';

  static const deleteAlbum = 'Delete album';
  static const deleteAlbumFailed = "Couldn't delete the album.";
  static const deletingAlbum = 'Deleting the album for everyone';

  static const removeFromAlbum = 'Remove from album';
  static const ownsThisAlbum = 'Owner';
  static const makeOwner = 'Make owner';
  static String makeOwnerTitle(String name) => 'Make $name the owner?';
  static String makeOwnerBody(String name, String title) =>
      '$name can add and remove people in “$title”. You’ll stay as a member.';
  static const makeOwnerFailed = "Couldn't change the owner. Try again.";
  static const successorCantTakeOver = "They can't take over right now. Try "
      'someone else.';
  static const leaveUnconfirmed = "Couldn't confirm you left. It finishes "
      "once you're back online.";
  static String removeTitle(String name) => 'Remove $name?';
  static String removeBody(String name, String title) =>
      '“$title” will disappear from $name’s phone. They’ll need a new invite '
      'to come back.';
  static String theirSettings(String name) =>
      '$name’s settings decide whether their photos, comments and hearts stay.';
  static const alsoTalk = 'Also delete all their comments and hearts';
  static const alsoTalkNote = 'Everything they wrote or hearted in this album '
      'goes, past stays included. Their photos follow their own setting.';
  static String removeName(String name) => 'Remove $name';
  static const member = 'Member';
  static String photoCount(int n) => n == 1 ? '1 photo' : '$n photos';
  static const removeFailed = "Couldn't remove them.";
  static const cancelInviteTitle = 'Cancel this invite?';
  static String cancelInviteBody(String title) =>
      'They won’t be able to join “$title” with this invite.';
  static const keepInvite = 'Keep it';
  static const inviteCancelled = 'Invite cancelled';
  static String removed(String name) => '$name removed from the album';
  static String blockedRemoved(String name) => '$name blocked and removed';
  static String blockedLeft(String name) =>
      '$name blocked · You left the album';
  static const cancelInvite = 'Cancel invite';

  static const madeBy = 'Made by';
  static const madeByYou = 'You';
  static const ownerNote =
      "You're the owner, so you can add and remove people.";
}
