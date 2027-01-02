import 'dart:convert';
import 'dart:typed_data';

import 'attachment_ref.dart';
import 'file_attachment.dart';
import 'link_preview.dart';
import 'message.dart';
import 'poll.dart';
import 'shared_contact.dart';
import 'shared_location.dart';
import 'voice.dart';

/// The longest card link kept in a locked message.
const int maxEnvelopeUrl = 2000;

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Everything a locked message says. The server row says none of it: only who, when, which chat, and the file's path when there is one.
final class LockedContent {
  const LockedContent({
    required this.text,
    this.card,
    this.fileKey,
    this.preview,
    this.photoGroup,
    this.file,
    this.contact = false,
    this.location,
    this.stickerId,
    this.albumCard = false,
    this.albumId,
    this.poll,
    this.edit = 0,
    this.namesChat = false,
  });

  /// The content of [m], a message this phone is about to send or edit (its [Message.attachmentPath] holds the file's key, see [AttachmentRef]).
  factory LockedContent.of(Message m) => LockedContent(
    text: m.body,
    card: m.linkPreview,
    fileKey: m.attachmentPath == null
        ? null
        : AttachmentRef.parse(m.attachmentPath!).key,
    preview: m.attachmentPreview,
    photoGroup: m.photoGroup,
    file: m.file,
    contact: m.contact,
    location: m.location,
    stickerId: m.stickerId,
    albumCard: m.albumCard,
    albumId: m.albumId,
    poll: m.lockedPoll,
  );

  /// The text, a photo's caption, a contact's or a place's lines, an album's name, a poll's question.
  final String text;
  final LinkPreview? card;

  /// Base64 of the key the message's files are locked with; null when it has none.
  final String? fileKey;
  final Uint8List? preview;
  final String? photoGroup;
  final AttachedFile? file;
  final bool contact;
  final SharedLocation? location;

  /// A sticker: its picture is this message's locked file (one that comes with the app has none), so the server never learns which one it is.
  final String? stickerId;
  final bool albumCard;
  final String? albumId;
  final PollDraft? poll;

  /// When this version was written, in milliseconds; 0 for a message that was not edited, or by a version that did not say.
  final int edit;

  /// It says which chat it is for: written by an app that locks every kind.
  final bool namesChat;

  /// What [Message.sealed] says of a message opened from a ciphertext with [hash]: which one it was, and which edit.
  String sealedAs(String hash) => edit == 0 ? hash : '$hash.$edit';

  /// The same content saying [text], without a link card.
  LockedContent withText(String text) => LockedContent(
    text: text,
    fileKey: fileKey,
    preview: preview,
    photoGroup: photoGroup,
    file: file,
    contact: contact,
    location: location,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    poll: poll,
  );

  /// The same content with [preview] as its blurred preview.
  LockedContent withPreview(Uint8List? preview) => LockedContent(
    text: text,
    card: card,
    fileKey: fileKey,
    preview: preview,
    photoGroup: photoGroup,
    file: file,
    contact: contact,
    location: location,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    poll: poll,
  );

  /// Not just a text: only an app at [lockLevelEveryKind] can open it.
  bool get rich =>
      fileKey != null ||
      contact ||
      location != null ||
      stickerId != null ||
      albumCard ||
      poll != null;

  /// [row] carrying this content and nothing else of its own: whatever else the server put into a locked row is dropped. [sealed] = hash of the ciphertext it came from.
  Message on(Message row, {String? sealed}) => Message(
    id: row.id,
    conversationId: row.conversationId,
    senderId: row.senderId,
    body: text,
    createdAt: row.createdAt,
    // Its file is at the one path a locked row may name, whatever the row says: another path would be another message's photo.
    attachmentPath: fileKey == null
        ? null
        : AttachmentRef(
            AttachmentRef.pathOf(row.conversationId, row.id),
            fileKey,
          ).toString(),
    attachmentPreview: preview,
    localImage: row.localImage,
    deletion: row.deletion,
    deletedBy: row.deletedBy,
    deletedByAdmin: row.deletedByAdmin,
    editedAt: row.editedAt,
    replyTo: row.replyTo,
    forwarded: row.forwarded,
    poll: poll != null,
    lockedPoll: poll,
    contact: contact,
    location: location,
    file: file,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    photoGroup: photoGroup,
    linkPreview: card,
    sending: row.sending,
    sealed: sealed,
    sentHash: row.sentHash,
  );
}

/// The hash and the edit in a [Message.sealed].
({String hash, int edit}) readSealed(String sealed) {
  final at = sealed.indexOf('.');
  return at < 0
      ? (hash: sealed, edit: 0)
      : (
          hash: sealed.substring(0, at),
          edit: int.tryParse(sealed.substring(at + 1)) ?? 0,
        );
}

/// The JSON text that is locked (Olm-encrypted) for a text message, see [encodeContent].
String encodeEnvelope({
  required String id,
  required String text,
  LinkPreview? card,
  String? chat,
}) => encodeContent(
  id,
  LockedContent(text: text, card: card),
  chat: chat,
);

/// The JSON text that is locked (Olm-encrypted) for the message [id] (its row id; the receiver rejects a locked message whose id differs from its row).
///
/// A text is `{"v":1,"i":id,"t":text,"lp":card or null}`, which every version reads. Any other kind has `"v":2` and the fields it needs: `k` file key, `pv` blurred preview, `pg` album group, `f` file, `c` contact, `loc` place, `st` sticker, `al` album card, `p` poll.
/// `g` is the [chat] it was written in, so it cannot be shown in another one; versions from before it leave it out and read past it.
/// `e` is when an edited version was written, so an older one cannot take its place; versions from before it read past it too.
/// The card carries url, title, description, site and video only, each capped; its picture path is never included, and a card whose url is longer than [maxEnvelopeUrl] is left out.
String encodeContent(String id, LockedContent c, {String? chat, int edit = 0}) {
  final card = c.card;
  final file = c.file;
  final poll = c.poll;
  final location = c.location;
  final Map<String, Object?> map = {
    'v': c.rich ? 2 : 1,
    'i': id,
    'g': ?chat,
    if (edit > 0) 'e': edit,
    't': c.text,
    'lp': card == null || card.url.toString().length > maxEnvelopeUrl
        ? null
        : {
            'url': card.url.toString(),
            'title': _cap(card.title, LinkPreview.maxTitle),
            if (card.description != null)
              'description': _cap(
                card.description!,
                LinkPreview.maxDescription,
              ),
            if (card.site != null)
              'site': _cap(card.site!, LinkPreview.maxSite),
            if (card.video) 'video': true,
          },
    'k': ?c.fileKey,
    if (c.preview case final preview?) 'pv': base64Encode(preview),
    'pg': ?c.photoGroup,
    if (file != null)
      'f': {
        'n': file.name,
        'm': file.mime,
        's': file.size,
        'd': ?file.durationMs,
        'w': ?file.waveform,
        'x': ?file.transcript,
      },
    if (c.contact) 'c': true,
    if (location != null) 'loc': [location.lat, location.lng],
    'st': ?c.stickerId,
    if (c.albumCard) 'al': c.albumId ?? '',
    if (poll != null)
      'p': {
        'o': cleanPollOptions(poll.options),
        if (poll.multiple) 'm': true,
        if (poll.anonymous) 'a': true,
      },
  };
  return jsonEncode(map);
}

/// Reads the JSON text [json] that [encodeContent] made for the message [id]. Null (never a throw) when it is not valid JSON, not an object, `v` is not 1 or 2, `i` is not exactly [id] (a copy of another message replayed into this row), it names another chat than [chat], or a field is not what this app would have sent. The card is null when `lp` is absent or not a valid card (LinkPreview.fromJson); it never has a picture.
LockedContent? decodeEnvelope(String json, String id, {String? chat}) {
  final Object? map;
  try {
    map = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (map is! Map || map['i'] != id) return null;
  final from = map['g'];
  if (from != null && chat != null && from != chat) return null;
  final text = map['t'];
  if (text is! String) return null;
  final card = LinkPreview.fromJson(map['lp']);
  final at = map['e'];
  final edit = at is int && at > 0 ? at : 0;
  if (map['v'] == 1) {
    return LockedContent(
      text: text,
      card: card,
      edit: edit,
      namesChat: from != null,
    );
  }
  if (map['v'] != 2) return null;
  try {
    return _rich(map, text, card, edit);
  } catch (_) {
    return null; // a wrong type or a value out of range anywhere in it
  }
}

LockedContent? _rich(
  Map<dynamic, dynamic> map,
  String text,
  LinkPreview? card,
  int edit,
) {
  final key = map['k'] as String?;
  if (key != null && !AttachmentRef.isKey(key)) return null;
  final preview = map['pv'] as String?;
  final group = map['pg'] as String?;
  final sticker = map['st'] as String?;
  final album = map['al'] as String?;
  final contact = map['c'] == true;
  for (final v in [group, sticker, if (album != '') album]) {
    if (v != null && !_uuid.hasMatch(v)) return null;
  }
  AttachedFile? file;
  if (map['f'] case final Map<dynamic, dynamic> f) {
    final waveform = f['w'] as String?;
    final transcript = f['x'] as String?;
    file = AttachedFile(
      name: _cap(stripHiddenChars(f['n'] as String), 255),
      mime: f['m'] as String,
      size: f['s'] as int,
      durationMs: f['d'] as int?,
      waveform: waveform,
      transcript: transcript == null
          ? null
          : _cap(transcript, maxTranscriptChars),
    );
    if (file.name.isEmpty ||
        file.size < 0 ||
        !_mime.hasMatch(file.mime) ||
        (file.durationMs ?? 0) < 0 ||
        (waveform?.length ?? 0) > 200) {
      return null;
    }
  }
  SharedLocation? location;
  if (map['loc'] case final List<dynamic> at) {
    location = SharedLocation.fromRow(
      lat: (at[0] as num).toDouble(),
      lng: (at[1] as num).toDouble(),
      body: text,
    );
    if (location == null) return null;
  }
  PollDraft? poll;
  if (map['p'] case final Map<dynamic, dynamic> p) {
    poll = PollDraft(
      question: text,
      options: [for (final o in p['o'] as List<dynamic>) o as String],
      multiple: p['m'] == true,
      anonymous: p['a'] == true,
    );
    if (!poll.isSendable) return null;
  }
  // One kind per message, and a kind with a file has its key.
  final kinds = [
    contact,
    location != null,
    poll != null,
    album != null,
    sticker != null,
    file != null,
  ].where((k) => k).length;
  // A sticker that comes with the app needs no file.
  final keyed = kinds == 0 || file != null;
  if (kinds > 1 || (sticker == null && keyed != (key != null))) return null;
  if (contact && SharedContact.tryParse(text) == null) return null;
  final photo = kinds == 0;
  return LockedContent(
    text: text,
    fileKey: key,
    preview: photo && preview != null && preview.length <= 4000
        ? base64Decode(preview)
        : null,
    photoGroup: photo ? group : null,
    file: file,
    contact: contact,
    location: location,
    stickerId: sticker,
    edit: edit,
    namesChat: map['g'] != null,
    albumCard: album != null,
    albumId: album == '' ? null : album,
    poll: poll,
  );
}

final _mime = RegExp(r'^[^\s/]{1,63}/[^\s/]{1,63}$');

/// Cuts [s] to [max] UTF-16 units without splitting a surrogate pair.
String _cap(String s, int max) {
  if (s.length <= max) return s;
  final String capped = s.substring(0, max);
  final int last = capped.codeUnitAt(capped.length - 1);
  if (last >= 0xD800 && last <= 0xDBFF) {
    return capped.substring(0, capped.length - 1);
  }
  return capped;
}
