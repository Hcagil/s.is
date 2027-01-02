import 'dart:math' as math;
import 'dart:typed_data';

import '../../../core/date_label.dart';
import 'file_attachment.dart';
import 'link_preview.dart';
import 'poll.dart';
import 'shared_contact.dart';
import 'shared_location.dart';
import 'sticker.dart';
import 'video.dart';
import 'voice.dart';

/// The longest body the database will accept, per the check constraint on
/// `public.messages.body`.
const int maxMessageLength = 4000;

/// A body longer than this shows cut with a "Show more" button in its bubble.
const int foldMessageAfter = 1200;

/// A random RFC 4122 v4 UUID, lowercase and hyphenated -- generated on the
/// phone as a text message's id, so a retried send after a lost answer is
/// idempotent: the server sees the same id twice and the second insert is a
/// primary-key conflict, read back as success, never a duplicate message.
String randomMessageId() {
  final random = math.Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
  String hex(int start, int end) => bytes
      .sublist(start, end)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

/// Whether [body] alone would be accepted as a message.
///
/// This is the rule for a TEXT-only message, applied before the round trip so
/// the composer can refuse instead of surfacing a constraint violation. It is
/// deliberately stricter than `messages_body_check`, which since attachments
/// also accepts an empty body when a message carries an image — a caption-less
/// photo goes through `sendImage`, never through here.
bool isSendableBody(String body) {
  final trimmed = body.trim();
  return trimmed.isNotEmpty && trimmed.length <= maxMessageLength;
}

/// The stored chat-list preview of a photo sent without text; the list translates it (see chatPreviewLine).
const String photoPreviewText = 'Photo';

/// The stored chat-list preview of a message deleted for everyone; the list translates it (see chatPreviewLine).
const String deletedPreviewText = 'This message was deleted';

/// The one-line preview of a message in the conversation list. An image sent
/// without a caption has an empty body, which would read as "no messages".
/// A poll shows [pollPreview] of its question, a contact [contactPreview]
/// of its name, a file [filePreview] of its name, a location
/// [locationPreviewText], a voice message [voicePreview].
String previewText(Message message) => message.stickerId != null
    ? stickerPreviewText
    : message.albumCard
    ? stickerAlbumPreviewText
    : message.poll
    ? pollPreview(message.body)
    : message.location != null
    ? locationPreviewText
    : message.contact
    ? contactPreview(message.body)
    : message.file != null
    ? (message.file!.isVoice
          ? voicePreview
          : message.file!.isVideo
          ? videoPreview
          : filePreview(message.file!.name))
    : message.body.isNotEmpty
    ? message.body
    : (message.isPhoto ? photoPreviewText : '');

/// The local clock time of [at], always HH:MM -- whatever day it falls on.
/// What a chat bubble shows: unlike [previewTime] it never falls back to a date, since a bubble is already anchored in its conversation's order.
String clockTime(DateTime at) =>
    '${twoDigit(at.toLocal().hour)}:${twoDigit(at.toLocal().minute)}';

/// The time shown next to a preview: the clock time today, the date before.
String previewTime(DateTime at, DateTime now) =>
    isSameLocalDay(at, now) ? clockTime(at) : dateTail(at);

/// One message in a conversation.
final class Message {
  const Message({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.body,
    required this.createdAt,
    this.attachmentPath,
    this.attachmentPreview,
    this.localImage,
    this.deletion,
    this.deletedBy,
    this.deletedByAdmin = false,
    this.editedAt,
    this.replyTo,
    this.forwarded = false,
    this.poll = false,
    this.lockedPoll,
    this.contact = false,
    this.location,
    this.file,
    this.stickerId,
    this.albumCard = false,
    this.albumId,
    this.photoGroup,
    this.linkPreview,
    this.adminMsg,
    this.sending = false,
    this.ciphertext,
    this.olmType,
    this.sealed,
    this.sentHash,
  });

  final String id;
  final String conversationId;
  final String senderId;
  final String body;
  final DateTime createdAt;

  /// Base64 Olm message of a locked text as the server holds it (null for plain rows and after it was opened); never stored on the phone.
  final String? ciphertext;

  /// 0 pre-key, 1 normal; set exactly when [ciphertext] is.
  final int? olmType;

  /// Hash of the ciphertext this stored plaintext was opened from (null for plain rows and for the sender's own copy); it lets a later copy of the same row be skipped and a changed one (an edit) be opened again.
  final String? sealed;

  /// Hash of the ciphertext this phone sent with this very text: set only on the answer to its own send or edit, never on a row read back.
  final String? sentHash;

  /// Storage key of an attached file, or null for a message without one. For a locked file it also carries the key that opens it (see AttachmentRef).
  final String? attachmentPath;

  /// The tiny preview sent with a photo, shown blurred until the photo loads.
  final Uint8List? attachmentPreview;

  /// The sender's own photo while it is still uploading: shown at once from
  /// the phone, before the server has it. Such a message is not yet stored.
  final Uint8List? localImage;

  bool get hasAttachment => attachmentPath != null || localImage != null;

  /// A photo: a locked sticker carries its picture as a file too, and is none.
  bool get isPhoto => hasAttachment && file == null && stickerId == null;

  /// The message this one answers, in the same conversation.
  final String? replyTo;

  /// A copy of a message from another conversation.
  final bool forwarded;

  /// A poll: [body] is its question; options and votes live in the poll tables.
  final bool poll;

  /// The options and settings of a poll sent locked: they are in no table of the server. Null for every other message.
  final PollDraft? lockedPoll;

  /// A shared phone contact: [body] is the name, a line break, the number
  /// (see SharedContact). Its body never changes.
  final bool contact;

  /// A shared place (see SharedLocation): [body] is its name and address; the
  /// coordinates are in the location columns. Its body never changes.
  final SharedLocation? location;

  /// The file this message carries (name, type, size), or null. A file
  /// message has an empty body; while it uploads it has [sending] set and no
  /// [attachmentPath] yet.
  final AttachedFile? file;

  /// The sticker this message is (a sticker message has an empty body), or null.
  final String? stickerId;

  /// A shared sticker album card: [body] is the album's name. Its body never changes.
  final bool albumCard;

  /// The shared album's id, null when the album was deleted afterwards.
  final String? albumId;

  /// Photos picked together share one id; 2 or more in a row from one sender are drawn as one album bubble. Null for every other message. Not the sticker [albumId].
  final String? photoGroup;

  /// The link card this text message carries (title, picture, site), or null.
  /// Old messages, and messages sent before the preview was ready, have none.
  final LinkPreview? linkPreview;

  /// The machine-readable form of a reply in a staff chat ({k: key, e: email, ...}); the app words it in its own language. Null for every other message.
  final Map<String, dynamic>? adminMsg;

  /// True for a text-only message shown at once, before the server has
  /// answered -- like [localImage] but with nothing to display in the
  /// bubble itself, only the pending state ([isPending]).
  final bool sending;

  /// Set when it was deleted for everyone; its content is gone.
  final MessageDeletion? deletion;

  /// Who deleted it for everyone: its sender, or a group admin.
  final String? deletedBy;

  /// When the sender last edited this message's body, or null if never
  /// edited. No history is kept: only the latest body survives.
  final DateTime? editedAt;

  bool get isDeleted => deletion != null;

  /// A group admin deleted it, not its sender (the server's deleted_by_admin).
  final bool deletedByAdmin;

  bool get isEdited => editedAt != null;

  /// Whether [me] may delete this for everyone at [now]: it is stored, not yet
  /// deleted, and either theirs and under [deleteForEveryoneWindow] old, or
  /// [admin] (a group admin may delete any member's message at any age). The server checks too.
  bool canDeleteForEveryone(
    String me, {
    required DateTime now,
    bool admin = false,
  }) =>
      !isPending &&
      deletion == null &&
      (admin ||
          (senderId == me &&
              now.difference(createdAt) < deleteForEveryoneWindow));

  /// Whether [me] may still edit this message at [now]: their own, stored,
  /// not deleted, not forwarded, and under 6 hours old (the server checks
  /// too).
  bool canEdit(String me, DateTime now) =>
      senderId == me &&
      !isPending &&
      deletion == null &&
      !forwarded &&
      !poll &&
      !contact &&
      location == null &&
      file == null &&
      stickerId == null &&
      !albumCard &&
      now.difference(createdAt) < deleteForEveryoneWindow;

  /// Still on its way to the server: a photo shown from the phone before
  /// the upload lands, or a text message shown before the server answers.
  bool get isPending =>
      sending || (localImage != null && attachmentPath == null);

  /// Whether a reaction may go on this message: it is stored and not deleted.
  /// The system chat refuses them too; that is the conversation's rule,
  /// checked where the conversation is known.
  bool get canReact => !isPending && !isDeleted;

  /// Whether this is the pending photo bubble that [stored] is the stored
  /// row of: same caption and the same preview bytes, which each photo has of
  /// its own, so two photos in the air with one caption pair up correctly.
  /// ponytail: a side without a preview matches on caption alone.
  bool isPendingOf(Message stored) {
    if (localImage == null || attachmentPath != null) return false;
    if (body != stored.body) return false;
    final a = attachmentPreview, b = stored.attachmentPreview;
    if (a == null || b == null) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// A copy of this message carrying [bytes] as its [localImage]: a stored
  /// photo message keeps showing the phone's own copy of the photo it was
  /// sent from, so nothing is swapped when the stored row replaces the
  /// pending bubble.
  Message withLocalImage(Uint8List? bytes) => Message(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    attachmentPath: attachmentPath,
    attachmentPreview: attachmentPreview,
    localImage: bytes,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    photoGroup: photoGroup,
    linkPreview: linkPreview,
    adminMsg: adminMsg,
    deletion: deletion,
    deletedBy: deletedBy,
    deletedByAdmin: deletedByAdmin,
    editedAt: editedAt,
    replyTo: replyTo,
    forwarded: forwarded,
    poll: poll,
    lockedPoll: lockedPoll,
    contact: contact,
    location: location,
    file: file,
    sending: sending,
    sealed: sealed,
    sentHash: sentHash,
  );

  /// A copy carrying [bytes] as its [attachmentPreview] (a first read leaves
  /// previews out; they arrive in one batched read).
  Message withPreview(Uint8List? bytes) => Message(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    attachmentPath: attachmentPath,
    attachmentPreview: bytes,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    photoGroup: photoGroup,
    linkPreview: linkPreview,
    adminMsg: adminMsg,
    localImage: localImage,
    deletion: deletion,
    deletedBy: deletedBy,
    deletedByAdmin: deletedByAdmin,
    editedAt: editedAt,
    replyTo: replyTo,
    forwarded: forwarded,
    poll: poll,
    lockedPoll: lockedPoll,
    contact: contact,
    location: location,
    file: file,
    sending: sending,
    sealed: sealed,
    sentHash: sentHash,
  );

  /// A copy carrying [text] as its body and [card] as its link card, with no ciphertext: the sender's own readable copy of a locked text (whose stored row only holds the placeholder), or a received one opened on this phone ([sealed] = hash of the ciphertext it came from), or the locked placeholder when it could not be opened.
  Message withPlain(String text, LinkPreview? card, {String? sealed}) =>
      Message(
        id: id,
        conversationId: conversationId,
        senderId: senderId,
        body: text,
        createdAt: createdAt,
        attachmentPath: attachmentPath,
        attachmentPreview: attachmentPreview,
        stickerId: stickerId,
        albumCard: albumCard,
        albumId: albumId,
        photoGroup: photoGroup,
        linkPreview: card,
        adminMsg: adminMsg,
        localImage: localImage,
        deletion: deletion,
        deletedBy: deletedBy,
        deletedByAdmin: deletedByAdmin,
        editedAt: editedAt,
        replyTo: replyTo,
        forwarded: forwarded,
        poll: poll,
        lockedPoll: lockedPoll,
        contact: contact,
        location: location,
        file: file,
        sending: sending,
        sealed: sealed,
        sentHash: sentHash,
      );

  /// A copy whose file is [path] (see [attachmentPath]).
  Message withAttachment(String? path) => Message(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    attachmentPath: path,
    attachmentPreview: attachmentPreview,
    localImage: localImage,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    photoGroup: photoGroup,
    linkPreview: linkPreview,
    adminMsg: adminMsg,
    deletion: deletion,
    deletedBy: deletedBy,
    deletedByAdmin: deletedByAdmin,
    editedAt: editedAt,
    replyTo: replyTo,
    forwarded: forwarded,
    poll: poll,
    lockedPoll: lockedPoll,
    contact: contact,
    location: location,
    file: file,
    sending: sending,
    sealed: sealed,
  );

  /// A copy carrying [attached]: a video's shrunk copy has another size than the one its bubble was made with.
  Message withFile(AttachedFile attached) => Message(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    replyTo: replyTo,
    forwarded: forwarded,
    file: attached,
    sending: sending,
  );

  /// A copy of this message carrying [group] as its [photoGroup] (null takes it out of any album).
  Message withPhotoGroup(String? group) => Message(
    id: id,
    conversationId: conversationId,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    attachmentPath: attachmentPath,
    attachmentPreview: attachmentPreview,
    localImage: localImage,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    photoGroup: group,
    linkPreview: linkPreview,
    adminMsg: adminMsg,
    deletion: deletion,
    deletedBy: deletedBy,
    deletedByAdmin: deletedByAdmin,
    editedAt: editedAt,
    replyTo: replyTo,
    forwarded: forwarded,
    poll: poll,
    lockedPoll: lockedPoll,
    contact: contact,
    location: location,
    file: file,
    sending: sending,
    sealed: sealed,
    sentHash: sentHash,
  );

  /// Whether [userId] wrote this message; decides which side it is drawn on.
  bool isFrom(String userId) => senderId == userId;

  /// A copy that is no longer pending: what the send queue shows once the
  /// server stored it.
  Message stored() => Message(
    id: id,
    stickerId: stickerId,
    albumCard: albumCard,
    albumId: albumId,
    photoGroup: photoGroup,
    linkPreview: linkPreview,
    adminMsg: adminMsg,
    conversationId: conversationId,
    senderId: senderId,
    body: body,
    createdAt: createdAt,
    attachmentPath: attachmentPath,
    attachmentPreview: attachmentPreview,
    localImage: localImage,
    deletion: deletion,
    deletedBy: deletedBy,
    deletedByAdmin: deletedByAdmin,
    editedAt: editedAt,
    replyTo: replyTo,
    forwarded: forwarded,
    poll: poll,
    lockedPoll: lockedPoll,
    contact: contact,
    location: location,
    file: file,
    sentHash: sentHash,
  );
}

/// Whether [messages] (oldest first) at [index] starts a run: the first
/// message, or one whose sender differs from the message before it. A group
/// conversation names the sender only at the start of each run.
bool startsRun(List<Message> messages, int index) =>
    index == 0 || messages[index - 1].senderId != messages[index].senderId;

/// How long after sending a message its sender may still edit it.
const deleteForEveryoneWindow = Duration(hours: 6);

/// What a delete for everyone left behind: `vanished` is a delete by the
/// sender within [vanishWindow] of sending (as if never sent); every other
/// one leaves the "This message was deleted" `placeholder`.
enum MessageDeletion { vanished, placeholder }

/// A sender's own delete for everyone inside this age vanishes. Mirrors the
/// server rule in public.delete_message (the server stays the authority).
const vanishWindow = Duration(minutes: 15);

/// What the server will leave behind, so the screen can show it at the tap.
MessageDeletion deletionOnDelete({
  required bool ownMessage,
  required DateTime createdAt,
  required DateTime now,
}) => ownMessage && now.difference(createdAt) < vanishWindow
    ? MessageDeletion.vanished
    : MessageDeletion.placeholder;

/// Mirrors public.fold_search exactly: İ, I and ı all fold to plain 'i',
/// then the rest is lowercased -- so "istanbul" matches "İstanbul",
/// "ISTANBUL" and "ıstanbul" the same way the server's search does.
String foldSearch(String input) {
  return input
      .replaceAll('İ', 'i')
      .replaceAll('I', 'i')
      .replaceAll('ı', 'i')
      .toLowerCase();
}

/// Whether [query] is worth a search: at least three letters or digits (any
/// script) once trimmed. Symbol-only or emoji-only queries never search --
/// the server's search_messages enforces the same rule, so this only saves
/// the round trip.
bool isSearchable(String query) =>
    RegExp(r'[\p{L}\p{N}]', unicode: true).allMatches(query.trim()).length >= 3;

/// One action a member may take on a message: reply, forward, edit their
/// own text/caption, delete for me / delete for everyone (two separate rows),
/// copy the text (tap menu only), pin (shown greyed, not built yet); retract
/// your vote / stop your own poll (polls only).
enum MessageAction {
  reply,
  forward,
  edit,
  deleteForMe,
  copy,
  pin,
  unpin,
  retractVote,
  stopPoll,
  stickerFavourite,
  stickerAlbum,
}

/// The actions [me] may take on [message] at [now], in the order they are
/// offered -- reply and forward need a stored message with something in
/// it; edit is the sender's own message within [deleteForEveryoneWindow].
/// The swipe row offers one Delete (the box decides about "for everyone").
/// This is the single source of truth for "what does this message allow":
/// both the swipe action row and each bubble's screen-reader custom actions
/// read it, so the rule lives once.
List<MessageAction> allowedMessageActions(
  Message message, {
  required String? me,
  required DateTime now,
  bool admin = false,
}) {
  final canEdit = me != null && message.canEdit(me, now);
  final canShare = !message.isPending && !message.isDeleted;
  return [
    if (canShare) MessageAction.reply,
    if (canShare &&
        !message.poll &&
        !message.contact &&
        message.location == null &&
        !message.albumCard)
      MessageAction.forward,
    if (canEdit) MessageAction.edit,
    if (!message.isPending) MessageAction.deleteForMe,
  ];
}

/// The actions the long-press card offers for [message], in order: reply,
/// copy (text present, not deleted), forward, edit (own text within the
/// edit window), pin or unpin (when [canPin]; unpin when [pinned] says this
/// message is the chat's pinned one), delete (any stored message; the delete
/// box itself offers 'for everyone' when [Message.canDeleteForEveryone]
/// allows -- [admin] is no longer used here). Copy is never in the swipe row. [canRetract] / [canStop] come from the poll's state (you voted
/// and it is open / it is your own open poll) and put retract vote / stop poll
/// right after reply.
List<MessageAction> menuMessageActions(
  Message message, {
  required String? me,
  required DateTime now,
  bool admin = false,
  bool canPin = true,
  bool pinned = false,
  bool canRetract = false,
  bool canStop = false,
}) {
  final canShare = !message.isPending && !message.isDeleted;
  final canEdit = me != null && message.canEdit(me, now);
  return [
    if (canShare) MessageAction.reply,
    if (canShare && message.stickerId != null && message.senderId != me) ...[
      MessageAction.stickerFavourite,
      MessageAction.stickerAlbum,
    ],
    if (canShare && canRetract) MessageAction.retractVote,
    if (canShare && canStop) MessageAction.stopPoll,
    if (canShare &&
        !message.poll &&
        !message.albumCard &&
        message.body.isNotEmpty)
      MessageAction.copy,
    if (canShare &&
        !message.poll &&
        !message.contact &&
        message.location == null &&
        !message.albumCard)
      MessageAction.forward,
    if (canEdit) MessageAction.edit,
    if (canShare && canPin) pinned ? MessageAction.unpin : MessageAction.pin,
    if (!message.isPending) MessageAction.deleteForMe,
  ];
}
