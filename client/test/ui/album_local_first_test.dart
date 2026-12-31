import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:miuchio/ui/album/album_copy.dart';
import 'package:miuchio/ui/widgets/encrypted_thumbnail.dart';
import 'package:provider/provider.dart';
import 'package:miuchio/data/api/album_api.dart';
import 'package:miuchio/data/api/api_client.dart';
import 'package:miuchio/data/api/media_api.dart';
import 'package:miuchio/data/models/album_model.dart';
import 'package:miuchio/data/models/member_model.dart';
import 'package:miuchio/data/storage/media_cache_manager.dart';
import 'package:miuchio/data/storage/media_catalog.dart';
import 'package:miuchio/data/storage/media_plaintext_cache.dart';
import 'package:miuchio/data/storage/media_sealed_cache.dart';
import 'package:miuchio/e2ee/album_keys.dart';
import 'package:miuchio/e2ee/media_record.dart';
import 'package:miuchio/ui/providers/app_state.dart';
import 'package:miuchio/ui/screens/album_detail_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../secure_store/mock_secure_key_store.dart';

import 'package:miuchio/ui/providers/upload_queue_model.dart';
import 'upload_scaffold.dart';

// SQLite futures do not settle under widget test fake time
class _FakeCatalog implements MediaCatalog {
  final Map<String, List<MediaRecord>> rows;
  _FakeCatalog([Map<String, List<MediaRecord>>? seed]) : rows = seed ?? {};

  @override
  Future<List<MediaRecord>> listRecordsForAlbum(String albumId,
          {int? limit, int offset = 0}) async =>
      (rows[albumId] ?? const <MediaRecord>[])
          .skip(offset)
          .take(limit ?? 1 << 30)
          .toList();

  @override
  Future<void> reconcileAlbum(String a, List<MediaRecord> records) async {
    rows[a] = List.of(records);
  }
}

class _MockAlbumService extends AlbumService {
  @override
  Future<List<AlbumMember>> listMembers(String albumId) async => [];
}

class _StubMediaApi extends MediaApi {
  final List<MediaRecord>? items;
  final Object? error;
  final Completer<void>? gate;
  int calls = 0;

  _StubMediaApi({this.items, this.error, this.gate}) : super(ApiClient());

  @override
  Future<List<MediaRecord>> listMedia(String _) async {
    calls++;
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
    return items ?? [];
  }

  @override
  void dispose() {}
}

MediaRecord _rec(String id, {DateTime? at}) => MediaRecord(
      id: id,
      albumId: 'album-1',
      uploaderToken: 'tok',
      wrapNonce: Uint8List(12),
      wrapTagCT: Uint8List(48),
      epochTag: 0,
      blobSize: 10,
      blobSha256: Uint8List(32),
      mediaType: 'photo',
      mimeType: 'image/jpeg',
      createdAt: at ?? DateTime.utc(2026),
      thumbWrapNonce: Uint8List(12),
      thumbWrapTagCT: Uint8List(48),
      thumbSize: 5,
      thumbSha256: Uint8List(32),
    );

AlbumModel _album() => AlbumModel(
      id: 'album-1',
      nameCt: null,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late _FakeCatalog catalog;
  late AlbumKeyStore aks;
  late Directory dir;
  late MediaSealedCache sealed;

  setUp(() async {
    catalog = _FakeCatalog();
    final store = MockSecureKeyStore();
    await store.initialize();
    aks = AlbumKeyStore(store);
    await aks.initialize();
    dir = await Directory.systemTemp.createTemp('miuchio_lf');
    sealed =
        await MediaSealedCache.open(rootDir: dir, cacheRootKey: Uint8List(32));
  });

  tearDown(() async {
    await sealed.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Widget wrap(MediaApi api, {AppState? app}) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: app ?? AppState()),
          Provider<AlbumKeyStore>.value(value: aks),
          ChangeNotifierProvider<UploadQueueModel>.value(
              value: idleUploadQueue()),
          Provider<MediaCatalog>.value(value: catalog),
          Provider<MediaCacheManager>.value(
            value: MediaCacheManager(
              plaintext: MediaPlaintextCache(),
              ciphertext: sealed,
              api: api as MediaApiInterface,
              aks: aks,
            ),
          ),
        ],
        child: MaterialApp(
          home: AlbumDetailScreen(
            album: _album(),
            albumService: _MockAlbumService(),
            mediaApi: api,
          ),
        ),
      );

  testWidgets('a cached album paints before the network answers',
      (tester) async {
    await catalog.reconcileAlbum('album-1', [_rec('a'), _rec('b')]);
    final gate = Completer<void>();
    final api = _StubMediaApi(items: [_rec('a'), _rec('b')], gate: gate);

    await tester.pumpWidget(wrap(api));
    await tester.pump(); // local read completes
    await tester.pump();

    expect(find.byType(SliverGrid), findsOneWidget,
        reason: 'grid must render from the catalog while listMedia is pending');
    expect(api.calls, 1, reason: 'the refresh is in flight, not yet answered');

    gate.complete();
    await settle(tester);
  });

  // A grid per day built a first tile for every day, offscreen or not
  testWidgets('an album over many days builds only the photos near the screen',
      (tester) async {
    final days = [
      for (var i = 0; i < 300; i++)
        _rec('d$i', at: DateTime.utc(2025, 1, 1).subtract(Duration(days: i))),
    ];
    await catalog.reconcileAlbum('album-1', days);
    final api = _StubMediaApi(items: days);

    await tester.pumpWidget(wrap(api));
    await settle(tester);

    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.byType(EncryptedThumbnail).evaluate().length, lessThan(30));
  });

  testWidgets('a failed refresh keeps the cached album on screen',
      (tester) async {
    await catalog.reconcileAlbum('album-1', [_rec('a'), _rec('b')]);
    final api = _StubMediaApi(error: Exception('offline'));

    await tester.pumpWidget(wrap(api));
    await settle(tester);

    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.text(AlbumCopy.firstPhoto), findsNothing);
    expect(find.text('Try again'), findsOneWidget,
        reason: 'stale content should offer an explicit refresh');
  });

  testWidgets('an empty album is only declared after an authoritative answer',
      (tester) async {
    final api = _StubMediaApi(items: []);

    await tester.pumpWidget(wrap(api));
    await settle(tester);

    expect(find.byType(SliverGrid), findsNothing);
    expect(find.text(AlbumCopy.firstPhoto), findsOneWidget);
    expect(find.text(AlbumCopy.batchLimit(30)), findsOneWidget);
  });

  testWidgets('a cold album with a failed refresh does not claim to be empty',
      (tester) async {
    final api = _StubMediaApi(error: Exception('offline'));

    await tester.pumpWidget(wrap(api));
    await settle(tester);

    expect(find.text(AlbumCopy.firstPhoto), findsNothing);
    expect(find.textContaining("Couldn't load"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a successful refresh writes the catalog for the next open',
      (tester) async {
    final api = _StubMediaApi(items: [_rec('x'), _rec('y')]);

    await tester.pumpWidget(wrap(api));
    await settle(tester);

    final saved = await catalog.listRecordsForAlbum('album-1');
    expect([for (final r in saved) r.id], ['x', 'y']);
  });

  Finder tile(String id) => find.byKey(ValueKey('m:$id'));

  testWidgets('a confirmed delete stays hidden from a listing that raced it',
      (tester) async {
    final app = AppState()
      ..hideMedia('album-1', 'b')
      ..confirmMediaDeleted('album-1', 'b');
    // Another screen's listing, sent before the delete, still has the photo
    final api = _StubMediaApi(items: [_rec('a'), _rec('b'), _rec('c')]);

    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);

    expect(tile('a'), findsOneWidget);
    expect(tile('b'), findsNothing);
  });

  testWidgets('refused deletes come back in album order', (tester) async {
    final app = AppState();
    final api = _StubMediaApi(items: [_rec('a'), _rec('b'), _rec('c')]);
    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);

    app
      ..hideMedia('album-1', 'a')
      ..hideMedia('album-1', 'b');
    await settle(tester);
    expect(tile('a'), findsNothing);
    expect(tile('b'), findsNothing);

    app
      ..unhideMedia('album-1', 'a')
      ..unhideMedia('album-1', 'b');
    await settle(tester);
    final x = [
      for (final id in ['a', 'b', 'c']) tester.getTopLeft(tile(id)).dx
    ];
    expect(x[0] < x[1] && x[1] < x[2], isTrue, reason: 'order was $x');
  });

  testWidgets('a pending delete keeps the saved copy until the server answers',
      (tester) async {
    final app = AppState()..hideMedia('album-1', 'b');
    final api = _StubMediaApi(items: [_rec('a'), _rec('b')]);
    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);

    expect(tile('b'), findsNothing);
    expect([for (final r in catalog.rows['album-1']!) r.id], ['a', 'b'],
        reason: 'a refused delete must still open offline');
  });

  testWidgets('photos arriving close together share one listing',
      (tester) async {
    final api = _StubMediaApi(items: [_rec('m1')]);
    final app = AppState();
    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);
    final opened = api.calls;

    for (var i = 2; i <= 10; i++) {
      app.notifyMediaAdded('album-1', 'm$i');
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(api.calls, opened + 1, reason: 'the first one shows at once');

    await tester.pump(const Duration(seconds: 5));
    expect(api.calls, opened + 2);

    await tester.pump(const Duration(seconds: 20));
    expect(api.calls, opened + 2, reason: 'nothing new, nothing asked');
  });

  testWidgets('a delete and its own announcement share one listing',
      (tester) async {
    final api = _StubMediaApi(items: [_rec('m1')]);
    final app = AppState();
    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);
    final opened = api.calls;

    for (var i = 0; i < 5; i++) {
      app.notifyMediaRemoved('album-1');
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 2));
    expect(api.calls, opened + 1);
  });

  test('Activity reuses the listing an open album just made', () async {
    final api = _StubMediaApi(items: [_rec('m1')]);
    await api.refreshListing('u', 'album-1', (3, 1));
    await api.listing('u', 'album-1', (3, 1));
    expect(api.calls, 1);

    await api.listing('u', 'album-1', (4, 2));
    expect(api.calls, 2);

    api.forgetAlbum('album-1');
    await api.listing('u', 'album-1', (4, 2));
    expect(api.calls, 3);
  });

  testWidgets('a listing that lands after the album was wiped writes nothing',
      (tester) async {
    final gate = Completer<void>();
    final api = _StubMediaApi(items: [_rec('m1')], gate: gate);
    final app = AppState()..setAlbums([_album()]);
    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);

    app.beginRemoval('album-1');
    gate.complete();
    await settle(tester);
    expect(catalog.rows, isEmpty);
  });

  testWidgets('an event from before the album was opened is not news',
      (tester) async {
    final api = _StubMediaApi(items: [_rec('m1')]);
    final app = AppState()
      ..notifyMediaAdded('album-1', 'm1')
      ..notifyMediaRemoved('album-1');
    await tester.pumpWidget(wrap(api, app: app));
    await settle(tester);
    final opened = api.calls;

    app.setUnreadNotifications(true);
    await tester.pump(const Duration(seconds: 6));
    expect(api.calls, opened);
  });

  test('only the last few albums keep their listing', () async {
    final api = _StubMediaApi(items: [_rec('m1')]);
    for (final id in ['a', 'b', 'c', 'd']) {
      await api.listing('u', id, 0);
    }
    await api.listing('u', 'd', 0);
    expect(api.calls, 4);
    await api.listing('u', 'a', 0);
    expect(api.calls, 5);
  });

  test('a deletion this phone made is not news when announced', () {
    final app = AppState()..hideMedia('album-1', 'm1');
    expect(app.confirmMediaDeleted('album-1', 'm1'), isTrue);
    expect(app.confirmMediaDeleted('album-1', 'm1'), isFalse);
  });
}
