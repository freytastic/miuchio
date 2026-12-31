import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/data/api/account_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/domain/account/account_deletion.dart';
import 'package:miuchio/domain/account/leave_choice.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/settings/delete_account_screen.dart';
import 'package:miuchio/ui/settings/settings_copy.dart';
import 'package:provider/provider.dart';

class _World implements AccountDeletionApi, DeletionMarkerStore {
  final log = <String>[];
  final choices = <LeaveChoice>[];
  PendingDeletion? marker;
  bool offline = false;
  int asked = 0;
  Completer<void>? gate;
  List<DeletionAlbum> more = const [];

  @override
  Future<List<DeletionAlbum>> preflight() async {
    asked++;
    if (offline) throw const SocketException('offline');
    await gate?.future;
    return [
      ...more,
      const DeletionAlbum(
          albumId: 'shared',
          activeMemberCount: 3,
          ownMediaCount: 0,
          outcome: DeletionOutcome.deleteShared),
      const DeletionAlbum(
          albumId: 'joined',
          activeMemberCount: 2,
          ownMediaCount: 1,
          outcome: DeletionOutcome.leave),
    ];
  }

  @override
  Future<void> request(List<String> sharedAlbumIds, LeaveChoice choice,
      String receipt) async {
    log.add('request $sharedAlbumIds');
    choices.add(choice);
  }

  @override
  Future<bool> abandon(String receipt) async => false;

  @override
  Future<bool> receiptAccepted(String receipt) async => true;

  @override
  Future<PendingDeletion?> read() async => marker;

  @override
  Future<void> write(PendingDeletion pending) async => marker = pending;

  @override
  Future<void> clear() async => marker = null;

  late final AccountDeletion held = deletion();

  AccountDeletion deletion() => AccountDeletion(
        api: this,
        marker: this,
        wipe: () async => log.add('wipe'),
        random: (n) => Uint8List(n),
      );
}

// Tall enough that the hold button is on the screen
Future<void> _tall(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(400, 1800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Future<void> _pump(WidgetTester tester, _World world) async {
  await _tall(tester);
  await tester.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppState(),
    child: MaterialApp(
      home: DeleteAccountScreen(deletion: world.deletion()),
    ),
  ));
  await tester.pump();
}

void main() {
  testWidgets('a shared album must be ticked before holding deletes',
      (tester) async {
    final world = _World();
    await _pump(tester, world);

    expect(find.text('These will be deleted for everyone'), findsOneWidget);
    expect(find.text('3 people'), findsOneWidget);
    expect(find.text('Tick each album to continue'), findsOneWidget);

    final hold = find.text('Delete account').last;
    final early = await tester.startGesture(tester.getCenter(hold));
    for (var i = 0; i < 21; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await early.up();
    await tester.pump();
    expect(world.log, isEmpty);

    await tester.tap(find.text('3 people'));
    await tester.pump();
    expect(find.text('Press and hold to delete'), findsOneWidget);

    final brief = await tester.startGesture(tester.getCenter(hold));
    await tester.pump(const Duration(milliseconds: 600));
    await brief.up();
    await tester.pumpAndSettle();
    expect(world.log, isEmpty, reason: 'letting go early must not delete');

    final held = await tester.startGesture(tester.getCenter(hold));
    for (var i = 0; i < 21; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await held.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(world.log, contains('request [shared]'));
  });

  testWidgets('both choices start at delete and carry what was picked',
      (tester) async {
    final world = _World();
    await _pump(tester, world);
    expect(find.text(SettingsCopy.staying(1)), findsOneWidget);
    expect(find.text(SettingsCopy.keptForGood), findsNothing);

    await tester.tap(find.descendant(
        of: find.byKey(const Key('deletion-talk')),
        matching: find.text(AlbumCopy.keepInAlbum)));
    await tester.pumpAndSettle();
    expect(find.text(SettingsCopy.keptForGood), findsOneWidget);

    await tester.tap(find.text('3 people'));
    await tester.pump();
    final held = await tester
        .startGesture(tester.getCenter(find.text('Delete account').last));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await held.up();
    expect(world.choices, [const LeaveChoice(photos: true)]);
  });

  testWidgets('an unreachable plan offers a retry', (tester) async {
    final world = _World()..offline = true;
    await _pump(tester, world);

    expect(find.text("Couldn't reach Miuchio."), findsOneWidget);

    world.offline = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.text('These will be deleted for everyone'), findsOneWidget);
  });

  testWidgets('opening it again shows the plan without asking the server',
      (tester) async {
    final world = _World();
    final state = AppState();
    Future<void> open() => tester.pumpWidget(ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            key: UniqueKey(),
            home: DeleteAccountScreen(deletion: world.held),
          ),
        ));

    await open();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump();

    await open();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('These will be deleted for everyone'), findsOneWidget);
    await tester.pump();
    expect(world.asked, 1);
  });

  testWidgets('an album that turns up during the hold stops the delete',
      (tester) async {
    await _tall(tester);
    final world = _World();
    final state = AppState();
    await world.held.planFor(null, '');
    // The listing moved, so the remembered plan shows while a new one loads
    state.setAlbums([
      AlbumModel(
          id: 'late',
          nameCt: null,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026)),
    ]);
    world
      ..gate = Completer<void>()
      ..more = const [
        DeletionAlbum(
            albumId: 'late',
            activeMemberCount: 5,
            ownMediaCount: 0,
            outcome: DeletionOutcome.deleteShared),
      ];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(home: DeleteAccountScreen(deletion: world.held)),
    ));
    await tester.tap(find.text('3 people'));
    await tester.pump();

    final held = await tester
        .startGesture(tester.getCenter(find.text('Delete account').last));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    world.gate!.complete();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await held.up();
    await tester.pumpAndSettle();

    expect(find.text('5 people'), findsOneWidget);
    expect(world.log, isEmpty);
  });

  testWidgets('a choice that resets during the hold needs a new hold',
      (tester) async {
    await _tall(tester);
    final world = _World();
    final state = AppState();
    await world.held.planFor(null, '');
    state.setAlbums([
      AlbumModel(
          id: 'late',
          nameCt: null,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026)),
    ]);
    // One more album to leave, so every tick stays and the button stays on
    world
      ..gate = Completer<void>()
      ..more = const [
        DeletionAlbum(
            albumId: 'late',
            activeMemberCount: 5,
            ownMediaCount: 0,
            outcome: DeletionOutcome.leave),
      ];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(home: DeleteAccountScreen(deletion: world.held)),
    ));
    await tester.tap(find.text('3 people'));
    await tester.tap(find.descendant(
        of: find.byKey(const Key('deletion-talk')),
        matching: find.text(AlbumCopy.keepInAlbum)));
    await tester.pumpAndSettle();
    expect(find.text(SettingsCopy.keptForGood), findsOneWidget);

    final hold = find.text('Delete account').last;
    final held = await tester.startGesture(tester.getCenter(hold));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    world.gate!.complete();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await held.up();
    await tester.pumpAndSettle();
    expect(find.text(SettingsCopy.staying(2)), findsOneWidget);
    expect(find.text(SettingsCopy.keptForGood), findsNothing);
    expect(world.log, isEmpty);

    final again = await tester.startGesture(tester.getCenter(hold));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await again.up();
    expect(world.choices, [LeaveChoice.everything]);
  });
}
