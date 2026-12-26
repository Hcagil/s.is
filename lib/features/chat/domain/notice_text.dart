import '../../../l10n/app_localizations.dart';
import 'attachment_ref.dart';
import 'message.dart';

/// What a notification says for [m], a message opened on this phone: for every kind the words the server uses for an ordinary message (push_targets_for_message). A text is given whole.
String noticeText(Message m, AppLocalizations l) {
  final body = m.body.replaceAll(_outerSpaces, '');
  final file = m.file;
  if (m.stickerId != null) return l.noticeSticker;
  if (m.albumCard) return l.noticeAlbum;
  if (m.poll) return l.noticePoll(_cut(body, 120));
  if (m.location != null) return l.noticePlace;
  if (m.contact) {
    return l.noticeContact(
      String.fromCharCodes(body.split('\n').first.runes.take(60)),
    );
  }
  if (!m.hasAttachment) return m.body;
  if (body.isNotEmpty) return _cut(body, 120);
  if (file == null) return l.noticePhoto;
  if (file.isVoice) return l.noticeVoice;
  if (file.isVideo) return l.noticeVideo;
  return l.noticeFile(_cut(file.name, 100));
}

final _outerSpaces = RegExp(r'^ +| +$');

/// [s] cut to [max] characters: a longer one keeps max - 1 and gets an ellipsis.
String _cut(String s, int max) => s.runes.length <= max
    ? s
    : '${String.fromCharCodes(s.runes.take(max - 1))}…';

/// What opens the small picture the notification of [m] shows (stored locked beside its file, see AttachmentRef.beside): the file's key, and whether it is a video's cover. Null for a kind without one and for a file that is not locked.
({String key, bool video})? noticePicture(Message m) {
  final path = m.attachmentPath;
  final file = m.file;
  if (path == null || m.stickerId != null) return null;
  final video = file != null && file.isVideo && file.mime.startsWith('video/');
  if (file != null && !video) return null;
  final key = AttachmentRef.parse(path).key;
  return key == null ? null : (key: key, video: video);
}
