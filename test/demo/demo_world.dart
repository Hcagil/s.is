// The app with invented chats: made-up people, pictures drawn in code
// (demo_pictures.dart) and no server. For screenshots (main_demo.dart) and for
// the desktop widget tests. Never part of a shipped build.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:sis/core/failure.dart';
import 'package:sis/core/runtime_config.dart';
import 'package:sis/features/auth/application/session_controller.dart';
import 'package:sis/features/auth/domain/member.dart';
import 'package:sis/features/autodownload/application/auto_download_controller.dart';
import 'package:sis/features/autodownload/domain/auto_download_settings.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/features/chat/domain/conversation.dart';
import 'package:sis/features/chat/domain/file_attachment.dart';
import 'package:sis/features/chat/domain/group_colors.dart';
import 'package:sis/features/chat/domain/group_member.dart';
import 'package:sis/features/chat/domain/link_preview.dart';
import 'package:sis/features/chat/domain/message.dart';
import 'package:sis/features/chat/domain/poll.dart';
import 'package:sis/features/chat/domain/reaction.dart';
import 'package:sis/features/chat/domain/read_marks.dart';
import 'package:sis/features/chat/domain/shared_location.dart';
import 'package:sis/features/chat/domain/sticker.dart';
import 'package:sis/features/chat/domain/voice.dart';
import 'package:sis/features/notifications/application/notification_settings_controller.dart';
import 'package:sis/features/notifications/application/push_controller.dart';
import 'package:sis/features/notifications/domain/notification_settings.dart';
import 'package:sis/features/presence/application/presence_controllers.dart';
import 'package:sis/features/profile/application/profile_controller.dart';
import 'package:sis/features/profile/domain/own_profile.dart';
import 'package:sis/features/update/application/update_controller.dart';

import '../support/archive_fakes.dart';
import '../support/chat_delete_fakes.dart';
import '../support/design_fakes.dart';
import '../support/fakes.dart';
import '../support/file_fakes.dart';
import '../support/group_settings_fakes.dart';
import '../support/location_fakes.dart';
import '../support/mark_fakes.dart';
import '../support/pin_fakes.dart';
import '../support/poll_fakes.dart';
import '../support/reaction_fakes.dart';
import '../support/sticker_fakes.dart';
import '../support/video_fakes.dart';
import '../support/voice_fakes.dart';
import 'demo_pictures.dart';

/// The id of invented chat [n] (1 to 10), shaped like a real one.
String demoChatId(int n) =>
    '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

/// One side of the two-language script.
typedef _T = ({String en, String tr});
_T _t(String en, String tr) => (en: en, tr: tr);

/// The invented member whose app this is, their people and their chats.
class DemoWorld {
  DemoWorld._(this.turkish, this.now, this._photos, this._portraits);

  /// Draws the pictures and writes the chats, in Turkish or English. [now] is
  /// the moment the chats are seen.
  static Future<DemoWorld> build({
    required bool turkish,
    DateTime? now,
    bool pictures = true,
  }) async {
    final photos = <DemoScene, (Uint8List, Uint8List)>{};
    final portraits = <int, Uint8List>{};
    if (pictures) {
      for (final s in DemoScene.values) {
        photos[s] = (await demoPhoto(s), await demoPhoto(s, width: 24));
      }
      for (final n in [2, 3, 5, 6, 8]) {
        portraits[n] = await demoPortrait(n);
      }
    }
    return DemoWorld._(turkish, now ?? DateTime.now(), photos, portraits)
      .._write();
  }

  final bool turkish;
  final DateTime now;
  final Map<DemoScene, (Uint8List, Uint8List)> _photos;
  final Map<int, Uint8List> _portraits;

  final chat = DemoChat();
  final reactions = ReactionFake();
  final polls = PollFake();
  final files = DeviceFilesFake();
  final presence = DesignPresence(online: {'u2', 'u5'});
  late final contacts = ContactsFake(
    directory: chat.people,
    reachable: [for (final m in chat.people) m.userId],
    saved: [for (final m in chat.people) m.userId],
  );

  String _say(_T t) => turkish ? t.tr : t.en;

  late final List<Member> _all = [
    for (final (i, (name, tag)) in [
      (_t('Maya Rivers', 'Derya Pınar'), _t('maya', 'derya')),
      (_t('Nora Lindqvist', 'Ece Yalın'), _t('nora', 'ece')),
      (_t('Theo Marchetti', 'Kerem Özgün'), _t('theo', 'kerem')),
      (_t('Aunt Ingrid', 'Şükran Teyze'), _t('ingrid', 'sukran')),
      (_t('Sam Okoye', 'Tuna Işık'), _t('sam', 'tuna')),
      (_t('Lucía Ferro', 'Gökçe Uslu'), _t('lucia', 'gokce')),
      (_t('Emil Novak', 'Barış Çınar'), _t('emil', 'baris')),
      (_t('Hana Sato', 'İpek Doğan'), _t('hana', 'ipek')),
    ].indexed)
      Member(
        userId: 'u${i + 1}',
        displayName: _say(name),
        tag: _say(tag),
        avatarPath: _portraits.containsKey(i + 1)
            ? 'profile/u${i + 1}/a.png'
            : null,
      ),
  ];

  Member _who(int n) => _all[n - 1];

  int _next = 0;

  Message _message(
    int chatNo,
    int from,
    int minutesAgo,
    _T? text, {
    DemoScene? photo,
    AttachedFile? file,
    String? replyTo,
    bool poll = false,
    SharedLocation? place,
    String? sticker,
    LinkPreview? link,
    String? album,
  }) {
    final id =
        '10000000-0000-4000-8000-${(++_next).toString().padLeft(12, '0')}';
    final cid = demoChatId(chatNo);
    String? path;
    if (photo != null) {
      path = '$cid/$id.png';
      if (_photos[photo] case final bytes?) chat.photos[path] = bytes.$1;
    } else if (file != null) {
      path = '$cid/$id/${file.name}';
      // Already on this computer.
      files.written.add('/app/files/$id/${file.name}');
    }
    final m = Message(
      id: id,
      conversationId: cid,
      senderId: 'u$from',
      body: place?.body ?? (text == null ? '' : _say(text)),
      createdAt: now.subtract(Duration(minutes: minutesAgo)).toUtc(),
      attachmentPath: path,
      attachmentPreview: photo == null ? null : _photos[photo]?.$2,
      file: file,
      replyTo: replyTo,
      poll: poll,
      location: place,
      stickerId: sticker,
      linkPreview: link,
      photoGroup: album,
    );
    (chat.history[cid] ??= []).add(m);
    return m;
  }

  void _react(Message m, Map<int, String> by) {
    reactions.conversationOf[m.id] = m.conversationId;
    (reactions.server[m.conversationId] ??= []).addAll([
      for (final e in by.entries)
        Reaction(messageId: m.id, userId: 'u${e.key}', emoji: e.value),
    ]);
  }

  AttachedFile _voice(int seconds, _T words) => AttachedFile(
    name: 'voice.m4a',
    mime: voiceMime,
    size: seconds * 4000,
    durationMs: seconds * 1000,
    waveform: '2479cb8653358adfeca7421369bedc9753246aceb842',
    transcript: _say(words),
  );

  void _write() {
    chat.people = _all.sublist(1);
    for (final e in _portraits.entries) {
      chat.avatars['profile/u${e.key}/a.png'] = e.value;
    }
    const day = 24 * 60;

    // 1: a group, with an album, a poll and answers.
    _message(
      1,
      3,
      day + 190,
      _t(
        'Forecast for Saturday is dry until four. I say we do the ridge.',
        'Cumartesi dörde kadar yağmur yok. Bence sırttan gidelim.',
      ),
    );
    final ridge = _message(
      1,
      2,
      day + 176,
      _t('This was last year, same week', 'Bu geçen yıl, aynı hafta'),
      photo: DemoScene.ridge,
    );
    _react(ridge, {1: '😍', 3: '😍', 5: '🔥'});
    _message(
      1,
      1,
      day + 171,
      _t('Sold. I will bring the stove.', 'Tamamdır. Ocak benden.'),
      replyTo: ridge.id,
    );
    final question = _t('Where do we meet?', 'Nerede buluşuyoruz?');
    final poll = _message(1, 5, 96, question, poll: true);
    polls.seed(
      demoChatId(1),
      Poll(
        messageId: poll.id,
        question: _say(question),
        options: [
          for (final (i, o) in [
            _t('Station, 7:30', 'İstasyon, 07.30'),
            _t('Bakery, 8:00', 'Fırının önü, 08.00'),
            _t('Straight at the trailhead', 'Doğrudan patika başında'),
          ].indexed)
            PollOption(id: '${poll.id}-o$i', text: _say(o), votes: 0),
        ],
        multiple: false,
        anonymous: false,
        closed: false,
        voters: 0,
      ),
      creator: 'u5',
      ballots: {
        'u1': {'${poll.id}-o1'},
        'u2': {'${poll.id}-o1'},
        'u3': {'${poll.id}-o1'},
        'u5': {'${poll.id}-o0'},
      },
    );
    _message(
      1,
      2,
      34,
      _t(
        'Bakery it is. They open at seven, so we get the warm ones.',
        'Fırın kazandı. Yedide açıyorlar, sıcak sıcak alırız.',
      ),
    );
    _message(
      1,
      1,
      31,
      _t('Put me down for two cinnamon rolls', 'Bana iki tane tarçınlı yaz'),
    );
    final last1 = _message(
      1,
      3,
      12,
      _t(
        'Done. Sam, can you take the big rope?',
        'Yazdım. Tuna, uzun ipi sen alabilir misin?',
      ),
    );

    // 2: two people, with a photo, a voice message, a reply and a link.
    _message(
      2,
      2,
      day + 260,
      _t(
        'The cabin has a rowing boat now. I am not joking.',
        'Kulübeye bir sandal koymuşlar. Şaka yapmıyorum.',
      ),
    );
    final boat = _message(2, 2, day + 259, null, photo: DemoScene.lake);
    _react(boat, {1: '❤️'});
    _message(
      2,
      1,
      day + 251,
      _t(
        'That light! Did you edit this or is it really like that?',
        'Işığa bak! Bununla oynadın mı, yoksa gerçekten böyle mi?',
      ),
    );
    _message(
      2,
      2,
      58,
      null,
      file: _voice(
        14,
        _t(
          'It is really like that. Come early on Friday and you will see it.',
          'Gerçekten böyle. Cuma erken gel, kendin görürsün.',
        ),
      ),
    );
    final early = _message(
      2,
      2,
      55,
      _t(
        'Can you leave work by three on Friday?',
        'Cuma günü üçte işten çıkabilir misin?',
      ),
    );
    _message(
      2,
      1,
      49,
      _t(
        'I moved my last meeting, so yes. I can pick up the groceries on the way if you send me the list.',
        'Son toplantımı kaydırdım, yani evet. Listeyi atarsan yolda alışverişi de yaparım.',
      ),
      replyTo: early.id,
    );
    _message(
      2,
      2,
      21,
      _t(
        'Perfect. Bread, coffee, lemons, something green. I have the rest.',
        'Harika. Ekmek, kahve, limon, biraz da yeşillik. Gerisi bende.',
      ),
    );
    final last2 = _message(
      2,
      1,
      19,
      _t('On it. See you on Friday!', 'Hallediyorum. Cuma görüşürüz!'),
    );

    // 3: a book club, unread.
    _message(
      3,
      8,
      130,
      _t(
        'I finished it on the train and nearly missed my stop',
        'Trende bitirdim, az kalsın durağı kaçırıyordum',
      ),
    );
    _message(
      3,
      6,
      70,
      _t(
        'No spoilers please, 40 pages left',
        'Lütfen söylemeyin, 40 sayfam kaldı',
      ),
    );
    final last3 = _message(
      3,
      8,
      26,
      _t(
        'Thursday at mine then? I will make soup.',
        'O zaman perşembe bende mi? Çorba yaparım.',
      ),
    );

    // 4: a voice message, unread.
    _message(4, 1, 400, _t('Did the parcel arrive?', 'Paket geldi mi?'));
    final last4 = _message(
      4,
      4,
      63,
      null,
      file: _voice(
        32,
        _t(
          'It came this morning, thank you dear. The scarf is lovely.',
          'Bu sabah geldi, sağ ol canım. Atkı çok güzel.',
        ),
      ),
    );

    // 5: a file.
    _message(5, 5, 220, _t('Here is the signed copy', 'İmzalı hali burada'));
    final last5 = _message(
      5,
      5,
      219,
      null,
      file: AttachedFile(
        name: _say(_t('Rental agreement.pdf', 'Kira sözleşmesi.pdf')),
        mime: 'application/pdf',
        size: 842 * 1024,
      ),
    );

    // 6: dinner.
    _message(6, 1, day + 40, _t('What are we eating?', 'Ne yiyoruz?'));
    final last6 = _message(6, 6, day + 32, null, photo: DemoScene.table);

    // 7: a place.
    _message(
      7,
      7,
      day + 310,
      _t('The new climbing hall is here', 'Yeni tırmanış salonu burada'),
    );
    final last7 = _message(
      7,
      7,
      day + 309,
      null,
      place: SharedLocation(
        lat: 48.2,
        lng: 16.37,
        name: _say(_t('North Wall Climbing', 'Kuzey Duvarı Tırmanış')),
        address: _say(_t('Harbour Street 12', 'Liman Sokak 12')),
      ),
    );

    // 8: a sticker.
    _message(8, 8, 2 * day + 90, _t('I passed!!!', 'Geçtim!!!'));
    final last8 = _message(
      8,
      1,
      2 * day + 88,
      null,
      sticker: starterStickerId(1),
    );

    // 9: a muted group.
    _message(
      9,
      7,
      2 * day + 400,
      _t('We need one more for Tuesday', 'Salı için bir kişi eksiğiz'),
    );
    final last9 = _message(9, 5, 2 * day + 380, _t('Count me in', 'Ben varım'));

    // 10: the city at night.
    _message(10, 3, 5 * day + 20, null, photo: DemoScene.city);
    final last10 = _message(
      10,
      3,
      5 * day + 18,
      _t('Landed. Good night!', 'İndim. İyi geceler!'),
    );

    final voices = {
      for (var n = 1; n <= 8; n++) 'u$n': GroupVoice(_who(n).displayName, n),
    };
    Conversation direct(
      int n,
      int who,
      Message last, {
      int unread = 0,
      bool pinned = false,
    }) => Conversation(
      id: demoChatId(n),
      other: _who(who),
      lastMessage: previewText(last),
      lastMessageAt: last.createdAt,
      lastSenderId: last.senderId,
      unread: unread,
      pinned: pinned,
    );
    Conversation group(
      int n,
      _T title,
      List<int> members,
      Message last, {
      int unread = 0,
      bool pinned = false,
    }) {
      final id = demoChatId(n);
      chat.roster[id] = [for (final m in members) _who(m)];
      return Conversation(
        id: id,
        title: _say(title),
        lastMessage: previewText(last),
        lastMessageAt: last.createdAt,
        lastSenderId: last.senderId,
        unread: unread,
        pinned: pinned,
        senders: voices,
        isAdmin: true,
      );
    }

    chat.list = [
      group(
        1,
        _t('Weekend hikers', 'Hafta sonu yürüyüşü'),
        [1, 2, 3, 5],
        last1,
        pinned: true,
      ),
      direct(2, 2, last2),
      group(3, _t('Book club', 'Kitap kulübü'), [1, 6, 8], last3, unread: 3),
      direct(4, 4, last4, unread: 1),
      direct(5, 5, last5),
      direct(6, 6, last6),
      direct(7, 7, last7),
      direct(8, 8, last8),
      group(9, _t('Football on Tuesday', 'Salı futbolu'), [1, 5, 7], last9),
      direct(10, 3, last10),
    ];
    chat.self = _all.first;
  }

  /// Someone writes in chat [n] while the app is open.
  Message arrive(int n, int from, String text) {
    final m = Message(
      id: randomMessageId(),
      conversationId: demoChatId(n),
      senderId: 'u$from',
      body: text,
      createdAt: DateTime.now().toUtc(),
    );
    chat.receive(m);
    return m;
  }

  /// The overrides that put this world behind the whole app (SisApp).
  List<Override> overrides({List<Override> extra = const []}) => [
    ...videoOverrides(),
    ...voiceOverrides(),
    ...locationOverrides(),
    runtimeConfigProvider.overrideWithValue(
      const RuntimeConfig(
        supabaseUrl: 'https://demo.invalid',
        supabasePublishableKey: 'demo',
        googleWebClientId: 'demo',
      ),
    ),
    authRepositoryProvider.overrideWithValue(DemoAuth(_all.first)),
    updateRepositoryProvider.overrideWithValue(DesignUpdate()),
    chatRepositoryProvider.overrideWithValue(chat),
    reactionRepositoryProvider.overrideWithValue(reactions),
    pollRepositoryProvider.overrideWithValue(polls),
    presenceRepositoryProvider.overrideWithValue(presence),
    profileRepositoryProvider.overrideWithValue(
      DesignProfile()
        ..profile = OwnProfile(
          userId: 'u1',
          displayName: _all.first.displayName,
          tag: _all.first.tag!,
          onboardingDone: true,
        ),
    ),
    contactsRepositoryProvider.overrideWithValue(contacts),
    pushSourceProvider.overrideWithValue(PushSourceFake()),
    pushRegistryProvider.overrideWithValue(PushRegistryFake()),
    notificationExplainerStoreProvider.overrideWithValue(
      NotificationExplainerStoreFake(shown: true),
    ),
    notificationSettingsRepositoryProvider.overrideWithValue(
      NotificationSettingsFake(
        mutes: [Mute(kind: MuteKind.conversation, target: demoChatId(9))],
      ),
    ),
    attachmentCacheProvider.overrideWithValue(AttachmentCacheFake()),
    deviceFilesProvider.overrideWithValue(files),
    chatFileRepositoryProvider.overrideWithValue(FileRepoFake()),
    networkProbeProvider.overrideWithValue(ProbeFake(NetworkKind.wifi)),
    autoDownloadStoreProvider.overrideWithValue(AutoDownloadStoreFake()),
    chatArchiveRepositoryProvider.overrideWithValue(ChatArchiveFake()),
    chatPinRepositoryProvider.overrideWithValue(ChatPinFake()),
    chatMarkRepositoryProvider.overrideWithValue(MarkFake()),
    chatDeleteRepositoryProvider.overrideWithValue(ChatDeleteFake()),
    groupSettingsRepositoryProvider.overrideWithValue(GroupSettingsFake()),
    stickerRepositoryProvider.overrideWithValue(StickerRepoFake()),
    recentStickerStoreProvider.overrideWithValue(RecentStickerStoreFake()),
    linkOpenerProvider.overrideWithValue(LinkOpenerFake()),
    ...extra,
  ];
}

class DemoAuth extends DesignAuth {
  DemoAuth(this.member) : super(session: true);

  final Member member;

  @override
  Future<Result<Member>> currentMember() async => Ok(member);
}

/// The server of the invented chats: what is sent stays, and the list follows.
class DemoChat extends DesignChat {
  late Member self;

  /// Photo bytes by path.
  final photos = <String, Uint8List>{};

  /// The texts sent here, oldest first.
  final sent = <Message>[];

  @override
  Future<Result<List<Conversation>>> conversations() async => Ok([...list]);

  @override
  Future<Result<void>> markRead(String conversationId) async {
    list = [for (final c in list) c.id == conversationId ? c.read() : c];
    return const Ok(null);
  }

  /// Writes [m] to the history and the list, then tells the open app.
  void receive(Message m) {
    _store(m);
    deliver(m);
  }

  void _store(Message m) {
    (history[m.conversationId] ??= []).add(m);
    final rows = [
      for (final c in list)
        c.id == m.conversationId
            ? c.withPreview(m, counts: m.senderId != self.userId)
            : c,
    ]..sort((a, b) => b.lastMessageAt!.compareTo(a.lastMessageAt!));
    list = rows;
  }

  @override
  Future<Result<Message>> send({
    required String id,
    required String conversationId,
    required String body,
    String? replyTo,
    LinkPreviewDraft? preview,
  }) async {
    final m = Message(
      id: id,
      conversationId: conversationId,
      senderId: self.userId,
      body: body,
      createdAt: DateTime.now().toUtc(),
      replyTo: replyTo,
    );
    _store(m);
    sent.add(m);
    return Ok(m);
  }

  @override
  Future<Result<List<GroupMember>>> groupRoster(String id) async => Ok([
    for (final (i, m) in (roster[id] ?? const <Member>[]).indexed)
      GroupMember(
        member: m,
        isAdmin: i == 0,
        colorSlot: int.parse(m.userId.substring(1)),
      ),
  ]);

  @override
  Future<Result<Uint8List>> attachmentBytes(String attachmentPath) async {
    final bytes = photos[attachmentPath];
    return bytes == null ? const Err(DeniedFailure()) : Ok(bytes);
  }

  @override
  Future<Result<List<ReadMark>>> readMarks(String conversationId) async => Ok([
    for (final m
        in roster[conversationId] ??
            [?list.where((c) => c.id == conversationId).firstOrNull?.other])
      if (m.userId != self.userId)
        ReadMark(
          userId: m.userId,
          shares: true,
          readAt: DateTime.now().subtract(const Duration(minutes: 5)),
          deliveredAt: DateTime.now(),
        ),
  ]);
}
