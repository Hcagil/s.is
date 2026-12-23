import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/route_stack.dart';
import '../../chat/application/chat_controllers.dart';
import '../../chat/presentation/photo_viewer.dart';
import '../domain/admin_file_entry.dart';

/// Reads only the header: true when the picture is small enough to decode.
Future<bool> adminPictureFits(String path) async {
  // Nothing to read: the viewer shows that, as before.
  if (!File(path).existsSync()) return true;
  try {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    final head = await ui.ImageDescriptor.encoded(buffer);
    final fits = !adminPictureTooBig(head.width, head.height);
    head.dispose();
    buffer.dispose();
    return fits;
  } catch (_) {
    // No readable header: it cannot be decoded either.
    return true;
  }
}

final adminPictureFitsProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, path) => adminPictureFits(path));

/// The bytes of a local photo; a provider so a preview can swap the file read.
final adminPhotoBytesProvider = FutureProvider.autoDispose
    .family<Uint8List, String>((ref, path) => File(path).readAsBytes());

/// Opens a single local photo in the full-screen viewer.
Future<void> showAdminPhoto(BuildContext context, String path) =>
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        settings: fullScreenMedia,
        opaque: false,
        transitionDuration: const Duration(milliseconds: 200),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => ProviderScope(
          overrides: [
            attachmentBytesProvider.overrideWith(
              (ref, p) => ref.watch(adminPhotoBytesProvider(p).future),
            ),
          ],
          // A computer's photo can be huge: decoded at most this wide.
          child: PhotoViewer(paths: [path], cacheWidth: 1600),
        ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
