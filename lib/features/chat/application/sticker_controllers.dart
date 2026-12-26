part of 'chat_controllers.dart';

/// Stores and reads stickers, favourites and albums.
final stickerRepositoryProvider = Provider<StickerRepository>(
  (_) => throw UnimplementedError('override in main'),
);

/// The stickers this phone's member sent lately.
final recentStickerStoreProvider = Provider<RecentStickerStore>(
  (_) => throw UnimplementedError('override in main'),
);

/// Cuts the subject out of a photo on the phone.
final stickerCutterProvider = Provider<StickerCutter>(
  (_) => throw UnimplementedError('override in main'),
);

/// Turns straight RGBA pixels into a small WebP.
final stickerEncoderProvider = Provider<StickerEncoder>(
  (_) => throw UnimplementedError('override in main'),
);

/// What the sticker panel shows: recent, favourites and the member's albums.
final class StickerLibrary {
  /// Creates the library state.
  const StickerLibrary({
    this.recent = const [],
    this.favourites = const [],
    this.albums = const [],
    this.loaded = false,
  });

  /// Recently sent sticker ids, newest first.
  final List<String> recent;

  /// Favourite sticker ids, newest first.
  final List<String> favourites;

  /// The member's own albums.
  final List<StickerAlbum> albums;

  /// Whether the first load finished.
  final bool loaded;

  /// A copy with the given fields replaced.
  StickerLibrary copyWith({
    List<String>? recent,
    List<String>? favourites,
    List<StickerAlbum>? albums,
    bool? loaded,
  }) {
    return StickerLibrary(
      recent: recent ?? this.recent,
      favourites: favourites ?? this.favourites,
      albums: albums ?? this.albums,
      loaded: loaded ?? this.loaded,
    );
  }
}

/// The member's sticker library.
final stickerLibraryProvider =
    NotifierProvider<StickerLibraryController, StickerLibrary>(
      StickerLibraryController.new,
    );

/// Holds the sticker library; every change method returns the [Failure], or
/// null when it worked.
class StickerLibraryController extends Notifier<StickerLibrary> {
  /// The member's own copies made since the app started: hash of the picture -> the new sticker.
  final _copies = <String, Future<Result<String>>>{};

  @override
  StickerLibrary build() {
    ref.watch(currentUserIdProvider);
    _copies.clear();
    unawaited(refresh());
    return const StickerLibrary();
  }

  /// Loads recents from the phone, favourites and albums from the server;
  /// a failed part keeps what was there.
  Future<void> refresh() async {
    final recent = await ref.read(recentStickerStoreProvider).load();
    final repo = ref.read(stickerRepositoryProvider);
    final favourites = await repo.favourites();
    final albums = await repo.albums();
    if (!ref.mounted) return;
    state = state.copyWith(
      recent: recent,
      favourites: switch (favourites) {
        Ok(:final value) => value,
        Err() => state.favourites,
      },
      albums: switch (albums) {
        Ok(:final value) => value,
        Err() => state.albums,
      },
      loaded: true,
    );
  }

  /// Puts [stickerId] first in the recents.
  Future<void> markUsed(String stickerId) async {
    state = state.copyWith(
      recent: [
        stickerId,
        ...state.recent.where((e) => e != stickerId),
      ].take(30).toList(),
    );
    await ref.read(recentStickerStoreProvider).use(stickerId);
  }

  /// The sticker of [message] as one this member may keep. A locked message's sticker is not theirs to read on the server, which was not told which one it is: its picture, from the message's own file, becomes a new sticker of theirs. Any other is kept by its own id.
  Future<Result<String>> ownSticker(Message message) async {
    final open = _openId(message);
    if (open != null) return Ok(open);
    final id = message.stickerId;
    final path = message.attachmentPath;
    if (id == null || path == null) return const Err(StickerMakeFailure());
    if (!state.loaded) await refresh();
    if (!ref.mounted) return const Err(DeniedFailure());
    final kept =
        state.favourites.contains(id) ||
        state.albums.any((a) => a.stickerIds.contains(id));
    final repository = ref.read(stickerRepositoryProvider);
    final read = await ref.read(chatRepositoryProvider).attachmentBytes(path);
    if (!ref.mounted) return const Err(DeniedFailure());
    switch (read) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        if (!_isSticker(value)) return const Err(StickerMakeFailure());
        final hash = '${sha256.convert(value)}';
        // Already kept, and really this picture: the message only claims the id.
        if (kept) {
          final own = await repository.image(id);
          if (own case Ok(value: final bytes)
              when '${sha256.convert(bytes)}' == hash) {
            return Ok(id);
          }
        }
        final made = await (_copies[hash] ??= repository.create(value));
        if (made is Err) unawaited(_copies.remove(hash));
        return made;
    }
  }

  /// The id of a sticker the server may be asked for: one of the app, or of a message that is not locked.
  static String? _openId(Message message) {
    final id = message.stickerId;
    if (id == null || isStarterSticker(id)) return id;
    return message.attachmentPath == null && message.sealed == null ? id : null;
  }

  /// A WebP the sticker store takes: what comes in a message is only another phone's word.
  static bool _isSticker(Uint8List b) =>
      b.length > 12 &&
      b.length <= 102400 &&
      String.fromCharCodes(b, 0, 4) == 'RIFF' &&
      String.fromCharCodes(b, 8, 12) == 'WEBP';

  /// Adds the sticker of [message] to the favourites (see [ownSticker]).
  Future<Failure?> addFavouriteOf(Message message) async {
    if (_openId(message) case final id?) return addFavourite(id);
    if (!state.loaded) await refresh();
    if (!ref.mounted) return const DeniedFailure();
    // Asked before a copy is made: it would stay behind unused.
    if (state.favourites.length >= maxFavouriteStickers &&
        !state.favourites.contains(message.stickerId)) {
      return const StickerLimitFailure('STKF1');
    }
    return switch (await ownSticker(message)) {
      Ok(:final value) => await addFavourite(value),
      Err(:final failure) => failure,
    };
  }

  /// Puts the sticker of [message] into the album [albumId] (see [ownSticker]).
  Future<Failure?> addToAlbumOf(String albumId, Message message) async {
    if (_openId(message) case final id?) return addToAlbum(albumId, id);
    if (!state.loaded) await refresh();
    if (!ref.mounted) return const DeniedFailure();
    final album = state.albums.where((a) => a.id == albumId).firstOrNull;
    if (album != null &&
        album.stickerIds.length >= maxAlbumStickers &&
        !album.stickerIds.contains(message.stickerId)) {
      return const StickerLimitFailure('STKA2');
    }
    return switch (await ownSticker(message)) {
      Ok(:final value) => await addToAlbum(albumId, value),
      Err(:final failure) => failure,
    };
  }

  /// Adds a sticker to the favourites.
  Future<Failure?> addFavourite(String id) async {
    final result = await ref.read(stickerRepositoryProvider).addFavourite(id);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        state = state.copyWith(
          favourites: [id, ...state.favourites.where((e) => e != id)],
        );
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Removes a sticker from the favourites.
  Future<Failure?> removeFavourite(String id) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .removeFavourite(id);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        state = state.copyWith(
          favourites: state.favourites.where((e) => e != id).toList(),
        );
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Makes a new album called [name]; returns its id or the failure.
  Future<({String? id, Failure? failure})> createAlbum(String name) async {
    final result = await ref.read(stickerRepositoryProvider).createAlbum(name);
    if (!ref.mounted) return (id: null, failure: null);
    switch (result) {
      case Ok(:final value):
        state = state.copyWith(
          albums: [
            ...state.albums,
            StickerAlbum(id: value, name: name.trim(), stickerIds: const []),
          ],
        );
        return (id: value, failure: null);
      case Err(:final failure):
        return (id: null, failure: failure);
    }
  }

  /// Renames an album.
  Future<Failure?> renameAlbum(String albumId, String name) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .renameAlbum(albumId, name);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        state = state.copyWith(
          albums: [
            for (final a in state.albums)
              a.id == albumId ? _with(a, name: name.trim()) : a,
          ],
        );
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Deletes an album.
  Future<Failure?> deleteAlbum(String albumId) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .deleteAlbum(albumId);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        state = state.copyWith(
          albums: state.albums.where((a) => a.id != albumId).toList(),
        );
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Puts a sticker into an album.
  Future<Failure?> addToAlbum(String albumId, String stickerId) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .addToAlbum(albumId, stickerId);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        state = state.copyWith(
          albums: [
            for (final a in state.albums)
              a.id == albumId && !a.stickerIds.contains(stickerId)
                  ? _with(a, ids: [...a.stickerIds, stickerId])
                  : a,
          ],
        );
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Takes a sticker out of an album.
  Future<Failure?> removeFromAlbum(String albumId, String stickerId) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .removeFromAlbum(albumId, stickerId);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        state = state.copyWith(
          albums: [
            for (final a in state.albums)
              a.id == albumId
                  ? _with(
                      a,
                      ids: a.stickerIds.where((e) => e != stickerId).toList(),
                    )
                  : a,
          ],
        );
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// "Add album" on a shared card: copies it into a new own album.
  Future<Failure?> addSharedAlbum(String albumId) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .addSharedAlbum(albumId);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        await refresh();
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// "Add to favourites" on a shared card.
  Future<Failure?> addSharedAlbumToFavourites(String albumId) async {
    final result = await ref
        .read(stickerRepositoryProvider)
        .addSharedAlbumToFavourites(albumId);
    if (!ref.mounted) return null;
    switch (result) {
      case Ok():
        await refresh();
        return null;
      case Err(:final failure):
        return failure;
    }
  }

  /// Encodes [rgba] (512x512 straight RGBA), uploads it as a new sticker,
  /// puts it in [albumId] and, if [favourite], in the favourites.
  Future<Failure?> saveMade(
    Uint8List rgba, {
    required String albumId,
    bool favourite = false,
  }) async {
    final webp = await ref.read(stickerEncoderProvider).encode(rgba);
    if (webp == null) return const StickerMakeFailure();
    final made = await ref.read(stickerRepositoryProvider).create(webp);
    if (!ref.mounted) return null;
    switch (made) {
      case Err(:final failure):
        return failure;
      case Ok(:final value):
        final added = await addToAlbum(albumId, value);
        if (added != null) return added;
        return favourite ? addFavourite(value) : null;
    }
  }

  StickerAlbum _with(StickerAlbum a, {String? name, List<String>? ids}) {
    return StickerAlbum(
      id: a.id,
      name: name ?? a.name,
      stickerIds: ids ?? a.stickerIds,
    );
  }
}

/// The sticker ids of an own or shared album.
final albumStickersProvider = FutureProvider.autoDispose
    .family<List<String>, String>((ref, albumId) async {
      final result = await ref
          .read(stickerRepositoryProvider)
          .albumStickers(albumId);
      return switch (result) {
        Ok(:final value) => value,
        Err(:final failure) => throw failure,
      };
    }, retry: _never);

/// The bytes of a sticker that is not bundled in the app.
final stickerImageProvider = FutureProvider.family<Uint8List, String>((
  ref,
  stickerId,
) async {
  final result = await ref.read(stickerRepositoryProvider).image(stickerId);
  return switch (result) {
    Ok(:final value) => value,
    Err(:final failure) => throw failure,
  };
}, retry: _never);

/// Forgets the recent stickers as soon as the session ends, like
/// [playedVoiceOwnerProvider].
final recentStickerOwnerProvider = Provider<void>((ref) {
  _onSessionEnd(ref, () => ref.read(recentStickerStoreProvider).clear());
});
