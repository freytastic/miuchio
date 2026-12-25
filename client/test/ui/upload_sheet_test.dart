import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/domain/upload/upload_coordinator.dart';
import 'package:miuchio/domain/upload/upload_item.dart';
import 'package:miuchio/domain/upload/upload_ports.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/providers/upload_queue_model.dart';
import 'package:miuchio/ui/widgets/upload_sheet.dart';
import 'package:provider/provider.dart';

import '../domain/upload/fakes.dart';

const _album = 'album-1';

void main() {
  late FakeSources sources;
  late FakePreparer preparer;
  late FakeUploader uploader;
  late FakeSink sink;
  late UploadCoordinator co;
  late UploadQueueModel model;

  setUp(() {
    sources = FakeSources();
    preparer = FakePreparer();
    uploader = FakeUploader();
    sink = FakeSink();
    co = UploadCoordinator(
      sources: sources,
      preparer: preparer,
      uploader: uploader,
      sink: sink,
      sleep: (_) async {},
      throttle: Duration.zero,
    );
    model = UploadQueueModel(co);
    model.observeAlbum(_album);
  });

  tearDown(() async {
    model.dispose();
    await co.dispose();
  });

  List<PickedSource> pick(int n) => [
        for (var i = 0; i < n; i++)
          () {
            sources.add('/cache/pick/$i.jpg');
            return PickedSource(path: '/cache/pick/$i.jpg');
          }(),
      ];

  Future<void> pumpSheet(WidgetTester tester, String batchId) async {
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<UploadQueueModel>.value(value: model),
        ChangeNotifierProvider<AppState>(create: (_) => AppState()),
      ],
      child: MaterialApp(home: Scaffold(body: UploadSheet(batchId: batchId))),
    ));
    await tester.pump();
  }

  testWidgets('counts the photos actually added', (tester) async {
    preparer.blob = 2 * 1024 * 1024;
    preparer.thumb = 0;
    final id = model.startBatch(albumId: _album, sources: pick(3));
    await tester.pump(Duration.zero);
    await pumpSheet(tester, id);

    expect(find.text('3 of 3 added'), findsOneWidget);
    expect(find.text('Photos added'), findsOneWidget);
  });

  testWidgets('a failed photo offers a retry that re-runs only that photo',
      (tester) async {
    uploader.failStage('putFile',
        const UploadStageException(UploadFailureKind.transport, 'reset'),
        times: 99);
    final id = model.startBatch(albumId: _album, sources: pick(1));
    await tester.pump(Duration.zero);
    await pumpSheet(tester, id);

    expect(find.text('Couldn’t upload'), findsOneWidget);
    expect(find.text('Retry 1 photo'), findsOneWidget);

    uploader.failures.clear();
    await tester.tap(find.text('Retry 1 photo'));
    await tester.pump(Duration.zero);
    await tester.pump();

    expect(find.text('Retry 1 photo'), findsNothing);
    expect(find.text('1 of 1 added'), findsOneWidget);
  });

  testWidgets('closing a finished sheet hands off instead of dropping tiles',
      (tester) async {
    final dismissed = <String>[];
    final id = model.startBatch(albumId: _album, sources: pick(1));
    await tester.pump(Duration.zero);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<UploadQueueModel>.value(value: model),
        ChangeNotifierProvider<AppState>(create: (_) => AppState()),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => UploadSheet.show(context,
                  batchId: id, onDismiss: (b) async => dismissed.add(b)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // The sheet waits for Done rather than closing itself
    await tester.tap(find.byKey(const Key('upload-main')));
    await tester.pumpAndSettle();

    expect(dismissed, [id]);
    expect(model.state.batch(id), isNotNull);
  });

  testWidgets('a retry on offer keeps the sheet open without the check',
      (tester) async {
    uploader.failStage('putFile',
        const UploadStageException(UploadFailureKind.transport, 'reset'),
        times: 99);
    final id = model.startBatch(albumId: _album, sources: pick(2));
    await tester.pump(Duration.zero);
    await pumpSheet(tester, id);

    expect(find.text('Retry 2 photos'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    expect(find.text('Remove them'), findsOneWidget);
  });

  testWidgets('Remove them deletes the abandoned photos and their sources',
      (tester) async {
    uploader.failStage('putFile',
        const UploadStageException(UploadFailureKind.transport, 'reset'),
        times: 99);
    final id = model.startBatch(albumId: _album, sources: pick(1));
    await tester.pump(Duration.zero);
    await pumpSheet(tester, id);

    await tester.tap(find.text('Remove them'));
    await tester.pump(Duration.zero);
    await tester.pump();

    expect(sources.existing, isEmpty);
    expect(find.textContaining('Retry'), findsNothing);
  });

  testWidgets('an unprocessable photo is not offered a retry', (tester) async {
    preparer.failWith = const UploadStageException(
        UploadFailureKind.unprocessable, 'undecodable');
    final id = model.startBatch(albumId: _album, sources: pick(1));
    await tester.pump(Duration.zero);
    await pumpSheet(tester, id);

    expect(find.text('1 photo couldn’t be opened.'), findsOneWidget);
    expect(find.textContaining('Retry'), findsNothing);
  });

  testWidgets('a skipped photo keeps the sheet open, and closing it hands off',
      (tester) async {
    preparer.failWith = const UploadStageException(
        UploadFailureKind.unprocessable, 'undecodable');
    final dismissed = <String>[];
    final id = model.startBatch(albumId: _album, sources: pick(1));
    await tester.pump(Duration.zero);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<UploadQueueModel>.value(value: model),
        ChangeNotifierProvider<AppState>(create: (_) => AppState()),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => UploadSheet.show(context,
                  batchId: id, onDismiss: (b) async => dismissed.add(b)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1300));
    await tester.pumpAndSettle();
    expect(find.byType(UploadSheet), findsOneWidget,
        reason: 'the user has to read why a photo was skipped');

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.byType(UploadSheet), findsNothing);
    expect(dismissed, [id], reason: 'without Done, closing is the hand off');
  });

  testWidgets('the title names the album once its title has decrypted',
      (tester) async {
    final appState = AppState();
    final id = model.startBatch(albumId: _album, sources: pick(2));
    await tester.pump(Duration.zero);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<UploadQueueModel>.value(value: model),
        ChangeNotifierProvider<AppState>.value(value: appState),
      ],
      child: MaterialApp(home: Scaffold(body: UploadSheet(batchId: id))),
    ));
    await tester.pump();
    expect(find.text('Sunset Trip'), findsNothing);

    appState.setAlbumDisplayName(_album, 'Sunset Trip');
    await tester.pump();
    expect(find.text('Sunset Trip'), findsOneWidget);
  });

  testWidgets('a paused album says it is waiting rather than failing',
      (tester) async {
    uploader.failStage(
        'reserve',
        const UploadStageException(
            UploadFailureKind.rotationPending, 'rotation'));
    final id = model.startBatch(albumId: _album, sources: pick(2));
    await tester.pump(Duration.zero);
    await pumpSheet(tester, id);

    expect(find.textContaining('Waiting to send'), findsOneWidget);
    expect(find.textContaining('Retry'), findsNothing);
  });
}
