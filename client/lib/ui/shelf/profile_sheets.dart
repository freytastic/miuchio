part of 'profile_screen.dart';

enum _PhotoChoice { edit, pick, remove }

// The profile photo sheets rise over a warm dim
Future<T?> _focusSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      backgroundColor: Warm.groundLift,
      barrierColor: const Color(0x62211408),
      elevation: 0,
      isScrollControlled: true,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 300),
        curve: Cubic(0.21, 0.77, 0.22, 1),
        reverseDuration: Duration(milliseconds: 200),
      ),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
      builder: (context) => Padding(
        padding: EdgeInsets.fromLTRB(
            24, 16, 24, math.max(22, MediaQuery.paddingOf(context).bottom)),
        child: builder(context),
      ),
    );

// Edit the photo you have, remove it, or open the phone's library for a new
// one. With no photo yet the library opens straight away instead
class _PhotoSheet extends StatelessWidget {
  final Uint8List photo;

  const _PhotoSheet({required this.photo});

  static Future<_PhotoChoice?> show(BuildContext context,
          {required Uint8List photo}) =>
      _focusSheet<_PhotoChoice>(context, (_) => _PhotoSheet(photo: photo));

  @override
  Widget build(BuildContext context) {
    void pick(_PhotoChoice c) => Navigator.of(context).pop(c);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(
              child: Text(ProfileCopy.photoTitle, style: Warm.avSheetTitle)),
          Transform.translate(
            offset: const Offset(9, 0),
            child: _Tap(
              label: ProfileCopy.close,
              onTap: () => Navigator.of(context).pop(),
              child: const SizedBox.square(
                dimension: 42,
                child: Icon(Icons.close_rounded, size: 21, color: Warm.ink),
              ),
            ),
          ),
        ]),
        Container(
          margin: const EdgeInsets.only(top: 10, bottom: 6),
          padding: const EdgeInsets.only(bottom: 14),
          decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0x1B35271D)))),
          child: Row(children: [
            _Tap(
              onTap: () => pick(_PhotoChoice.edit),
              child: SizedBox(
                height: 44,
                child: Row(children: [
                  _Face(photo: photo, size: 40, iconSize: 20),
                  const SizedBox(width: 11),
                  Text(ProfileCopy.editCurrent, style: Warm.avRow),
                ]),
              ),
            ),
            const Spacer(),
            _Tap(
              key: const ValueKey('photo-remove'),
              onTap: () => pick(_PhotoChoice.remove),
              child: SizedBox(
                height: 44,
                child: Center(
                  child: Text(ProfileCopy.removePhoto,
                      style: Warm.avRow.copyWith(color: _red)),
                ),
              ),
            ),
          ]),
        ),
        SizedBox(
          height: 40,
          child: Row(children: [
            Expanded(child: Text(ProfileCopy.newPhoto, style: Warm.avCaption)),
            _Tap(
              onTap: () => pick(_PhotoChoice.pick),
              child: SizedBox(
                height: 40,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(ProfileCopy.openLibrary, style: Warm.avLibrary),
                  const SizedBox(width: 3),
                  const Icon(Icons.arrow_outward_rounded,
                      size: 15, color: Color(0xFF69594B)),
                ]),
              ),
            ),
          ]),
        ),
      ],
    );
  }
}

const _red = Color(0xFFA33B31);

// Asks before the photo goes. True removes it
Future<bool> _confirmRemovePhoto(BuildContext context, Uint8List photo) async =>
    await _focusSheet<bool>(
      context,
      (context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: _Face(photo: photo, size: 60, iconSize: 26)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(ProfileCopy.removeAsk,
                  textAlign: TextAlign.center, style: Warm.avConfirm),
            ),
            _Tap(
              key: const ValueKey('photo-remove-confirm'),
              onTap: () => Navigator.of(context).pop(true),
              child: SizedBox(
                height: 48,
                child: Center(
                  child: Text(ProfileCopy.removePhoto,
                      style: Warm.avRow.copyWith(fontSize: 15, color: _red)),
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0x1835271D)),
            _Tap(
              onTap: () => Navigator.of(context).pop(false),
              child: SizedBox(
                height: 48,
                child: Center(
                  child: Text(ProfileCopy.cancel,
                      style: Warm.avRow.copyWith(fontSize: 15)),
                ),
              ),
            ),
          ],
        ),
      ),
    ) ??
    false;

// Plain buttons that dim while pressed
class _Tap extends StatefulWidget {
  final VoidCallback onTap;
  final Widget child;
  final String? label;

  const _Tap({super.key, required this.onTap, required this.child, this.label});

  @override
  State<_Tap> createState() => _TapState();
}

class _TapState extends State<_Tap> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapUp: (_) => setState(() => _down = false),
          onTapCancel: () => setState(() => _down = false),
          onTap: widget.onTap,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: _down ? 0.62 : 1,
            child: widget.child,
          ),
        ),
      );
}

abstract class ProfileCopy {
  static const photoTitle = 'Profile photo';
  static const close = 'Close';
  static const editCurrent = 'Edit current';
  static const removePhoto = 'Remove photo';
  static const newPhoto = 'New photo';
  static const openLibrary = 'Open library';
  static const removeAsk = 'Remove profile photo?';
  static const cancel = 'Cancel';
  static const updated = 'Profile photo updated';
  static const removed = 'Profile photo removed';
  static const cantOpen = 'Can’t open that image. Try another photo.';
  static const addName = 'Add your name';
  static const editName = 'Edit name';
  static const nameHint = 'Your name';
  static const nameMax = 28;
  static const nameNote = 'Only people in your albums can see it.';
}
