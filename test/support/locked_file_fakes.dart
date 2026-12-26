import 'package:sis/core/failure.dart';
import 'package:sis/features/chat/domain/attachment_ref.dart';
import 'package:sis/features/chat/domain/locked_files.dart';

/// Keeps what would have been stored; [answer] is what every upload says.
class FakeLockedFiles implements LockedFileRepository {
  FakeLockedFiles([this.log]);
  final List<String>? log;
  final uploads = <(AttachmentRef, LockedFile)>[];
  Result<void> answer = const Ok(null);

  @override
  Future<Result<void>> upload(
    AttachmentRef ref,
    LockedFile file, {
    void Function(double fraction)? onProgress,
  }) async {
    log?.add('upload');
    uploads.add((ref, file));
    onProgress?.call(1);
    return answer;
  }
}
