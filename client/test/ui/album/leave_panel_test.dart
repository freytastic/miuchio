import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/album/album_panels.dart';

void main() {
  testWidgets('leaving starts from the saved choices and can differ once',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    LeaveChoice? chosen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => chosen = await askLeave(context,
              title: 'Picnic',
              yours: const YourPhotos(2, []),
              usual: const LeaveChoice(photos: true),
              talk: true),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(AlbumCopy.leaveDeletes), findsOneWidget);
    expect(find.text(AlbumCopy.talkKeeps(photosGo: true)), findsOneWidget);
    expect(find.text(AlbumCopy.leaveAndDelete('photos')), findsOneWidget);

    await tester.tap(find.text(AlbumCopy.deleteForAll).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(AlbumCopy.keepInAlbum).first);
    await tester.pumpAndSettle();
    expect(find.text(AlbumCopy.talkDeletes), findsOneWidget);
    await tester.tap(find.byKey(const Key('album-leave-confirm')));
    await tester.pumpAndSettle();
    expect(chosen, const LeaveChoice(interactions: true));
  });
}
