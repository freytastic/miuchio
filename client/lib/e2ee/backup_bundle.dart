import 'dart:convert';
import 'dart:typed_data';

import 'package:miuchio/crypto/canonical_json.dart';

import 'album_authority.dart';
import 'identity.dart';

const int kBackupBundleVersion = 1;
const int _kKeyLen = 32;

final RegExp _kUuidRe =
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final RegExp _kAlbumHexRe = RegExp(r'^[0-9a-f]{32}$');

// Anything but an exact, complete bundle for this account. Never partial
class BackupBundleInvalid implements Exception {
  final String reason;
  const BackupBundleInvalid(this.reason);
  @override
  String toString() => 'BackupBundleInvalid($reason)';
}

class BackupAlbumKey {
  final String albumHex;
  final int epoch;
  final Uint8List mk;
  const BackupAlbumKey(
      {required this.albumHex, required this.epoch, required this.mk});
}

// IdentityPinStore's state in its own field names and key formats
class BackupTrust {
  final Map<String, String> pins;
  final Map<String, int> verified;
  final Map<String, String> signers;
  final List<String> creating;
  final Map<String, String> authority;
  const BackupTrust({
    required this.pins,
    required this.verified,
    required this.signers,
    required this.creating,
    required this.authority,
  });
}

class BackupBundle {
  final String userId;
  final Uint8List ik;
  final Uint8List lk;
  final Map<SpkSlot, Uint8List> spks;
  // Stored as found, absent when absent. Other slots carry no timestamp
  final int? spkTs;
  final int? spkConflictTs;
  final Map<int, Uint8List> opks;
  final bool identityPublished;
  final bool initialOpksPublished;
  final List<BackupAlbumKey> albumKeys;
  final BackupTrust trust;

  const BackupBundle({
    required this.userId,
    required this.ik,
    required this.lk,
    required this.spks,
    required this.spkTs,
    required this.spkConflictTs,
    required this.opks,
    required this.identityPublished,
    required this.initialOpksPublished,
    required this.albumKeys,
    required this.trust,
  });

  Uint8List encode() {
    final albums = [...albumKeys]..sort((a, b) {
        final c = a.albumHex.compareTo(b.albumHex);
        return c != 0 ? c : a.epoch.compareTo(b.epoch);
      });
    final opkIdx = opks.keys.toList()..sort();
    return CanonicalJson.encode({
      'v': kBackupBundleVersion,
      'user_id': userId,
      'ik': base64Encode(ik),
      'lk': base64Encode(lk),
      'spk': {
        for (final e in spks.entries) e.key.name: base64Encode(e.value),
      },
      if (spkTs != null) 'spk_ts': spkTs,
      if (spkConflictTs != null) 'spk_conflict_ts': spkConflictTs,
      'opks': [
        for (final i in opkIdx) {'idx': i, 'key': base64Encode(opks[i]!)},
      ],
      'flags': {
        'identity_published': identityPublished,
        'initial_opks_published': initialOpksPublished,
      },
      'albums': [
        for (final a in albums)
          {'album': a.albumHex, 'epoch': a.epoch, 'mk': base64Encode(a.mk)},
      ],
      'trust': {
        'p': trust.pins,
        'v': trust.verified,
        's': trust.signers,
        'c': [...trust.creating]..sort(),
        'a': trust.authority,
      },
    });
  }

  // Accepts only the exact bytes encode() would write for a valid bundle of
  // this account, which also refuses duplicate JSON keys and reordering
  static BackupBundle decode(Uint8List bytes, {required String userId}) {
    final Object? root;
    try {
      root = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const BackupBundleInvalid('not json');
    }
    final m = _object(root, 'bundle', required: const {
      'v', 'user_id', 'ik', 'lk', 'spk', 'opks', 'flags', 'albums', 'trust', //
    }, optional: const {
      'spk_ts', 'spk_conflict_ts', //
    });
    if (m['v'] != kBackupBundleVersion) {
      throw const BackupBundleInvalid('unknown version');
    }
    final owner = m['user_id'];
    if (owner is! String || !_kUuidRe.hasMatch(owner)) {
      throw const BackupBundleInvalid('user_id');
    }
    if (owner != userId) throw const BackupBundleInvalid('another account');

    final spkJson = _object(m['spk'], 'spk', required: const {
      'current'
    }, optional: {
      for (final s in SpkSlot.values) s.name,
    });
    final spks = {
      for (final s in SpkSlot.values)
        if (spkJson.containsKey(s.name)) s: _key(spkJson[s.name], 'spk'),
    };

    final opks = <int, Uint8List>{};
    for (final o in _list(m['opks'], 'opks')) {
      final e = _object(o, 'opk', required: const {'idx', 'key'});
      final idx = _count(e['idx'], 'opk idx');
      if (opks.containsKey(idx)) throw const BackupBundleInvalid('opk twice');
      opks[idx] = _key(e['key'], 'opk');
    }

    final flags = _object(m['flags'], 'flags',
        required: const {'identity_published', 'initial_opks_published'});

    final albums = <BackupAlbumKey>[];
    final seen = <String>{};
    for (final a in _list(m['albums'], 'albums')) {
      final e = _object(a, 'album', required: const {'album', 'epoch', 'mk'});
      final hex = e['album'];
      if (hex is! String || !_kAlbumHexRe.hasMatch(hex)) {
        throw const BackupBundleInvalid('album id');
      }
      final epoch = _count(e['epoch'], 'epoch');
      if (!seen.add('$hex.$epoch')) {
        throw const BackupBundleInvalid('album key twice');
      }
      albums.add(BackupAlbumKey(
          albumHex: hex, epoch: epoch, mk: _key(e['mk'], 'album key')));
    }

    final bundle = BackupBundle(
      userId: owner,
      ik: _key(m['ik'], 'ik'),
      lk: _key(m['lk'], 'lk'),
      spks: spks,
      spkTs: m.containsKey('spk_ts') ? _count(m['spk_ts'], 'spk_ts') : null,
      spkConflictTs: m.containsKey('spk_conflict_ts')
          ? _count(m['spk_conflict_ts'], 'spk_conflict_ts')
          : null,
      opks: opks,
      identityPublished: _bool(flags['identity_published']),
      initialOpksPublished: _bool(flags['initial_opks_published']),
      albumKeys: albums,
      trust: _trust(m['trust']),
    );
    final again = bundle.encode();
    final same = again.length == bytes.length &&
        Iterable<int>.generate(bytes.length).every((i) => again[i] == bytes[i]);
    again.fillRange(0, again.length, 0);
    if (!same) {
      bundle.zero();
      throw const BackupBundleInvalid('not canonical');
    }
    return bundle;
  }

  void zero() {
    for (final k in [ik, lk, ...spks.values, ...opks.values]) {
      k.fillRange(0, k.length, 0);
    }
    for (final a in albumKeys) {
      a.mk.fillRange(0, a.mk.length, 0);
    }
  }
}

BackupTrust _trust(Object? v) {
  final t = _object(v, 'trust', required: const {'p', 'v', 's', 'c', 'a'});
  // Keyed by album hex and base64 member token, as the pin store writes them
  Map<String, String> ikMap(Object? v, String what) => {
        for (final e in _object(v, what).entries)
          _memberKey(e.key, what): base64Encode(_key(e.value, what)),
      };
  final creating = <String>[];
  for (final c in _list(t['c'], 'creating')) {
    if (c is! String || !_kUuidRe.hasMatch(c) || creating.contains(c)) {
      throw const BackupBundleInvalid('creating');
    }
    creating.add(c);
  }
  return BackupTrust(
    pins: ikMap(t['p'], 'pin'),
    verified: {
      for (final e in _object(t['v'], 'verified').entries)
        _verifiedPair(e.key): _count(e.value, 'verified'),
    },
    signers: ikMap(t['s'], 'signer'),
    creating: creating,
    authority: {
      for (final e in _object(t['a'], 'authority').entries)
        _albumHex(e.key, 'authority'): _adminChain(e.value),
    },
  );
}

String _albumHex(String s, String what) =>
    _kAlbumHexRe.hasMatch(s) ? s : throw BackupBundleInvalid('$what album');

String _memberKey(String k, String what) {
  final at = k.indexOf(':');
  if (at < 0) throw BackupBundleInvalid(what);
  _albumHex(k.substring(0, at), what);
  if (_b64(k.substring(at + 1), what).isEmpty) throw BackupBundleInvalid(what);
  return k;
}

// Two identity keys, mine then the peer's
String _verifiedPair(String k) {
  final parts = k.split('|');
  if (parts.length != 2) throw const BackupBundleInvalid('verified');
  for (final p in parts) {
    _key(p, 'verified');
  }
  return k;
}

// Only the exact text AdminChain.encode writes
String _adminChain(Object? v) {
  if (v is! String) throw const BackupBundleInvalid('authority');
  final AdminChain chain;
  try {
    chain = AdminChain.decode(v);
  } catch (_) {
    throw const BackupBundleInvalid('authority');
  }
  final ok = chain.encode() == v &&
      chain.anchorTerm >= 0 &&
      (chain.headHash == null || chain.headHash!.length == _kKeyLen) &&
      chain.admins.isNotEmpty &&
      chain.admins.entries.every((e) =>
          e.key >= chain.anchorTerm &&
          e.value.token.isNotEmpty &&
          e.value.ikPub.length == _kKeyLen &&
          e.value.lkPub.length == _kKeyLen &&
          e.value.generation >= 0);
  return ok ? v : throw const BackupBundleInvalid('authority');
}

// Without required, any keys are allowed, as in the trust maps
Map<String, dynamic> _object(Object? v, String what,
    {Set<String>? required, Set<String> optional = const {}}) {
  if (v is! Map<String, dynamic>) throw BackupBundleInvalid(what);
  if (required != null) {
    for (final k in required) {
      if (!v.containsKey(k)) throw BackupBundleInvalid('$what missing $k');
    }
    for (final k in v.keys) {
      if (!required.contains(k) && !optional.contains(k)) {
        throw BackupBundleInvalid('$what has $k');
      }
    }
  }
  return v;
}

List<dynamic> _list(Object? v, String what) =>
    v is List<dynamic> ? v : throw BackupBundleInvalid(what);

int _count(Object? v, String what) =>
    v is int && v >= 0 ? v : throw BackupBundleInvalid(what);

bool _bool(Object? v) =>
    v is bool ? v : throw const BackupBundleInvalid('flag');

Uint8List _key(Object? v, String what) {
  if (v is! String) throw BackupBundleInvalid(what);
  final bytes = _b64(v, what);
  if (bytes.length != _kKeyLen) throw BackupBundleInvalid('$what length');
  return bytes;
}

// Standard padded base64 only, so one value has one spelling
Uint8List _b64(String s, String what) {
  try {
    final bytes = base64Decode(s);
    if (base64Encode(bytes) == s) return bytes;
  } on FormatException {
    // Falls through to the refusal
  }
  throw BackupBundleInvalid(what);
}
