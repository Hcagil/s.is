import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Where the computer's direct (private tunnel) door is, opened from the sealed note; kept only in secure storage.
final class AdminEndpoint {
  const AdminEndpoint({
    required this.url,
    required this.token,
    required this.exp,
    required this.issued,
    required this.epoch,
  });
  final String url;
  final String token;

  /// Token end of life, unix seconds.
  final int exp;

  /// When the computer sealed it, unix seconds (never goes back).
  final int issued;

  /// Key epoch it was sealed for.
  final int epoch;
}

/// What this phone keeps for the admin panels: its own key pair, the computer key it confirmed (pinned), and the sequence counters.
final class AdminKeys {
  const AdminKeys({
    required this.secret,
    required this.public,
    this.pinned,
    this.published = false,
    this.ownerSet = false,
    this.pinnedEpoch = 0,
    this.upEpoch = 0,
    this.upSeq = 0,
    this.downEpoch = 0,
    this.downSeq = 0,
    this.endpoint,
    this.localDownEpoch = 0,
    this.localDownSeq = 0,
    this.directRail = false,
  });

  /// 32 bytes.
  final List<int> secret;

  /// 32 bytes.
  final List<int> public;

  /// The computer public key confirmed with the 60-digit code.
  final List<int>? pinned;

  /// This public key was sent to the server.
  final bool published;

  /// The server was told (since the owner_uid version) who owns this key: set_phone_key ran once for it.
  final bool ownerSet;

  /// The server epoch when the code was confirmed.
  final int pinnedEpoch;

  /// Epoch of the last sent up sequence.
  final int upEpoch;

  /// Last sent up sequence.
  final int upSeq;

  /// Epoch of the last applied down sequence.
  final int downEpoch;

  /// Last applied down sequence.
  final int downSeq;

  /// The computer's direct (private tunnel) door, opened from the sealed note.
  final AdminEndpoint? endpoint;

  /// Epoch of the last applied down message on the direct rail, which has its own down numbers.
  final int localDownEpoch;

  /// Sequence of the last applied down message on the direct rail, which has its own down numbers.
  final int localDownSeq;

  /// The down numbers saved last belong to the direct rail (false = the cloud).
  final bool directRail;

  AdminKeys copyWith({
    List<int>? pinned,
    bool? published,
    bool? ownerSet,
    int? pinnedEpoch,
    int? upEpoch,
    int? upSeq,
    int? downEpoch,
    int? downSeq,
    AdminEndpoint? endpoint,
    bool clearEndpoint = false,
    int? localDownEpoch,
    int? localDownSeq,
    bool? directRail,
  }) {
    return AdminKeys(
      secret: secret,
      public: public,
      pinned: pinned ?? this.pinned,
      published: published ?? this.published,
      ownerSet: ownerSet ?? this.ownerSet,
      pinnedEpoch: pinnedEpoch ?? this.pinnedEpoch,
      upEpoch: upEpoch ?? this.upEpoch,
      upSeq: upSeq ?? this.upSeq,
      downEpoch: downEpoch ?? this.downEpoch,
      downSeq: downSeq ?? this.downSeq,
      endpoint: clearEndpoint ? null : (endpoint ?? this.endpoint),
      localDownEpoch: localDownEpoch ?? this.localDownEpoch,
      localDownSeq: localDownSeq ?? this.localDownSeq,
      directRail: directRail ?? this.directRail,
    );
  }

  AdminKeys withoutPin() {
    return AdminKeys(
      secret: secret,
      public: public,
      pinned: null,
      published: published,
      ownerSet: ownerSet,
      pinnedEpoch: 0,
      upEpoch: upEpoch,
      upSeq: upSeq,
      downEpoch: downEpoch,
      downSeq: downSeq,
      endpoint: null,
      localDownEpoch: 0,
      localDownSeq: 0,
      directRail: false,
    );
  }
}

/// The admin panels keys in the platform's secure storage (Keystore / Keychain), in their own entry.
final class AdminKeyStore {
  AdminKeyStore([FlutterSecureStorage? storage])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            // A read error must never delete the key: it throws, and callers retry later.
            aOptions: AndroidOptions(resetOnError: false),
            // This device only: the key must never travel in an iCloud or Finder
            // backup together with the database file.
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  static const _name = 'sis.admin.panels';
  final FlutterSecureStorage _storage;

  Future<void> _lockTail = Future<void>.value();

  /// Runs [body] after every earlier locked call on this store finished (one queue for the one stored record, shared by every repository on it); a failure never blocks the next. Keep slow network calls outside.
  Future<T> locked<T>(Future<T> Function() body) {
    final result = _lockTail.then((_) => body());
    _lockTail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<AdminKeys?> load() async {
    final raw = await _storage.read(key: _name);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final v = json['v'];
      if (v != 1) return null;

      final skBase64 = json['sk'] as String?;
      final pkBase64 = json['pk'] as String?;
      if (skBase64 == null || pkBase64 == null) return null;

      final secret = base64Decode(skBase64);
      final public = base64Decode(pkBase64);
      if (secret.length != 32 || public.length != 32) return null;

      List<int>? pinned;
      final pinBase64 = json['pin'] as String?;
      if (pinBase64 != null) {
        pinned = base64Decode(pinBase64);
        if (pinned.length != 32) return null;
      }

      final published = json['pub'] == true;
      final pinnedEpoch = json['pe'] is int ? json['pe'] as int : 0;
      final upEpoch = json['ue'] is int ? json['ue'] as int : 0;
      final upSeq = json['us'] is int ? json['us'] as int : 0;
      final downEpoch = json['de'] is int ? json['de'] as int : 0;
      final downSeq = json['ds'] is int ? json['ds'] as int : 0;

      AdminEndpoint? endpoint;
      final epJson = json['ep'];
      if (epJson is Map<String, dynamic>) {
        final u = epJson['u'];
        final x = epJson['x'];
        final t = epJson['t'];
        final i = epJson['i'];
        final e = epJson['e'];
        if (u is String && x is String && t is int && i is int && e is int) {
          endpoint = AdminEndpoint(
            url: u,
            token: x,
            exp: t,
            issued: i,
            epoch: e,
          );
        }
      }

      final localDownEpoch = json['le'] is int ? json['le'] as int : 0;
      final localDownSeq = json['ls'] is int ? json['ls'] as int : 0;

      return AdminKeys(
        secret: secret,
        public: public,
        pinned: pinned,
        published: published,
        ownerSet: json['os'] == true,
        pinnedEpoch: pinnedEpoch,
        upEpoch: upEpoch,
        upSeq: upSeq,
        downEpoch: downEpoch,
        downSeq: downSeq,
        endpoint: endpoint,
        localDownEpoch: localDownEpoch,
        localDownSeq: localDownSeq,
        directRail: json['dr'] == true,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> save(AdminKeys keys) async {
    final map = <String, dynamic>{
      'v': 1,
      'sk': base64Encode(keys.secret),
      'pk': base64Encode(keys.public),
      'pin': keys.pinned != null ? base64Encode(keys.pinned!) : null,
      'pub': keys.published,
      'os': keys.ownerSet,
      'pe': keys.pinnedEpoch,
      'ue': keys.upEpoch,
      'us': keys.upSeq,
      'de': keys.downEpoch,
      'ds': keys.downSeq,
      'le': keys.localDownEpoch,
      'ls': keys.localDownSeq,
      'dr': keys.directRail,
      'ep': keys.endpoint == null
          ? null
          : {
              'u': keys.endpoint!.url,
              'x': keys.endpoint!.token,
              't': keys.endpoint!.exp,
              'i': keys.endpoint!.issued,
              'e': keys.endpoint!.epoch,
            },
    };
    await _storage.write(key: _name, value: jsonEncode(map));
  }

  Future<void> delete() async {
    await _storage.delete(key: _name);
  }
}
