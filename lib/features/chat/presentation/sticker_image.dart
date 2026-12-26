import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/app_localizations.dart';
import '../application/chat_controllers.dart';
import '../domain/sticker.dart';

/// A sticker drawn [size] square: a starter from the app's assets, one of a
/// locked message from that message's [file], any other from the (cached)
/// bytes of the sticker store.
class StickerImage extends ConsumerWidget {
  /// Creates a sticker image widget.
  const StickerImage({
    super.key,
    required this.stickerId,
    required this.size,
    this.file,
    this.askStore = true,
  });

  /// The ID of the sticker to display.
  final String stickerId;

  /// The size of the sticker image.
  final double size;

  /// The locked file that holds its picture (Message.attachmentPath), or null.
  final String? file;

  /// False: never ask the server for [stickerId]; without a [file] the sticker is shown as not available.
  final bool askStore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final asset = starterAsset(stickerId);
    final Widget image;
    if (asset != null) {
      image = Image.asset(
        asset,
        key: ValueKey('sticker-image-$stickerId'),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
      );
    } else {
      Widget picture(Uint8List bytes) => Image.memory(
        bytes,
        key: ValueKey('sticker-image-$stickerId'),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (context, _, _) => _broken(context),
      );
      final path = file;
      if (path == null && !askStore) {
        image = _broken(context);
      } else {
        image = ref
            .watch(
              path == null
                  ? stickerImageProvider(stickerId)
                  : attachmentBytesProvider(path),
            )
            .when(
              data: picture,
              // My own sticker, just sent: the picture on screen stays while its file is read.
              loading: () =>
                  path != null && ref.exists(stickerImageProvider(stickerId))
                  ? switch (ref.read(stickerImageProvider(stickerId))) {
                      AsyncData(:final value) => picture(value),
                      _ => const SizedBox.shrink(),
                    }
                  : const SizedBox.shrink(),
              error: (_, _) => _broken(context),
            );
      }
    }
    return SizedBox(
      width: size,
      height: size,
      child: Semantics(label: l.stickerLabel, image: true, child: image),
    );
  }

  Widget _broken(BuildContext context) => Tooltip(
    message: AppLocalizations.of(context).stickerLoadFailed,
    child: Icon(
      Icons.broken_image_outlined,
      size: size / 3,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}
