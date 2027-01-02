// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get deliverySending => 'Sending';

  @override
  String get deliverySent => 'Sent';

  @override
  String get deliveryDelivered => 'Delivered';

  @override
  String get deliveryRead => 'Read';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsTextSize => 'Text size';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsAutoDownload => 'Auto-download';

  @override
  String get themeViolet => 'Violet';

  @override
  String get themeOcean => 'Ocean';

  @override
  String get themeForest => 'Forest';

  @override
  String get themeSunset => 'Sunset';

  @override
  String get themeGraphite => 'Graphite';

  @override
  String get themeRose => 'Rose';

  @override
  String get appearanceBuiltIn => 'Built-in themes';

  @override
  String get appearanceMyThemes => 'My themes';

  @override
  String get appearanceNewTheme => 'New theme';

  @override
  String get appearanceNoExport =>
      'Themes stay on this phone. There is no export.';

  @override
  String get appearanceWallpaper => 'Wallpaper';

  @override
  String get appearanceDim => 'Dim';

  @override
  String get appearanceBlur => 'Blur';

  @override
  String get previewTheirs => 'Is everyone still in for Saturday?';

  @override
  String get previewMine => 'Great, I\'ll bring the cake';

  @override
  String get textChatSize => 'Chat text size';

  @override
  String get textAppSize => 'App text size';

  @override
  String get textAppSample => 'Settings and chat list text';

  @override
  String get textSmall => 'Small';

  @override
  String get textMedium => 'Medium';

  @override
  String get textLarge => 'Large';

  @override
  String get languageSystem => 'System';

  @override
  String get languageSystemHint => 'Follows the phone';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageTurkish => 'Türkçe';

  @override
  String get chatMenuMute => 'Mute';

  @override
  String get chatMenuUnmute => 'Unmute';

  @override
  String get chatMenuPin => 'Pin chat';

  @override
  String get chatArchive => 'Archive';

  @override
  String get chatUnarchive => 'Unarchive';

  @override
  String get archivedChatsTitle => 'Archived chats';

  @override
  String archivedChatsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chats',
      one: '1 chat',
    );
    return '$_temp0';
  }

  @override
  String get archivedChatsHint =>
      'Archived chats stay archived when a new message arrives, with no sound, notification or badge.';

  @override
  String get archivedChatsEmpty => 'No archived chats';

  @override
  String get chatMutedLabel => 'Muted';

  @override
  String get muteOneHour => '1 hour';

  @override
  String get muteEightHours => '8 hours';

  @override
  String get muteOneDay => '1 day';

  @override
  String get muteThreeDays => '3 days';

  @override
  String get muteOneWeek => '1 week';

  @override
  String get groupSettingsTitle => 'Group settings';

  @override
  String get groupPickSwitch => 'Members can change the group photo';

  @override
  String get groupAddSwitch => 'Members can add people';

  @override
  String get groupHistSwitch => 'New members see earlier messages';

  @override
  String get groupPinWho => 'Who may pin messages';

  @override
  String get groupDeletedNotice => 'Group deleted';

  @override
  String get groupLeave => 'Leave group';

  @override
  String get groupLeaveTitle => 'Leave group?';

  @override
  String get groupLeaveBody =>
      'The group stays for the others. You can be added again.';

  @override
  String get groupLeaveCancel => 'Cancel';

  @override
  String get cropTitle => 'Crop photo';

  @override
  String get cropChoose => 'Choose';

  @override
  String get cropPreview => 'Preview';

  @override
  String get cropPreviewHint => 'This is how the photo will look';

  @override
  String get cropGestureHint => 'Pinch to zoom, drag to move';

  @override
  String get groupLeftNotice => 'You left the group';

  @override
  String get groupLeftUnsentNotice =>
      'You left the group. Messages still waiting to send were not sent.';

  @override
  String get attachPhoto => 'Photo';

  @override
  String get attachVideo => 'Video';

  @override
  String get attachFile => 'File';

  @override
  String get attachVoice => 'Voice message';

  @override
  String get attachLocation => 'Location';

  @override
  String get locationShareTitle => 'Share location';

  @override
  String get locationShareCurrent => 'Share current location';

  @override
  String get locationShareCurrentSub => 'Sends where you are now';

  @override
  String locationShareAccuracy(int meters) {
    return 'Accurate to about $meters m';
  }

  @override
  String get locationPickTitle => 'Pick a place';

  @override
  String get locationPickSub => 'Move the pin on the map';

  @override
  String get locationPermNote =>
      'Location permission is asked only when you tap Share';

  @override
  String get locationSearchHint => 'Search a place';

  @override
  String get locationSendThis => 'Send this place';

  @override
  String get locationDenied =>
      'Location is turned off for SIS. Turn it on in the phone settings, or pick a place on the map.';

  @override
  String get locationUnavailable =>
      'Could not find your position. Check that location is on.';

  @override
  String get locationPreviewLine => 'Location';

  @override
  String get locationOpenTitle => 'Open in Maps?';

  @override
  String get locationOpen => 'Open';

  @override
  String get locationCancel => 'Cancel';

  @override
  String get locationOpenFailed =>
      'No maps app could open this place. Install a maps app and try again.';

  @override
  String get locationNoResults => 'No places found';

  @override
  String get attachContact => 'Contact';

  @override
  String get attachPoll => 'Poll';

  @override
  String get signInWithApple => 'Sign in with Apple';

  @override
  String get signInHiddenEmail =>
      'SIS needs your real email address. In Apple\'s sign-in choose Share My Email and try again.';

  @override
  String get findFromContacts => 'Find people from your phone contacts';

  @override
  String get pickerAddCaption => 'Add a caption';

  @override
  String get pickerNewChat => 'New chat';

  @override
  String get pickerRecent => 'Recent';

  @override
  String whatsNewVersion(String version) {
    return 'Version $version';
  }

  @override
  String get whatsNewUpToDate => 'You\'re up to date';

  @override
  String get whatsNewInstalled => 'Installed (your version)';

  @override
  String get messageActionReply => 'Reply';

  @override
  String get messageActionCopy => 'Copy';

  @override
  String get messageActionForward => 'Forward';

  @override
  String get messageActionEdit => 'Edit';

  @override
  String get messageActionPin => 'Pin message';

  @override
  String get messageActionUnpin => 'Unpin message';

  @override
  String get chatMenuUnpin => 'Unpin chat';

  @override
  String get chatPinLimit =>
      'You can pin up to 5 chats. Unpin one to pin another.';

  @override
  String eventPinned(String name) {
    return '$name pinned a message';
  }

  @override
  String get encryptionRowTitle => 'Encryption';

  @override
  String get encryptionRowSubtitle =>
      'Messages are end-to-end encrypted. Tap to verify.';

  @override
  String get securityCodeTitle => 'Verify security code';

  @override
  String securityCodeIntro(String name) {
    return 'Compare this code with the one on $name\'s phone, in person or on a call. If they match, tap Matches. Your choice is saved on this phone only.';
  }

  @override
  String securityCodeChanged(String name) {
    return 'Your security code with $name changed. Tap to verify.';
  }

  @override
  String securityCodeChangedUnverified(String name) {
    return 'Your security code with $name changed and is no longer verified. Tap to verify.';
  }

  @override
  String get securityCodeMatches => 'Matches';

  @override
  String get securityCodeDiffers => 'Doesn\'t match';

  @override
  String get securityCodeVerified => 'Verified';

  @override
  String securityCodeVerifiedNote(String name) {
    return 'Saved on this phone only. $name is not notified.';
  }

  @override
  String get securityCodeUnverify => 'Remove verification';

  @override
  String get securityCodeMismatchTitle => 'The codes are different';

  @override
  String securityCodeMismatchBody(String name) {
    return 'This can happen if $name got a new phone or reinstalled SIS. It can also mean someone is intercepting your messages. Check with $name in person or on a call, and do not send anything sensitive until you are sure. Nothing was marked as verified.';
  }

  @override
  String securityCodeWaits(String name) {
    return '$name has a new security code, often because of a new phone. Your messages to $name wait until you check it.';
  }

  @override
  String get securityCodeAccept => 'Send without checking';

  @override
  String get securityCodeOk => 'OK';

  @override
  String get encryptionRowVerified => 'Verified';

  @override
  String securityCodeUnavailable(String name) {
    return 'No security code yet. It appears after you and $name have exchanged messages.';
  }

  @override
  String securityCodeNewPhoneNote(String name) {
    return 'If $name gets a new phone, the code changes and you need to check it again.';
  }

  @override
  String get pinnedBarTitle => 'Pinned message';

  @override
  String get pinnedBarPhoto => 'Photo';

  @override
  String get groupPinAll => 'All members';

  @override
  String get groupPinAdmins => 'Admins only';

  @override
  String get listPinnedHeader => 'Pinned';

  @override
  String get listChatsHeader => 'Chats';

  @override
  String get chatUnreadDivider => 'Unread messages';

  @override
  String get listFilterAll => 'All';

  @override
  String get listFilterGroups => 'Groups';

  @override
  String get messageActionDeleteForMe => 'Delete for me';

  @override
  String get messageActionDeleteForEveryone => 'Delete for everyone';

  @override
  String messageSeenBy(int count) {
    return 'Seen by $count';
  }

  @override
  String get messageMoreReactions => 'More reactions';

  @override
  String get messageDeleteTitle => 'Delete message?';

  @override
  String get messageDeleteForMeBody => 'It is hidden for you only.';

  @override
  String get messageDeleteForEveryoneBody =>
      'It is removed for everyone in this chat.';

  @override
  String get messageDeleteCancel => 'Cancel';

  @override
  String get commonTryAgain => 'Try again';

  @override
  String get commonMember => 'Member';

  @override
  String get commonSomeone => 'Someone';

  @override
  String get commonSettings => 'Settings';

  @override
  String get commonNotifications => 'Notifications';

  @override
  String get commonSound => 'Sound';

  @override
  String get commonVibration => 'Vibration';

  @override
  String get commonYourPeople => 'Your contacts';

  @override
  String get commonNobodyFound => 'Nobody found';

  @override
  String get commonNewGroup => 'New group';

  @override
  String get commonMessage => 'Message';

  @override
  String get commonGallery => 'Gallery';

  @override
  String get commonAddMembers => 'Add members';

  @override
  String get commonSave => 'Save';

  @override
  String get commonContinue => 'Continue';

  @override
  String get settingsPrivacy => 'Privacy';

  @override
  String get settingsAccount => 'Account';

  @override
  String get settingsAbout => 'About';

  @override
  String get settingsProfile => 'Profile';

  @override
  String get settingsSaved => 'Saved';

  @override
  String get settingsPictureRemoved => 'Profile photo removed';

  @override
  String get settingsPictureUpdated => 'Profile photo updated';

  @override
  String get settingsShowOnline => 'Show when I am online';

  @override
  String get settingsShowTyping => 'Show when I am typing';

  @override
  String get settingsShowLastSeen => 'Show my last seen';

  @override
  String get settingsShowLastSeenHint =>
      'While this is off, you can\'t see anyone else\'s either.';

  @override
  String get settingsShowRead => 'Show when I have read messages';

  @override
  String get settingsShowReadHint =>
      'While this is off, you can\'t see when others read yours.';

  @override
  String get settingsSwitchOffNotSent =>
      'It\'s off on this phone, and SIS keeps trying to turn it off for others too.';

  @override
  String get shareOffNotKept =>
      'This setting couldn\'t be saved on this phone. Check later that it\'s still off.';

  @override
  String settingsSwitchOffRefused(String setting) {
    return '\"$setting\" couldn\'t be turned off, so others can see it. Try again.';
  }

  @override
  String get settingsAvatarVisibility => 'Who can see my profile photo';

  @override
  String get settingsAvatarEveryone => 'Everyone';

  @override
  String get settingsAvatarEveryoneHint => 'Anyone who can see your profile';

  @override
  String get settingsAvatarContacts => 'My contacts';

  @override
  String get settingsAvatarContactsHint => 'Only people you have saved';

  @override
  String get settingsAvatarNobody => 'Nobody';

  @override
  String get settingsAvatarNobodyHint => 'Only you. Others see your initials.';

  @override
  String get settingsSignedInAs => 'Signed in as';

  @override
  String get settingsUnknownAccount => 'Unknown account';

  @override
  String get settingsSignOut => 'Sign out';

  @override
  String settingsVersion(String name) {
    return 'Version $name';
  }

  @override
  String get appTagline => 'Stay in sync';

  @override
  String get settingsLicences => 'Open-source licenses';

  @override
  String get notifSwitchHint => 'New messages when the app is closed';

  @override
  String get notifLockScreen => 'On the lock screen';

  @override
  String get notifPreviewFull => 'Name and message';

  @override
  String get notifPreviewSender => 'Sender only';

  @override
  String get notifPreviewNone => 'No details';

  @override
  String get notifSampleFull => 'Ayşe: See you at 8';

  @override
  String get notifSampleSender => 'Ayşe: New message';

  @override
  String get notifSampleNone => 'SIS: New message';

  @override
  String get notifNothingMuted => 'Nothing is muted';

  @override
  String get notifAChat => 'A chat';

  @override
  String get notifMuteTitle => 'Mute notifications';

  @override
  String get muteAlways => 'Always';

  @override
  String muteUntilToday(String time) {
    return 'Until $time';
  }

  @override
  String muteUntilTomorrow(String time) {
    return 'Until tomorrow $time';
  }

  @override
  String muteUntilDate(DateTime date, String time) {
    final intl.DateFormat dateDateFormat = intl.DateFormat.MMMd(localeName);
    final String dateString = dateDateFormat.format(date);

    return 'Until $dateString $time';
  }

  @override
  String get alertSoundAndVibration => 'Sound and vibration';

  @override
  String get alertSoundHint => 'Play a sound for new messages';

  @override
  String get alertTone => 'Tone';

  @override
  String get alertToneDefault => 'System default';

  @override
  String get alertVibrationHint => 'Vibrate for new messages';

  @override
  String get alertChoiceDefault => 'Default';

  @override
  String get alertChoiceOn => 'On';

  @override
  String get alertChoiceOff => 'Off';

  @override
  String get notifExplainerTitle => 'SIS will tell you about new messages';

  @override
  String get commonYou => 'You';

  @override
  String get commonGroup => 'Group';

  @override
  String get commonSend => 'Send';

  @override
  String get commonRemove => 'Remove';

  @override
  String get commonSkip => 'Skip';

  @override
  String get commonSearchPeople => 'Search contacts';

  @override
  String get commonForwarded => 'Forwarded';

  @override
  String get commonImageUnavailable => 'Image unavailable';

  @override
  String get composerPhotoLimit => 'Only the first 10 photos were sent.';

  @override
  String get composerReadOnlySystem => 'Only SIS can post here';

  @override
  String get composerLeftGroup => 'You\'re no longer in this group';

  @override
  String get composerSendPhoto => 'Send a photo';

  @override
  String composerReplyingTo(String name) {
    return 'Replying to $name';
  }

  @override
  String get composerCancelReply => 'Cancel reply';

  @override
  String get composerLinkRemove => 'Send as a plain link';

  @override
  String get linkCardOpen => 'Open link';

  @override
  String get composerEditing => 'Editing message';

  @override
  String get composerCancelEdit => 'Cancel edit';

  @override
  String get quoteOriginal => 'Original message';

  @override
  String get quoteDeleted => 'This message was deleted';

  @override
  String get noticePhoto => 'Photo';

  @override
  String get noticeVideo => 'Video';

  @override
  String get noticeVoice => 'Voice message';

  @override
  String noticeFile(String name) {
    return 'File: $name';
  }

  @override
  String get noticePlace => 'Location';

  @override
  String noticeContact(String name) {
    return 'Contact: $name';
  }

  @override
  String get noticeSticker => 'Sticker';

  @override
  String get noticeAlbum => 'Sticker album';

  @override
  String noticePoll(String question) {
    return 'Poll: $question';
  }

  @override
  String get quotePhoto => 'Photo';

  @override
  String quotePhotos(int count) {
    return '$count photos';
  }

  @override
  String get messageActionDeletePhoto => 'Delete this photo';

  @override
  String get listNoMessages => 'No messages yet';

  @override
  String listYouPrefix(String message) {
    return 'You: $message';
  }

  @override
  String get listEmpty => 'No conversations yet.\nStart one with New chat.';

  @override
  String get listSearchHint => 'Search messages';

  @override
  String get listNoResults => 'No messages found';

  @override
  String get listConversation => 'Conversation';

  @override
  String get statusTyping => 'typing…';

  @override
  String statusPeopleTyping(int count) {
    return '$count people are typing…';
  }

  @override
  String statusWhoTyping(String name) {
    return '$name is typing…';
  }

  @override
  String get statusOnline => 'online';

  @override
  String get lastSeenJustNow => 'last seen just now';

  @override
  String lastSeenMinutes(int minutes) {
    return 'last seen $minutes min ago';
  }

  @override
  String lastSeenToday(String time) {
    return 'last seen today at $time';
  }

  @override
  String lastSeenYesterday(String time) {
    return 'last seen yesterday at $time';
  }

  @override
  String get dayChipToday => 'Today';

  @override
  String get dayChipYesterday => 'Yesterday';

  @override
  String seenYesterdayAt(String time) {
    return 'yesterday at $time';
  }

  @override
  String seenDateAt(String date, String time) {
    return '$date at $time';
  }

  @override
  String lastSeenDate(String date) {
    return 'last seen $date';
  }

  @override
  String get messageEmpty => 'No messages yet. Say hello.';

  @override
  String get addMembersDone => 'Added to the group';

  @override
  String get addMembersNoneTitle => 'Nobody left to add';

  @override
  String get addMembersNoneBody =>
      'Everyone in your contacts is already in this group.';

  @override
  String get addMembersOldTitle => 'Show earlier messages';

  @override
  String get addMembersOldHint => 'New members see earlier messages';

  @override
  String get addMembersAdminDecides =>
      'Group admins decide whether new members see earlier messages';

  @override
  String get addMembersAdding => 'Adding…';

  @override
  String get addMembersAdd => 'Add';

  @override
  String addMembersAddCount(int count) {
    return 'Add ($count)';
  }

  @override
  String get contactAdded => 'Added to contacts';

  @override
  String get contactRemoved => 'Removed from contacts';

  @override
  String get contactAdd => 'Add to contacts';

  @override
  String get contactRemove => 'Remove from contacts';

  @override
  String get newChatTagHint => 'Find by exact tag';

  @override
  String get newChatNoTag => 'Nobody has that tag';

  @override
  String get newChatFound => 'Found';

  @override
  String get newChatChat => 'Chat';

  @override
  String get newChatEmpty => 'Nobody yet — find someone by their tag';

  @override
  String forwardDoneMany(int count) {
    return 'Forwarded to $count chats';
  }

  @override
  String get forwardTitle => 'Forward to';

  @override
  String get forwardSearch => 'Search chats and contacts';

  @override
  String get forwardPrefix => 'Forwarding: ';

  @override
  String get forwardPeople => 'Contacts';

  @override
  String get forwardNothing => 'No results';

  @override
  String forwardSendCount(int count) {
    return 'Send ($count)';
  }

  @override
  String get shareTitle => 'Share to';

  @override
  String sharePhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos to share',
      one: '1 photo to share',
    );
    return '$_temp0';
  }

  @override
  String shareVideos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count videos to share',
      one: '1 video to share',
    );
    return '$_temp0';
  }

  @override
  String shareItems(int count) {
    return '$count items to share';
  }

  @override
  String get shareSending => 'Sending…';

  @override
  String shareDone(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sent to $count chats',
      one: 'Sent to 1 chat',
    );
    return '$_temp0';
  }

  @override
  String shareUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos could not be read and were not sent.',
      one: '1 photo could not be read and was not sent.',
    );
    return '$_temp0';
  }

  @override
  String get shareFailed => 'Could not share';

  @override
  String get shareFirstTen => 'Only the first 10 were added';

  @override
  String get shareSomeFailed => 'Some were not added';

  @override
  String get avatarTakePhoto => 'Take photo';

  @override
  String get avatarChoose => 'Choose from gallery';

  @override
  String get avatarRemove => 'Remove photo';

  @override
  String get cameraFailed => 'The camera could not take a photo.';

  @override
  String get newGroupName => 'Group name';

  @override
  String get newGroupNobody => 'Nobody else has signed in yet';

  @override
  String get newGroupCreate => 'Create group';

  @override
  String membersRemoved(String name) {
    return '$name removed';
  }

  @override
  String membersNowAdmin(String name) {
    return '$name is now an admin';
  }

  @override
  String membersNoLongerAdmin(String name) {
    return '$name is no longer an admin';
  }

  @override
  String get membersEmpty => 'No members';

  @override
  String membersYou(String name) {
    return '$name (you)';
  }

  @override
  String get membersAdmin => 'Admin';

  @override
  String get membersRemoveAdmin => 'Dismiss admin';

  @override
  String get membersMakeAdmin => 'Promote to admin';

  @override
  String get membersLeft => 'Left';

  @override
  String get membersRemovedBadge => 'Removed';

  @override
  String get bubbleDeletedByAdmin => 'Deleted by an admin';

  @override
  String get chatLockedMessage =>
      'This message could not be opened. Ask the sender to send it again.';

  @override
  String get chatOpeningMessage => 'Opening message…';

  @override
  String filePreviewLine(String name) {
    return 'File: $name';
  }

  @override
  String bubbleEdited(String time) {
    return 'edited $time';
  }

  @override
  String get linksEmpty => 'No links shared yet';

  @override
  String linkOpenFailed(String host) {
    return 'Could not open $host';
  }

  @override
  String get mediaEmpty => 'No media shared yet';

  @override
  String eventLeft(String name) {
    return '$name left';
  }

  @override
  String eventRemoved(String name) {
    return '$name was removed';
  }

  @override
  String eventPictureChanged(String name) {
    return '$name changed the group photo';
  }

  @override
  String eventAdded(String name) {
    return '$name was added';
  }

  @override
  String get previewRemovePhoto => 'Remove this photo';

  @override
  String get systemChatSubtitle => 'What\'s new in the app';

  @override
  String viewerCounter(int index, int total) {
    return '$index of $total';
  }

  @override
  String get viewerMore => 'More';

  @override
  String get searchInChat => 'Search in this chat';

  @override
  String get searchNoResults => 'No results';

  @override
  String get messageCopied => 'Copied';

  @override
  String get photoOpenFailed => 'That photo could not be opened.';

  @override
  String get cropUnusable => 'That photo could not be used.';

  @override
  String get menuClose => 'Close menu';

  @override
  String get groupPictureRemoved => 'Group photo removed';

  @override
  String get groupPictureUpdated => 'Group photo updated';

  @override
  String groupMemberCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count members',
      one: '1 member',
    );
    return '$_temp0';
  }

  @override
  String get groupTabMembers => 'Members';

  @override
  String get groupTabMedia => 'Media';

  @override
  String get groupTabLinks => 'Links';

  @override
  String get attachLoadMoreFailed => 'Could not load more photos.';

  @override
  String adminSendTo(String name) {
    return 'To: $name';
  }

  @override
  String get adminSendToNew => 'To a new conversation';

  @override
  String attachLimit(int count) {
    return 'You can send up to $count photos at once.';
  }

  @override
  String get attachOpenFailedMany => 'Those photos could not be opened.';

  @override
  String get attachOpenFailedSome => 'Some photos could not be opened.';

  @override
  String get attachOpenFailed =>
      'This item could not be opened. Pick another one.';

  @override
  String get attachRecentPhotos => 'Recent photos';

  @override
  String get attachAllowMore => 'Allow more';

  @override
  String get attachNoPhotos => 'No photos yet';

  @override
  String attachSendPhotos(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Send $count photos',
      one: 'Send 1 photo',
    );
    return '$_temp0';
  }

  @override
  String get attachTickSelect => 'Select photo';

  @override
  String get attachTickSelected => 'Selected';

  @override
  String get attachFasterTitle => 'Send photos faster';

  @override
  String get attachFasterBody =>
      'Allow access so your gallery loads right here. Nothing is uploaded until you send it.';

  @override
  String get attachOpenSettings => 'Open settings';

  @override
  String get attachAllowPhotos => 'Allow photos';

  @override
  String get attachNotNow => 'Not now';

  @override
  String get attachCamera => 'Camera';

  @override
  String get onboardingWelcome => 'Welcome';

  @override
  String get onboardingHeading => 'How should others see you?';

  @override
  String get onboardingHint => 'You can change both later in Settings.';

  @override
  String get tagChecking => 'Checking…';

  @override
  String tagFree(String tag) {
    return '@$tag is available';
  }

  @override
  String tagTaken(String tag) {
    return '@$tag is taken';
  }

  @override
  String get tagUnknown => 'Could not check availability';

  @override
  String get profileDisplayName => 'Display name';

  @override
  String get profileDisplayNameHint =>
      'Others see this name. Two people can have the same name.';

  @override
  String get profileTag => 'Tag';

  @override
  String get profileTagHint =>
      'Nobody else can have this tag. Use 3 to 20 letters, digits or _.';

  @override
  String get signInBody => 'Messaging for the people you know.';

  @override
  String get signInGoogle => 'Continue with Google';

  @override
  String get signInInvitedOnly => 'Only invited accounts can sign in.';

  @override
  String get statusDeniedTitle => 'Access denied';

  @override
  String get statusDeniedBody =>
      'This Google account can\'t use SIS yet. Ask the person who invited you to add this email, or sign out and use another Google account.';

  @override
  String get replacedTitle => 'You signed in on another phone';

  @override
  String get replacedBody =>
      'SIS works on one phone at a time. Sign in again to use it here; the other phone will be signed out.';

  @override
  String get replacedSignIn => 'Sign in';

  @override
  String get removedTitle => 'You no longer have access to SIS';

  @override
  String get removedBody =>
      'Ask the person who invited you if you think this is a mistake.';

  @override
  String replacedUnsentDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count unsent messages were deleted from this phone.',
      one: '1 unsent message was deleted from this phone.',
    );
    return '$_temp0';
  }

  @override
  String get statusConnectTitle => 'Could not connect';

  @override
  String get statusStartTitle => 'Could not start SIS';

  @override
  String statusStartBody(String reason) {
    return 'Restart the app. If it keeps failing, please try again later.\n\n$reason';
  }

  @override
  String get updateAvailable => 'Update available';

  @override
  String get updateLater => 'Later';

  @override
  String get updateAction => 'Update';

  @override
  String get updateDownloading => 'Downloading update…';

  @override
  String get updateReady => 'Ready to install';

  @override
  String get updateRestart => 'Restart';

  @override
  String get updateRequiredTitle => 'Update required';

  @override
  String get updateRequiredBody =>
      'Update SIS to keep using it. This version is no longer supported.';

  @override
  String get updateNow => 'Update now';

  @override
  String get updateTestFlightOpenFailed =>
      'Could not open TestFlight. Open the TestFlight app and tap Update.';

  @override
  String get updatePlayOpenFailed =>
      'Could not open Google Play. To update SIS, tap your profile icon in Google Play.';

  @override
  String get updateTestFlightHint =>
      'The TestFlight app opens. Tap Update next to SIS.';

  @override
  String licencesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count licenses',
      one: '1 license',
    );
    return '$_temp0';
  }

  @override
  String get commonConversation => 'Conversation';

  @override
  String get statusStartBootstrap => 'SIS could not start. Try again.';

  @override
  String get appearanceRename => 'Rename';

  @override
  String get appearanceDuplicate => 'Duplicate';

  @override
  String get appearanceDelete => 'Delete';

  @override
  String get appearanceCancel => 'Cancel';

  @override
  String get appearanceRenameTitle => 'Rename theme';

  @override
  String get appearanceThemeName => 'Theme name';

  @override
  String get appearanceThemeMenu => 'Theme options';

  @override
  String appearanceCopyName(String name) {
    return '$name copy';
  }

  @override
  String get appearanceCreateTheme => 'Create a new theme';

  @override
  String get appearanceCreate => 'Create';

  @override
  String get appearanceNameEmpty => 'Name cannot be empty';

  @override
  String get appearanceThemePlaceholder => 'My theme';

  @override
  String get themeTabAccent => 'Accent color';

  @override
  String get themeTabBackground => 'Background';

  @override
  String get themeTabMyMessages => 'My messages';

  @override
  String get themePickAccent => 'Pick an accent color';

  @override
  String get themePickBackground => 'Pick a background color';

  @override
  String get themePickMine => 'Pick a color for your messages';

  @override
  String get themeMineFollow => 'Follow accent';

  @override
  String get themeMineFollowHint => 'The bubble follows your accent color.';

  @override
  String get themeMineFixedHint =>
      'This color stays when you change the accent.';

  @override
  String get themeLowContrast =>
      'This accent color may be hard to read. Try a darker shade.';

  @override
  String get themeModeLabel => 'Appearance mode';

  @override
  String get themeModeLight => 'Light';

  @override
  String get themeModeDark => 'Dark';

  @override
  String get themeModeAuto => 'Auto';

  @override
  String get themeReset => 'Reset to default';

  @override
  String themeSwatch(String hex) {
    return 'Color $hex';
  }

  @override
  String get wallpaperColour => 'Color';

  @override
  String get wallpaperGradient => 'Gradient';

  @override
  String get wallpaperPicture => 'Photo';

  @override
  String get wallpaperChoosePhoto => 'Choose photo';

  @override
  String get wallpaperPickFailed =>
      'That photo could not be used. Try another.';

  @override
  String get wallpaperReset => 'Reset chat wallpapers';

  @override
  String get wallpaperResetInfo =>
      'Removes the chat wallpapers you added and restores the built-in ones.';

  @override
  String get wallpaperResetTitle => 'Reset chat wallpapers?';

  @override
  String get wallpaperResetConfirm => 'Your own wallpapers will be removed.';

  @override
  String get wallpaperResetAction => 'Reset';

  @override
  String get chatSelPin => 'Pin';

  @override
  String get chatSelMarkRead => 'Mark as read';

  @override
  String get chatMenuMarkUnread => 'Mark as unread';

  @override
  String get commonSelect => 'Select';

  @override
  String get chatMarkedUnread => 'Chat marked as unread';

  @override
  String get chatDeleteAction => 'Delete';

  @override
  String get chatDeleteCancel => 'Cancel';

  @override
  String get chatDeleteUndo => 'Undo';

  @override
  String get chatDeleteChat => 'Delete chat';

  @override
  String chatDeleteSure(String name) {
    return 'Delete the chat with **$name** just for you? $name will still have it.';
  }

  @override
  String get chatDeletedUndo => 'Chat deleted';

  @override
  String get chatLeaveGroupTitle => 'Leave group?';

  @override
  String chatDeleteLeaveSure(String name) {
    return 'Are you sure you want to delete and leave the group **$name**?';
  }

  @override
  String get chatGroupLeftUndo => 'You left the group';

  @override
  String chatDeleteFewTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Delete $count chats',
      one: 'Delete 1 chat',
    );
    return '$_temp0';
  }

  @override
  String get chatDeleteFewSure =>
      'Are you sure you want to delete these chats?';

  @override
  String get chatsDeletedUndo => 'Chats deleted';

  @override
  String get pollNewTitle => 'New poll';

  @override
  String get pollQuestionLabel => 'Question';

  @override
  String get pollQuestionHint => 'Ask a question';

  @override
  String get pollOptionsLabel => 'Options';

  @override
  String get pollOptionHint => 'Option';

  @override
  String get pollAddOption => 'Add option';

  @override
  String get pollOptionsMax => 'You have added the maximum number of options.';

  @override
  String get pollMultipleTitle => 'Allow multiple answers';

  @override
  String get pollAnonymousTitle => 'Anonymous voting';

  @override
  String get pollAnonymousSubtitle => 'Nobody sees who voted for what';

  @override
  String get pollSend => 'Send poll';

  @override
  String get pollDiscardTitle => 'Discard poll?';

  @override
  String get pollDiscardBody => 'Your question and options will be lost.';

  @override
  String get pollDiscardConfirm => 'Discard';

  @override
  String get pollDiscardCancel => 'Cancel';

  @override
  String get pollTypeAnonymous => 'Anonymous poll';

  @override
  String get pollTypePublic => 'Poll';

  @override
  String get pollTypeClosed => 'Final results';

  @override
  String pollVotes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count votes',
      one: '1 vote',
    );
    return '$_temp0';
  }

  @override
  String get pollNoVotes => 'No votes';

  @override
  String get pollVoteButton => 'Vote';

  @override
  String pollViewVotes(int count) {
    return 'View votes ($count)';
  }

  @override
  String get pollResultsTitle => 'Poll results';

  @override
  String pollOptionVoters(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count votes',
      one: '1 vote',
    );
    return '$_temp0';
  }

  @override
  String get messageActionRetractVote => 'Retract vote';

  @override
  String get messageActionStopPoll => 'Stop poll';

  @override
  String get pollStopTitle => 'Stop poll?';

  @override
  String get pollStopBody =>
      'If you stop this poll, nobody can vote in it anymore. This cannot be undone.';

  @override
  String get pollStopConfirm => 'Stop';

  @override
  String get pollStopCancel => 'Cancel';

  @override
  String get pollClosedNotice => 'This poll is closed.';

  @override
  String pollPreviewLine(String question) {
    return 'Poll: $question';
  }

  @override
  String get contactPickerTitle => 'Send a contact';

  @override
  String get contactSearchHint => 'Search phone contacts';

  @override
  String get contactSend => 'Send contact';

  @override
  String get contactAccessTitle => 'Allow access to your contacts';

  @override
  String get contactAccessBody =>
      'SIS asks for your contacts only when you open this list. Nothing is uploaded until you send a contact.';

  @override
  String get contactAllowAccess => 'Allow access';

  @override
  String get contactEmpty => 'No contacts with a phone number';

  @override
  String get contactNoMatch => 'No contact matches your search';

  @override
  String contactPreviewLine(String name) {
    return 'Contact: $name';
  }

  @override
  String get contactPermNote =>
      'Contacts permission is asked only when you open this list';

  @override
  String get autoDownloadSection => 'Media auto-download';

  @override
  String get autoDownloadEnable => 'On';

  @override
  String get autoDownloadWifiOnly => 'Only on Wi-Fi';

  @override
  String get autoDownloadDisabled => 'Off';

  @override
  String get autoDownloadChoose => 'Choose what downloads';

  @override
  String get autoDownloadMobile => 'When using mobile data';

  @override
  String get autoDownloadWifi => 'When connected to Wi-Fi';

  @override
  String get autoDownloadRoaming => 'When roaming';

  @override
  String get autoDownloadPhotos => 'Photos';

  @override
  String get autoDownloadAudio => 'Audio';

  @override
  String get autoDownloadVideos => 'Videos';

  @override
  String get autoDownloadDocuments => 'Documents';

  @override
  String get autoDownloadAllMedia => 'All media';

  @override
  String get autoDownloadNoMedia => 'No media';

  @override
  String get autoDownloadCancel => 'Cancel';

  @override
  String get autoDownloadOk => 'OK';

  @override
  String fileTapToDownload(String size) {
    return '$size · Tap to download';
  }

  @override
  String fileTooBig(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files are over 50 MB and were not sent.',
      one: '1 file is over 50 MB and was not sent.',
    );
    return '$_temp0';
  }

  @override
  String adminTalkFileTooBig(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files are over 25 MB and were not sent.',
      one: '1 file is over 25 MB and was not sent.',
    );
    return '$_temp0';
  }

  @override
  String get adminTalkFileNotSent => 'Not sent. Tap to try again.';

  @override
  String get adminTalkFileDownloading => 'Downloading';

  @override
  String get adminTalkFileDownloadFailed =>
      'Download failed. Tap to try again.';

  @override
  String get adminTalkFileTapToOpen => 'Tap to open';

  @override
  String get adminTalkFileExpired => 'Expired. Files are kept for 7 days.';

  @override
  String get adminTalkFileUpdateNeeded => 'Update SIS to view this file';

  @override
  String get adminTalkFileSaveToDownloads => 'Save to Downloads';

  @override
  String get adminTalkFileSaved => 'File saved to Downloads.';

  @override
  String get adminTalkFileSaveFailed => 'Could not save the file. Try again.';

  @override
  String get adminTalkFileNoApp => 'No app on this phone can open this file.';

  @override
  String get adminTalkFileOpenFailed => 'Could not open this file.';

  @override
  String get adminTalkFileViewerBack => 'Back';

  @override
  String get adminFileReplaced => 'Replaced by a newer version';

  @override
  String adminFileReplacedA11y(String mockName) {
    return 'Open the newest version of $mockName';
  }

  @override
  String get adminTalkAttach => 'Send files';

  @override
  String get fileCannotOpen => 'No app on this phone can open this file.';

  @override
  String get filePhotoTapToDownload => 'Tap to download the photo';

  @override
  String get videoReviewTitle => 'Videos';

  @override
  String videoSendCount(int count) {
    return 'Send ($count)';
  }

  @override
  String videoCompressing(int percent) {
    return 'Compressing $percent%';
  }

  @override
  String videoSending(int percent) {
    return 'Sending $percent%';
  }

  @override
  String get videoWaitingNetwork => 'Waiting for network';

  @override
  String get videoWaiting => 'Waiting…';

  @override
  String get videoCancelSend => 'Cancel';

  @override
  String videoTooLong(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count videos are over 5 minutes and were not added.',
      one: '1 video is over 5 minutes and was not added.',
    );
    return '$_temp0';
  }

  @override
  String get videoTooBig =>
      'This video is too large to send. Pick a smaller one.';

  @override
  String videoPickFailed(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count videos could not be sent. Try again.',
      one: 'This video could not be sent. Try again.',
    );
    return '$_temp0';
  }

  @override
  String get videoFailed => 'This video could not be prepared.';

  @override
  String get videoShare => 'Share';

  @override
  String get videoClose => 'Close';

  @override
  String get videoMute => 'Mute';

  @override
  String get videoUnmute => 'Unmute';

  @override
  String get videoPlay => 'Play';

  @override
  String get videoPause => 'Pause';

  @override
  String get videoCannotPlay => 'This video cannot be played.';

  @override
  String get videoSelectLabel => 'Select video';

  @override
  String get videoGridEmpty => 'No videos yet';

  @override
  String get videoAccessTitle => 'Pick videos right here';

  @override
  String get videoAccessBody =>
      'Allow access so your videos show up here. Nothing is uploaded until you send it.';

  @override
  String get videoAllow => 'Allow videos';

  @override
  String get videoUsePhonePicker => 'Use the phone\'s picker';

  @override
  String get videoLoadMoreFailed => 'Could not load more videos.';

  @override
  String get voicePreviewLine => 'Voice message';

  @override
  String get notifSummaryOne => '1 new message';

  @override
  String notifSummaryMany(int count) {
    return '$count new messages';
  }

  @override
  String notifSummaryChats(int count, int chats) {
    return '$count new messages from $chats chats';
  }

  @override
  String get notifChannelSummary => 'Summary';

  @override
  String get notifChannelMessages => 'New messages';

  @override
  String get voiceHoldHint => 'Hold to record, release to send';

  @override
  String get voiceMicDenied => 'Allow the microphone in Settings to record.';

  @override
  String get voiceMicFailed => 'Could not start recording.';

  @override
  String get voicePauseRecording => 'Pause recording';

  @override
  String get voiceResumeRecording => 'Resume recording';

  @override
  String get voiceDictationUnavailable =>
      'Dictation is not available for this language on this phone.';

  @override
  String get voiceSlideToCancel => 'Slide to cancel';

  @override
  String get voiceCancel => 'Cancel';

  @override
  String get voiceShowText => 'Show text';

  @override
  String get voiceHideText => 'Hide text';

  @override
  String get voiceCannotPlay => 'This voice message cannot be played.';

  @override
  String get voiceButtonVoice => 'Record a voice message';

  @override
  String get voiceButtonDictation => 'Dictate text';

  @override
  String get voiceSend => 'Send voice message';

  @override
  String get stickerPreviewLine => 'Sticker';

  @override
  String get stickerAlbumPreviewLine => 'Sticker album';

  @override
  String get stickerButtonTooltip => 'Stickers';

  @override
  String get stickerKeyboardTooltip => 'Keyboard';

  @override
  String get stickerTabRecent => 'Recent';

  @override
  String get stickerTabFavourites => 'Favorites';

  @override
  String get stickerTabStarter => 'SIS starter pack';

  @override
  String get stickerTabMine => 'My stickers';

  @override
  String get stickerTabNew => '+ New';

  @override
  String get stickerEmptyRecent => 'Stickers you send show up here.';

  @override
  String get stickerEmptyFavourites =>
      'Long-press a sticker in a chat to add it to your favorites.';

  @override
  String get stickerEmptyAlbum => 'This album is empty.';

  @override
  String get stickerNoAlbums =>
      'No albums yet. Make one to keep your stickers.';

  @override
  String get stickerLabel => 'Sticker';

  @override
  String get stickerLoadFailed => 'Could not load this sticker.';

  @override
  String get messageActionStickerFavourite => 'Add to favorites';

  @override
  String get messageActionStickerAlbum => 'Add to album';

  @override
  String get stickerAddedFavourite => 'Added to favorites';

  @override
  String stickerAddedAlbum(String name) {
    return 'Added to $name';
  }

  @override
  String get stickerPickAlbumTitle => 'Add to album';

  @override
  String get stickerNewAlbum => 'New album';

  @override
  String get stickerAlbumNameHint => 'Album name';

  @override
  String get stickerAlbumCreate => 'Create';

  @override
  String get stickerAlbumRenameTitle => 'Rename album';

  @override
  String get stickerAlbumsTitle => 'My albums';

  @override
  String stickerAlbumsCount(int count, int max) {
    return '$count of $max';
  }

  @override
  String get stickerAlbumShare => 'Share album';

  @override
  String get stickerAlbumRename => 'Rename';

  @override
  String get stickerAlbumDelete => 'Delete album';

  @override
  String get stickerAlbumDeleteTitle => 'Delete this album?';

  @override
  String get stickerAlbumDeleteBody =>
      'The album is deleted for you only. Stickers in chats stay.';

  @override
  String get stickerDelete => 'Delete';

  @override
  String get stickerCancel => 'Cancel';

  @override
  String get stickerAlbumShared => 'Album shared';

  @override
  String stickerAlbumStickers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count stickers',
      one: '1 sticker',
    );
    return '$_temp0';
  }

  @override
  String get stickerAlbumAdd => 'Add album';

  @override
  String get stickerAlbumAddFavourites => 'Add to favorites';

  @override
  String get stickerAlbumAdded => 'Album added';

  @override
  String get stickerAlbumFavouritesAdded => 'Added to your favorites';

  @override
  String get stickerAlbumGone => 'This album is no longer available.';

  @override
  String get stickerRemoveFromAlbum => 'Remove from album';

  @override
  String get stickerRemoveFavourite => 'Remove from favorites';

  @override
  String stickerLimitAlbums(int max) {
    return 'You can have up to $max albums.';
  }

  @override
  String stickerLimitInAlbum(int max) {
    return 'An album holds up to $max stickers.';
  }

  @override
  String stickerLimitFavourites(int max) {
    return 'You can keep up to $max favorites.';
  }

  @override
  String get stickerCreateTitle => 'Create sticker';

  @override
  String get makerUsePhoto => 'Use a photo';

  @override
  String get makerCancel => 'Cancel';

  @override
  String get makerCutoutTitle => 'Remove background';

  @override
  String get makerWhole => 'Whole image';

  @override
  String get makerCut => 'No background';

  @override
  String get makerErase => 'Erase';

  @override
  String get makerRestore => 'Restore';

  @override
  String get makerUndo => 'Undo';

  @override
  String get makerReset => 'Reset';

  @override
  String get makerBrushHint => 'Paint to erase or bring back parts';

  @override
  String get makerCutoutPreparing => 'Removing background…';

  @override
  String get makerCutoutUnavailable =>
      'Couldn\'t remove the background right now. Your image stays as it is.';

  @override
  String get makerCutoutNoSupport =>
      'This phone can\'t remove backgrounds. Your image stays as it is.';

  @override
  String get makerEditTitle => 'Edit sticker';

  @override
  String get makerEditHint => 'Add text or draw on your sticker';

  @override
  String get makerToAlbum => 'Save to album';

  @override
  String get makerTextTitle => 'Text';

  @override
  String get makerTextHint => 'Type your text';

  @override
  String get makerSize => 'Size';

  @override
  String get makerFontSans => 'Sans';

  @override
  String get makerFontSerif => 'Serif';

  @override
  String get makerFontHand => 'Handwriting';

  @override
  String get makerDrawTitle => 'Draw';

  @override
  String get makerThin => 'Thin';

  @override
  String get makerMedium => 'Medium';

  @override
  String get makerThick => 'Thick';

  @override
  String get makerSaveTitle => 'Save sticker';

  @override
  String get makerFull => 'Full';

  @override
  String get makerLimitReached => 'Limit reached';

  @override
  String get makerAlsoFavourite => 'Also add to favorites';

  @override
  String get makerSave => 'Save';

  @override
  String get makerDone => 'Done';

  @override
  String get makerSaveFailed => 'Could not save the sticker. Try again.';

  @override
  String makerSaveToCount(int count, int max) {
    return 'Save to album ($count/$max)';
  }

  @override
  String makerCountOf(int count, int max) {
    return '$count/$max';
  }

  @override
  String makerSavedTo(String name) {
    return 'Saved to $name';
  }

  @override
  String get makerGalleryTitle => 'Choose a photo';

  @override
  String get makerRecent => 'Recent';

  @override
  String get videoPlayerClose => 'Close';

  @override
  String get videoPlayerDone => 'Done';

  @override
  String get videoPlayerCopy => 'Copy link';

  @override
  String get videoPlayerCopied => 'Link copied';

  @override
  String videoOpenIn(String site) {
    String _temp0 = intl.Intl.selectLogic(site, {
      'youtube': 'Open in YouTube',
      'instagram': 'Open in Instagram',
      'tiktok': 'Open in TikTok',
      'x': 'Open in X',
      'other': 'Open in browser',
    });
    return '$_temp0';
  }

  @override
  String videoPlayerPrivacy(String site) {
    return '$site sees your IP address and device while you watch. SIS deletes its cookies when you close.';
  }

  @override
  String get videoRefusedPrivate => 'This video is private.';

  @override
  String get videoRefusedDeleted => 'This video was deleted.';

  @override
  String get videoRefusedRegion =>
      'This video is not available in your region.';

  @override
  String get videoRefusedLogin => 'Sign in to watch this video.';

  @override
  String get videoRefusedOther => 'This video could not be loaded.';

  @override
  String get videoRefusedMore => 'It cannot play inside SIS.';

  @override
  String get adminUnk => 'I don\'t know that command.';

  @override
  String get adminNoem => 'That command needs an email address.';

  @override
  String get adminBad => 'That email address doesn\'t look right.';

  @override
  String get staffChatTitleFallback => 'Team chat';

  @override
  String get adminHelpHeader => 'Commands:';

  @override
  String adminIosOk(String email) {
    return 'Added $email to the allowlist. Apple will email the invite. Tell them to sign in with the same email.';
  }

  @override
  String get adminP1 => 'Sending the invite to Apple…';

  @override
  String get adminP2 => 'Apple is slow. Trying again (2 of 3)…';

  @override
  String get adminP3 => 'Apple accepted. The invite email is on its way.';

  @override
  String adminFail(String email, String reason) {
    return 'Type the command again to retry. The Apple step failed for $email: $reason. The allowlist row is saved.';
  }

  @override
  String adminAndOk(String email) {
    return 'Added $email to the allowlist. One step by hand: add this email to the internal testers list in Play Console.';
  }

  @override
  String get adminFwdTitle => 'Ready to forward';

  @override
  String adminFwdBody(String email, String link) {
    return 'Hi! You can test SIS on Android now.\n1. Open this link and accept the invite: $link\n2. Install SIS from Google Play.\n3. Sign in with this email: $email';
  }

  @override
  String get adminCopy => 'Copy';

  @override
  String get adminCopied => 'Copied';

  @override
  String get adminShare => 'Share';

  @override
  String get adminConfTitle => 'Remove this tester?';

  @override
  String adminConfBody(String email) {
    return '$email loses access to SIS.';
  }

  @override
  String get adminConfNo => 'Cancel';

  @override
  String get adminConfYes => 'Remove';

  @override
  String get adminConfDone => 'Removed';

  @override
  String get adminConfCancelled => 'Canceled';

  @override
  String get adminCardConfirm => 'Confirm';

  @override
  String get adminCardCancel => 'Cancel';

  @override
  String get adminCardDone => 'Done';

  @override
  String get adminCardExpired => 'Expired';

  @override
  String adminRmOk(String email) {
    return 'Removed $email from the allowlist. Now remove it by hand in Play: Play Console > Internal testing > Testers: delete this email from the internal testers list.';
  }

  @override
  String get adminCanOk => 'Canceled. Nothing was removed.';

  @override
  String adminNoList(String email) {
    return '$email is not on the tester list.';
  }

  @override
  String adminR1(String email) {
    return 'Removing $email from the TestFlight group…';
  }

  @override
  String get adminR2 => 'Apple is slow. Trying again (2 of 3)…';

  @override
  String get adminR3 => 'Removed from TestFlight.';

  @override
  String adminFailRm(String email, String reason) {
    return 'Type the command again to retry. The Apple step failed for $email: $reason. The allowlist row is already removed.';
  }

  @override
  String get adminReasonTimeout => 'Apple did not answer in time';

  @override
  String get adminReasonRejected => 'Apple refused the request';

  @override
  String get adminReasonDispatch => 'GitHub could not start the job';

  @override
  String adminListHeader(int count) {
    return 'Testers: $count';
  }

  @override
  String adminListIos(int count) {
    return 'iPhone ($count)';
  }

  @override
  String adminListAnd(int count) {
    return 'Android ($count)';
  }

  @override
  String get adminRate => 'Too many commands. Wait a minute and try again.';

  @override
  String get adminKeep => 'Canceled: this card is no longer valid.';

  @override
  String get adminErr => 'Something went wrong. Nothing was changed.';

  @override
  String get adminNoLink =>
      'The Play opt-in link is not set yet. Ask the owner to set it, then type the command again.';

  @override
  String adminListOther(int count) {
    return 'Other ($count)';
  }

  @override
  String get findPeopleTitle => 'Find people';

  @override
  String get findPeopleSub => 'From your phone contacts';

  @override
  String get findOnSis => 'On SIS';

  @override
  String get findNotOnSis => 'Not on SIS yet';

  @override
  String get findNotOnSisSub => 'Not on SIS';

  @override
  String get findMessage => 'Message';

  @override
  String get findInvite => 'Invite';

  @override
  String get findDiscTitle => 'Find people from your phone contacts';

  @override
  String get findDiscBody =>
      'SIS sends the coded (hashed) email addresses of your contacts to the SIS server to show which of them use SIS. This happens each time you open Find people. The codes are not stored; SIS only keeps a note of which members you found. Names and phone numbers stay on your phone.';

  @override
  String get findContinue => 'Continue';

  @override
  String get findNotNow => 'Not now';

  @override
  String get findAskTitle => 'Find your friends on SIS';

  @override
  String get findAskBody =>
      'SIS can look at your phone contacts to show who is already here.';

  @override
  String get findAllow => 'Allow access to contacts';

  @override
  String get findLater => 'Try again later.';

  @override
  String get findEmpty => 'No contacts found';

  @override
  String get appearanceModeTitle => 'Light or dark';

  @override
  String get appearanceModeFollow => 'System default';

  @override
  String get appearanceModeFollowHint =>
      'Matches your phone’s Light or Dark setting';

  @override
  String get appearanceModeLight => 'Light';

  @override
  String get appearanceModeDark => 'Dark';

  @override
  String get appearanceModeNoteBuiltIn =>
      'Your theme keeps its own colors; this only picks the light or dark version.';

  @override
  String appearanceModeNoteFollows(String name) {
    return '“$name” follows this choice.';
  }

  @override
  String appearanceModeNoteAlwaysLight(String name) {
    return '“$name” is always light. It stays light whatever you choose here.';
  }

  @override
  String appearanceModeNoteAlwaysDark(String name) {
    return '“$name” is always dark. It stays dark whatever you choose here.';
  }

  @override
  String get cropCancel => 'Cancel';

  @override
  String get cropDone => 'Done';

  @override
  String get cropReset => 'Reset';

  @override
  String get cropOriginal => 'Original';

  @override
  String get cropSquare => 'Square';

  @override
  String get cropFree => 'Free';

  @override
  String get cropButtonLabel => 'Crop photo';

  @override
  String get cropRotateLabel => 'Rotate';

  @override
  String get noticeNewMessage => 'New message';

  @override
  String get noticeReactionGeneric => 'New reaction to your message';

  @override
  String noticeReactionToMessage(String emoji) {
    return 'Reacted $emoji to your message';
  }

  @override
  String noticeReactionToQuote(String emoji, String quote) {
    return 'Reacted $emoji to: \"$quote\"';
  }

  @override
  String noticeReactionToPhoto(String emoji) {
    return 'Reacted $emoji to your photo';
  }

  @override
  String noticeReactionToVideo(String emoji) {
    return 'Reacted $emoji to your video';
  }

  @override
  String noticeReactionToSticker(String emoji) {
    return 'Reacted $emoji to your sticker';
  }

  @override
  String noticeReactionToVoice(String emoji) {
    return 'Reacted $emoji to your voice message';
  }

  @override
  String noticeReactionToFile(String emoji) {
    return 'Reacted $emoji to your file';
  }

  @override
  String get salesTitle => 'Total money';

  @override
  String salesPrevTitle(String date) {
    return 'Previous day\'s total ($date)';
  }

  @override
  String salesFetched(String source, String time) {
    return 'Fetched from $source at $time';
  }

  @override
  String salesFetchedNoSource(String time) {
    return 'Fetched at $time';
  }

  @override
  String get salesFail => 'The service did not answer. Try again later.';

  @override
  String get salesOff => 'This command is turned off.';

  @override
  String salesUnknown(String cmd) {
    return 'Unknown command. Try $cmd.';
  }

  @override
  String get salesRate => 'Too many commands. Wait a minute and try again.';

  @override
  String salesSwOn(String cmd) {
    return '$cmd is turned on.';
  }

  @override
  String salesSwOff(String cmd) {
    return '$cmd is turned off.';
  }

  @override
  String get salesHint => 'Type / for commands';

  @override
  String get adminHint => 'Type / for commands';

  @override
  String get cmdArgEmail => 'Email';

  @override
  String get cmdArgTag => 'Tag';

  @override
  String cmdRowLabel(String command, String meaning) {
    return '$command, $meaning';
  }

  @override
  String get salesNotEnc => 'Not end-to-end encrypted';

  @override
  String get messageDeleteQuestion =>
      'Are you sure you want to delete this message?';

  @override
  String get messageDeleteFewQuestion =>
      'Are you sure you want to delete these messages?';

  @override
  String messageDeleteAlsoFor(String name) {
    return 'Also delete for $name';
  }

  @override
  String get messageDeleteConfirm => 'Delete';

  @override
  String get messageDeleteForAllMembers => 'Delete for all members';

  @override
  String get messageDeleteMediaNote =>
      'Forwarded copies and copies saved outside SIS won\'t be deleted.';

  @override
  String messageDeleteTooLate(int hours) {
    return 'Too late: $hours hours have passed';
  }

  @override
  String get groupCloseTitle => 'Close group?';

  @override
  String get groupCloseBody =>
      'Closing this group will remove all members, including you. Nobody can write in it again. This can\'t be undone.';

  @override
  String get groupCloseAction => 'Close group';

  @override
  String get groupCloseDebugWarning =>
      'Testers send their feedback to this group. If you close it, they can\'t send feedback here again.';

  @override
  String composerGroupClosed(String name) {
    return 'This group was closed by $name';
  }

  @override
  String get composerGroupClosedNoName => 'This group was closed';

  @override
  String eventClosed(String name) {
    return '$name closed the group';
  }

  @override
  String get failPeerKeysCheck =>
      'Could not check this person\'s encryption keys. Try again.';

  @override
  String get failPeerAppOld =>
      'Not sent. This person\'s SIS is too old to open this kind of message. Send it again after they update SIS.';

  @override
  String get failPeerKeysMissing =>
      'Not sent. This person can\'t receive locked messages right now. Try again after they open SIS.';

  @override
  String get failPeerKeysChanged =>
      'Not sent. This person\'s security code changed. Tap the line in the chat to check it.';

  @override
  String get failNameEmpty => 'Enter a name';

  @override
  String get failDenied => 'You don\'t have permission to do that.';

  @override
  String get failSearchLimit =>
      'Too many searches. Try again in a little while.';

  @override
  String get failStickerLimit => 'You have reached the sticker limit.';

  @override
  String get failStickerCreate => 'Could not create the sticker.';

  @override
  String get failPollClosed => 'This poll is closed.';

  @override
  String get failVideoPrepare => 'This video could not be prepared.';

  @override
  String get failCanceled => 'Canceled.';

  @override
  String get failLocationOff => 'Location is turned off for SIS.';

  @override
  String get failPositionNotFound =>
      'Could not find your position. Check that location is on.';

  @override
  String get failAppleEmail =>
      'SIS needs your real email address. In Apple\'s sign-in choose Share My Email and try again.';

  @override
  String get failEncryptionSetup =>
      'Setting up encryption. Try again in a moment.';

  @override
  String get failKeysSave =>
      'Could not save the encryption keys on this phone.';

  @override
  String get failGeneric => 'Something went wrong. Try again.';

  @override
  String get failOffline => 'No connection. Check your internet and try again.';

  @override
  String get failServer => 'Something went wrong on our side. Try again.';

  @override
  String get failSignIn => 'Could not sign in. Try again.';

  @override
  String get failSignInCanceled => 'Sign-in canceled.';

  @override
  String get failMessageSave => 'Could not save the message on this phone.';

  @override
  String get failPlaceSearch => 'Place search isn\'t available right now.';

  @override
  String get failFileUnavailable => 'This file is not available.';

  @override
  String get failPhotoUnavailable => 'This photo is not available.';

  @override
  String get failTagTaken => 'That tag was just taken. Choose another one.';

  @override
  String get failNameNotAllowed => 'That name or tag is not allowed.';

  @override
  String get failTagShort => 'Use at least 3 characters';

  @override
  String get failTagLong => 'Use at most 20 characters';

  @override
  String get failTagStart => 'Start with a letter';

  @override
  String get failTagChars => 'Use letters, digits and _ only';

  @override
  String failNameTooLong(int max) {
    return 'Use at most $max characters';
  }

  @override
  String get adminTitle => 'Admin Panels';

  @override
  String get adminTalk => 'Talk';

  @override
  String get adminQuestions => 'Questions';

  @override
  String get adminTasks => 'Tasks';

  @override
  String get adminDashboard => 'Dashboard';

  @override
  String get adminLoadFailed => 'Could not load. Try again.';

  @override
  String get adminRetry => 'Try again';

  @override
  String get adminRename => 'Rename';

  @override
  String get adminDelete => 'Delete';

  @override
  String get adminDeleteConfirm =>
      'Do you want to permanently delete this conversation?';

  @override
  String get adminTalkHint => 'Message the manager';

  @override
  String get adminTalkEmpty =>
      'No conversations yet. Write below to start one.';

  @override
  String get adminSendFailed =>
      'Message not sent. Your text is still here. Try again.';

  @override
  String get adminTalkPin => 'Pin';

  @override
  String get adminTalkUnpin => 'Unpin';

  @override
  String get adminTalkPinned => 'Pinned';

  @override
  String get adminTalkPinFailed => 'Could not pin. Try again.';

  @override
  String get adminTalkRenameTitle => 'Rename conversation';

  @override
  String get adminTalkRenameHint => 'Conversation name';

  @override
  String get adminTalkRenameOneLine => 'Write the name on one line';

  @override
  String get adminTalkRenameRejected =>
      'Name not changed. Your computer did not accept it.';

  @override
  String get adminTalkRenameFailed => 'Could not rename. Try again.';

  @override
  String get adminTalkUnpinFailed => 'Could not unpin. Try again.';

  @override
  String get adminTalkReopen => 'Reopen';

  @override
  String get adminTalkDoneFailed => 'Could not mark as done. Try again.';

  @override
  String get adminTalkReopenFailed => 'Could not reopen. Try again.';

  @override
  String get adminSwitchFailed => 'Could not change the mode. Try again.';

  @override
  String get adminDashEco => 'Eco Mode';

  @override
  String get adminDashFocus => 'Focus';

  @override
  String get adminDashUltra => 'Ultra Focus';

  @override
  String adminTalkDoneSection(int count) {
    return 'Done ($count)';
  }

  @override
  String get adminRecommended => 'Recommended';

  @override
  String get adminOther => 'Other (write your own answer)';

  @override
  String get adminTalkMarkDone => 'Mark as done';

  @override
  String get adminDone => 'Done';

  @override
  String adminSend(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Send ($count)',
      zero: 'Send',
    );
    return '$_temp0';
  }

  @override
  String get adminWaiting => 'Sent, not read yet';

  @override
  String adminQuestionPosition(int i, int n) {
    return '$i of $n';
  }

  @override
  String get adminQuestionYourAnswer => 'Your answer';

  @override
  String get adminQuestionClosedNoAnswer => 'Closed without an answer';

  @override
  String get adminQuestionTalkDeleted => 'Talk: deleted conversation';

  @override
  String get adminQuestionWhy => 'Why we ask';

  @override
  String get adminSave => 'Save';

  @override
  String get adminWriteAnswer => 'Write your answer';

  @override
  String adminAllAnsweredTitle(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'All $n questions answered',
      one: 'Question answered',
    );
    return '$_temp0';
  }

  @override
  String adminSomeAnsweredTitle(int a, int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n questions',
      one: '1 question',
    );
    return '$a of $_temp0 answered';
  }

  @override
  String get adminAllAnsweredHint =>
      'Swipe right to go back and change an answer.';

  @override
  String get adminTalkAbout => 'Talk about this';

  @override
  String get adminQuestionsEmpty => 'No open questions';

  @override
  String adminQuestionFromLabel(String conv) {
    return 'From $conv';
  }

  @override
  String adminQuestionCountText(int n) {
    return '$n to answer';
  }

  @override
  String get adminQuestionsSent => 'Sent';

  @override
  String get adminQuestionsNotSentYet => 'Not sent yet';

  @override
  String get adminQuestionsReadyToSend => 'Ready to send';

  @override
  String adminQuestionsDraftA11y(String group, int q, int n) {
    String _temp0 = intl.Intl.selectLogic(group, {
      'urgent': 'Urgent',
      'job': 'Job waiting',
      'noRush': 'No rush',
      'other': 'All',
    });
    String _temp1 = intl.Intl.pluralLogic(
      q,
      locale: localeName,
      other: '$q questions',
      one: '1 question',
    );
    String _temp2 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n answers not sent yet',
      one: '1 answer not sent yet',
    );
    return '$_temp0, $_temp1, $_temp2';
  }

  @override
  String adminQuestionsAllSent(int s) {
    String _temp0 = intl.Intl.pluralLogic(
      s,
      locale: localeName,
      other: 'All answers sent',
      one: 'Answer sent',
    );
    return '$_temp0';
  }

  @override
  String get adminEndNothingElse => 'Nothing else to answer here.';

  @override
  String adminEndAnswersSent(int s) {
    String _temp0 = intl.Intl.pluralLogic(
      s,
      locale: localeName,
      other: '$s answers sent',
      one: '1 answer sent',
    );
    return '$_temp0';
  }

  @override
  String adminEndStillOpen(int o) {
    String _temp0 = intl.Intl.pluralLogic(
      o,
      locale: localeName,
      other:
          '$o questions are still open. Swipe right to go back and answer them.',
      one: '1 question is still open. Swipe right to go back and answer it.',
    );
    return '$_temp0';
  }

  @override
  String get adminEndNothingSent =>
      'Nothing sent yet. Swipe right to go back and answer.';

  @override
  String get adminBoxM => 'Manager';

  @override
  String get adminBoxC => 'AI Control';

  @override
  String get adminBoxS => 'Support';

  @override
  String get adminBasis => 'Based on';

  @override
  String get adminGo => 'Go';

  @override
  String get adminDiscard => 'Discard';

  @override
  String get adminDecided => 'Decision saved';

  @override
  String get adminTasksEmpty => 'Nothing waits for you';

  @override
  String adminTasksWaitYou(int n) {
    return 'Waits for you $n';
  }

  @override
  String adminTasksOther(int n) {
    return 'Other tasks $n';
  }

  @override
  String get adminTasksAllEmpty => 'No other tasks';

  @override
  String get adminTasksGoLine => 'Tap a task, then Go or Discard';

  @override
  String adminTasksFrom(String who) {
    return 'From $who';
  }

  @override
  String adminTasksShowAll(int n) {
    return 'Show all $n';
  }

  @override
  String get adminCards => 'Cards';

  @override
  String get adminCardsEmpty => 'No cards yet';

  @override
  String get adminCardsNoMatch => 'No cards found';

  @override
  String get adminCardsSearch => 'Search cards';

  @override
  String get adminCardsAll => 'All';

  @override
  String get adminCardsFilters => 'Filters';

  @override
  String adminCardsFiltersOn(int count) {
    return 'Filters, $count on';
  }

  @override
  String get adminCardsFiltersTitle => 'Filters';

  @override
  String get adminCardsActive => 'Active';

  @override
  String get adminCardsProposed => 'Proposed';

  @override
  String get adminCardsRule => 'Rule';

  @override
  String get adminCardsApp => 'App';

  @override
  String get adminCardApplies => 'Applies to';

  @override
  String get adminCardArea => 'Area';

  @override
  String get adminCardWhen => 'When';

  @override
  String get adminCardWords => 'Your words';

  @override
  String get adminCardAllows => 'Allows';

  @override
  String get adminCardForbids => 'Forbids';

  @override
  String get adminDashUsage => 'AI usage limits';

  @override
  String get adminDashUsageSession => '5-hour limit';

  @override
  String get adminDashUsageWeek => 'Weekly limit';

  @override
  String get adminDashUsageSpend => 'Spend limit';

  @override
  String adminDashUsageLine(int percent, String time) {
    return '$percent% used · resets $time';
  }

  @override
  String adminDashUsageSessionA11y(int percent, String time) {
    return '5-hour limit: $percent% used, resets $time';
  }

  @override
  String adminDashUsageWeekA11y(int percent, String time) {
    return 'Weekly limit: $percent% used, resets $time';
  }

  @override
  String adminDashUsageSpendA11y(int percent, String time) {
    return 'Spend limit: $percent% used, resets $time';
  }

  @override
  String get adminDashContext => 'Context size';

  @override
  String get adminDashWorking => 'Running now';

  @override
  String get adminDashComputer => 'Computer load';

  @override
  String get adminConnDirect => 'Connected directly to your computer';

  @override
  String get adminConnCloud => 'Connected through the cloud server';

  @override
  String adminQuestionsUrgent(int n) {
    return 'Urgent $n';
  }

  @override
  String adminQuestionsJobWaiting(int n) {
    return 'Job waiting $n';
  }

  @override
  String adminQuestionsNoRush(int n) {
    return 'No rush $n';
  }

  @override
  String adminQuestionsAll(int n) {
    return 'All $n';
  }

  @override
  String get adminQuestionsUrgentEmpty => 'No urgent questions';

  @override
  String get adminQuestionsJobEmpty => 'No job is waiting for your answer';

  @override
  String get adminQuestionsNoRushEmpty => 'No questions that can wait';

  @override
  String get adminDashTasksWaitYou => 'Your review';

  @override
  String get adminDashTasksWaitYouLine => 'You look, answer or do a step';

  @override
  String get adminDashTasksTesters => 'Tester review';

  @override
  String get adminDashTasksTestersLine => 'Testers try it on their phones';

  @override
  String get adminDashTasksDesigner => 'Human designer';

  @override
  String get adminDashTasksDesignerLine =>
      'Waits for the human designer\'s drawing or answer';

  @override
  String get adminDashTasksWorking => 'In progress';

  @override
  String get adminDashTasksWorkingLine => 'Being built or tested now';

  @override
  String get adminDashTasksReady => 'Ready';

  @override
  String get adminDashTasksReadyLine => 'Goes out with the next release';

  @override
  String get adminDashTasksNotStarted => 'Not started';

  @override
  String get adminDashTasksNotStartedLine => 'Waits for its turn to start';

  @override
  String get adminDashTasksLater => 'Later';

  @override
  String get adminDashTasksLaterLine => 'Waits for a date or another task';

  @override
  String get adminDashTaskDetails => 'Task details';

  @override
  String get adminDashTaskWhat => 'What it is';

  @override
  String get adminDashTaskToDo => 'What you need to do';

  @override
  String get adminDashTaskWaitsFor => 'What it waits for';

  @override
  String get adminDashTodo => 'To-do lists';

  @override
  String get adminDashTodoLine => 'Small steps being done right now';

  @override
  String adminDashTasksMore(int n) {
    return '$n more on the computer';
  }

  @override
  String get adminConnConnecting => 'Connecting';

  @override
  String get adminConnOffline =>
      'No connection to your computer. Nobody there can read a new message now.';

  @override
  String get adminDashEmpty => 'Nothing open';

  @override
  String get adminDashWorkStateRunning => 'running';

  @override
  String get adminDashWorkStateShell => 'running a command';

  @override
  String get adminDashWorkStateStale => 'not responding';

  @override
  String get adminDashWorkStateUnknown => 'state unknown';

  @override
  String adminDashWorkCalledBy(String state, String caller) {
    return '$state, started by $caller';
  }

  @override
  String get adminLinkTitle => 'Link this phone';

  @override
  String get adminLinkBody =>
      'Compare this code with the one in the Questions panel on your computer. If they match, tap Matches.';

  @override
  String get adminLinkButton => 'Matches';

  @override
  String get adminLinkStatusIdle =>
      'You can link this phone only at your computer.';

  @override
  String get adminLinkStatusWorking => 'Waiting for your computer to confirm…';

  @override
  String get adminLinkStatusDone => 'This phone is linked';

  @override
  String get adminLinkStatusFailed => 'Could not link this phone. Try again.';

  @override
  String get adminLinkCodeChanged =>
      'The code changed. Check the new code at your computer before you tap Matches.';

  @override
  String get adminUnlockReason => 'Unlock your phone to open Admin Panels';

  @override
  String get adminUnlockNoLock =>
      'To open Admin Panels, set a screen lock (PIN, pattern, fingerprint or face) in your phone\'s Settings, then come back.';

  @override
  String get adminUnlockCancelled =>
      'Admin Panels stay closed. Unlock your phone to see them.';

  @override
  String get adminUnlockRetry => 'Unlock';

  @override
  String get adminTalkTruncated => 'Only the latest messages are shown here.';

  @override
  String get adminTalkHistoryLoading => 'Loading older messages…';

  @override
  String get adminTalkOlderMissing => 'Older messages are not available.';

  @override
  String get adminQuestionTalkInBox => 'Talk in the Box';

  @override
  String get adminQuestionTalkFailed =>
      'Could not start the conversation. Try again.';

  @override
  String get adminAnswerSending => 'Sending';

  @override
  String get adminAnswerNotSent => 'Not sent';

  @override
  String get adminAnswerRetry => 'Resend';

  @override
  String get adminAnswerNotSentYet => 'Not sent yet. Your computer may be off.';

  @override
  String get adminAnswerNewConversation => 'Send as a new conversation';

  @override
  String get adminReasonConvMissing =>
      'This conversation was deleted on your computer.';

  @override
  String get adminReasonNotOpen =>
      'This was already answered or closed on your computer.';

  @override
  String get adminReasonDeskOnly =>
      'You can answer this only at your computer.';

  @override
  String get adminReasonUnknownItem =>
      'This item no longer exists on your computer.';

  @override
  String get adminReasonGeneric => 'Something went wrong. Try again.';

  @override
  String get adminDashboardStale =>
      'No fresh status from your computer. It may be off or asleep.';

  @override
  String get chatSettingsTitle => 'Chat settings';

  @override
  String get chatMutedSoundVibrationNote =>
      'Sound and vibration are off while this chat is muted.';

  @override
  String get chatMutedSoundNote => 'Sound is off while this chat is muted.';

  @override
  String get alertChoiceDefaultHint => 'Follows your notification settings';

  @override
  String get groupInviteTitle => 'Invite link';

  @override
  String get groupInviteHelp =>
      'Only accounts invited to SIS can join with this link.';

  @override
  String get groupInviteTimeLimit => 'Time limit';

  @override
  String get groupInviteNoLimit => 'No limit';

  @override
  String groupInviteDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get groupInviteTimeNote => 'The time starts when you save.';

  @override
  String groupInviteValidUntil(String date, String time) {
    return 'Works until $date, $time.';
  }

  @override
  String get groupInviteShare => 'Share link';

  @override
  String get groupInviteReset => 'Reset link';

  @override
  String get groupInviteTurnOff => 'Turn off link';

  @override
  String get groupInviteResetDone => 'Link reset';

  @override
  String get groupInviteTurnedOff => 'Link turned off';

  @override
  String get groupInviteResetTitle => 'Reset link?';

  @override
  String get groupInviteResetBody =>
      'The old link will stop working. A new link is made with the same time limit, and the time starts again.';

  @override
  String get groupInviteTurnOffTitle => 'Turn off link?';

  @override
  String get groupInviteTurnOffBody =>
      'No one can join with this link anymore. You can create a new link later.';

  @override
  String get groupInviteTurnOffAction => 'Turn off';

  @override
  String get groupInviteNoneTitle => 'No link yet';

  @override
  String get groupInviteNoneBody =>
      'Create a link and share it with accounts invited to SIS.';

  @override
  String get groupInviteCreate => 'Create link';

  @override
  String get groupInviteExpiredNote =>
      'Expired · No one can join with this link anymore.';

  @override
  String get groupInviteCreateNew => 'Create new link';

  @override
  String get groupInviteSaveFailed =>
      'Could not save the change. The current link has not changed.';

  @override
  String get groupInviteOffline =>
      'No internet connection. You can copy and share the link, but you can\'t change it now.';

  @override
  String get groupInviteNoneOfflineBody =>
      'Connect to the internet to create a link.';

  @override
  String get inviteNoInternet => 'No internet connection';

  @override
  String groupInviteShareText(String link) {
    return 'SIS group invite. In SIS, choose Join with a link and paste this link: $link';
  }

  @override
  String get joinLinkTitle => 'Join with a link';

  @override
  String get joinLinkHint => 'Paste the invite link';

  @override
  String get joinLinkHelp =>
      'Ask a group admin for the invite link, then paste it here.';

  @override
  String get commonPaste => 'Paste';

  @override
  String get joinLinkNotInvite =>
      'This is not a SIS invite link. Check it and try again.';

  @override
  String get joinLinkTooManyTries => 'Too many tries. Try again later.';

  @override
  String get joinLinkOffline =>
      'No internet connection. Connect and try again.';

  @override
  String get inviteInvalidPageTitle => 'Link can\'t be used';

  @override
  String get inviteInvalidTitle => 'This invite link is not valid';

  @override
  String get inviteInvalidBody =>
      'It may have expired, or an admin may have reset or turned it off.';

  @override
  String get inviteJoinGroup => 'Join group';

  @override
  String get inviteJoinNoHistory => 'New members can\'t see earlier messages.';

  @override
  String get inviteJoiningStatus => 'Joining the group…';

  @override
  String get inviteJoining => 'Joining…';

  @override
  String get inviteJoinFailed => 'Could not join the group. Try again.';

  @override
  String get inviteJoinOfflineBody =>
      'You need the internet to join the group.';

  @override
  String get inviteJoinNotDone => 'You have not joined yet.';

  @override
  String get inviteJoinedToast => 'You joined the group';

  @override
  String eventJoinedByLink(String name) {
    return '$name joined the group via invite link';
  }

  @override
  String get inviteAlreadyTitle => 'Already a member';

  @override
  String get inviteAlreadyBody => 'You are already in this group.';

  @override
  String get inviteOpenGroup => 'Go to group';

  @override
  String get inviteClosedBody => 'No one can join it anymore.';

  @override
  String get inviteRemovedTitle => 'You were removed';

  @override
  String get inviteRemovedBody => 'Only a group admin can add you back.';

  @override
  String get messageShowMore => 'Show more';

  @override
  String get messageShowLess => 'Show less';

  @override
  String get adminPreviewClose => 'Close';

  @override
  String get adminPreviewTitle => 'Preview';

  @override
  String adminMarksSend(String name) {
    return 'Send marks: $name';
  }

  @override
  String adminMarksSent(String name) {
    return 'Marks sent: $name';
  }

  @override
  String adminMarksSending(String name) {
    return 'Sending marks: $name';
  }

  @override
  String adminMarksNotSent(String name) {
    return 'Marks not sent: $name';
  }

  @override
  String get adminPreviewStopped =>
      'The preview stopped working. Open it again.';

  @override
  String get adminReasonTooOld =>
      'It waited more than 29 days. Tap Resend to send it now.';

  @override
  String get adminReasonBadConv =>
      'Your computer doesn\'t know this conversation.';

  @override
  String get adminPreviewError =>
      'This preview could not be opened. Close it and open it again.';

  @override
  String get adminMockTab => 'Mocks';

  @override
  String adminMockChangingCount(int n) {
    return 'Being changed $n';
  }

  @override
  String adminMockApprovedCount(int n) {
    return 'Approved $n';
  }

  @override
  String adminMockGroupA11y(String group, int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n mocks',
      one: '1 mock',
    );
    return '$group, $_temp0';
  }

  @override
  String adminMockCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n mocks',
      one: '1 mock',
    );
    return '$_temp0';
  }

  @override
  String adminMockRowState(String state, String date, String mockId) {
    return '$state · $date · $mockId';
  }

  @override
  String get adminMockStateToCheck => 'To check';

  @override
  String get adminMockStateChanging => 'Being changed';

  @override
  String adminMockRowA11y(
    String name,
    String state,
    String date,
    String mockId,
  ) {
    return '$name, $state, $date, $mockId';
  }

  @override
  String get adminMockNewA11y => 'Not opened yet';

  @override
  String get adminMockChangingEmpty => 'Nothing is being changed';

  @override
  String get adminMockFileWaits => 'Waiting for the direct connection';

  @override
  String get adminMockFileGone => 'Not on your computer';

  @override
  String get adminTalkFileWaits =>
      'Waiting for the direct connection. Downloads by itself.';

  @override
  String get adminTalkFileWaitsTap => 'No direct connection';

  @override
  String get adminTalkFileGone =>
      'No longer on your computer. Ask for it again in Talk.';

  @override
  String get adminConnNoDirect => 'No direct connection';

  @override
  String get adminConnWhyNoKey =>
      'This phone has no key for it yet. It gets one by itself.';

  @override
  String get adminConnWhyResting =>
      'The last tries failed. The next one starts within 5 minutes.';

  @override
  String get adminConnWhyName =>
      'The phone cannot find your computer. Check that Tailscale is on.';

  @override
  String get adminConnWhyNoAnswer =>
      'Your computer did not answer in time. Check that Tailscale is on.';

  @override
  String get adminConnWhyRefused =>
      'Your computer did not accept the key. The phone gets a new one by itself.';

  @override
  String adminConnLastTry(String reason, String time) {
    return 'Last try: $reason, $time';
  }

  @override
  String get adminConnTryNoKey => 'no key yet';

  @override
  String get adminConnTryExpired => 'key expired';

  @override
  String get adminConnTryName => 'computer name not found';

  @override
  String get adminConnTryNoAnswer => 'no answer in time';

  @override
  String get adminConnTrySecurity => 'security check failed';

  @override
  String get adminConnTryRefused => 'refused by the computer';

  @override
  String adminMockSheetTitle(String name, String mockId) {
    return '$name · $mockId';
  }

  @override
  String adminMockLabel(String n) {
    return 'Mock-M-$n';
  }

  @override
  String get adminMockOpen => 'Open mock';

  @override
  String adminMockOpenA11y(String mockName) {
    return 'Open $mockName';
  }

  @override
  String get adminMockEmpty => 'No mocks yet';

  @override
  String adminMockToCheckCount(int count) {
    return 'To check $count';
  }

  @override
  String get adminMockToCheckEmpty => 'Nothing to check';

  @override
  String get adminMockApprovedEmpty => 'No approved mocks yet';

  @override
  String adminTalkAboutChip(String mockId, String name, int version) {
    return 'About $name v$version · $mockId';
  }

  @override
  String adminTalkAboutChipNoVersion(String mockId, String name) {
    return 'About $name · $mockId';
  }

  @override
  String adminTalkAboutRemove(String name) {
    return 'Send without $name';
  }

  @override
  String adminTalkAboutLine(String mockId, String name) {
    return 'About $name · $mockId';
  }

  @override
  String get adminMockUpdated => 'Mock updated';

  @override
  String get adminMockUpdateFailed =>
      'Mock not updated. The old version is still here.';

  @override
  String get adminMockTalk => 'Talk';

  @override
  String get adminMockTalkA11y => 'Open the conversation about this mock';

  @override
  String get adminMockApprove => 'Approve';

  @override
  String get adminMockApproved => 'Approved';

  @override
  String get adminMockApproveA11y => 'Approve this version';

  @override
  String get adminMockApprovedA11y => 'This version is approved';

  @override
  String get adminMockApproveNotSent =>
      'Approval not sent. Tap Approve to try again.';

  @override
  String get adminMockUndo => 'Undo';

  @override
  String get adminMockTakeBack => 'Take back approval';

  @override
  String get adminMockTakenBack => 'Taken back';

  @override
  String get adminMockShippingStarted => 'Shipping has started';

  @override
  String get adminMockTakeBackNotSent => 'Not sent. The approval still counts.';

  @override
  String get adminMockTryAgain => 'Try again';

  @override
  String get adminMockMoreA11y => 'More options';

  @override
  String get desktopNoChat => 'Pick a chat to open it here';

  @override
  String get adminPcTitle => 'This PC';

  @override
  String adminPcTime(String time) {
    return 'at $time';
  }

  @override
  String get adminPcProcessor => 'Processor';

  @override
  String get adminPcMemory => 'Memory';

  @override
  String adminPcGraphics(String name) {
    return 'Graphics $name';
  }

  @override
  String get adminPcDisks => 'Disks';

  @override
  String get adminPcNetwork => 'Network';

  @override
  String get adminPcBusy => 'Busy';

  @override
  String get adminPcHeat => 'Heat';

  @override
  String get adminPcUsed => 'Used';

  @override
  String adminPcCardMemory(String used, String total) {
    return 'Memory $used of $total GB';
  }

  @override
  String get adminPcWarm => 'warm';

  @override
  String get adminPcTooHot => 'too hot';

  @override
  String get adminPcNoReading => 'no reading';

  @override
  String adminPcSignal(String n) {
    return 'Signal $n%';
  }

  @override
  String adminPcSpeed(String down, String up) {
    return 'Down $down · up $up Mbps';
  }

  @override
  String get adminPcCable => 'Cable';

  @override
  String get adminPcNoNetwork => 'No network';

  @override
  String get adminPcNotYet => 'Your computer has not sent these numbers yet.';

  @override
  String adminPcA11yTitle(String time) {
    return 'This PC, numbers from $time';
  }

  @override
  String adminPcA11yBusy(String part, String n) {
    return '$part, busy $n%';
  }

  @override
  String adminPcA11yMemory(String n) {
    return 'Memory, $n% used';
  }

  @override
  String adminPcA11yCardMemory(String part, String used, String total) {
    return '$part, memory $used of $total gigabytes';
  }

  @override
  String adminPcA11yHeat(String part, String n, String level) {
    return '$part, $n degrees, $level';
  }

  @override
  String adminPcA11yDisk(String size) {
    return '$size disk';
  }

  @override
  String adminPcA11yNoBusy(String part) {
    return '$part, use: no reading';
  }

  @override
  String adminPcA11yNoHeat(String part) {
    return '$part, temperature: no reading';
  }

  @override
  String adminPcA11yNetwork(String name, String n) {
    return 'Network $name, signal $n%';
  }

  @override
  String adminPcA11ySpeed(String down, String up) {
    return 'Download $down, upload $up megabits per second';
  }

  @override
  String get adminPcLevelNormal => 'normal';

  @override
  String adminPcAmount(String used, String total) {
    return '$used of $total GB';
  }

  @override
  String adminPcA11yAmount(String used, String total) {
    return '$used of $total gigabytes used';
  }

  @override
  String adminPcA11yHeatOnly(String part, String n) {
    return '$part, $n degrees';
  }

  @override
  String adminMockNewer(String n) {
    return 'Version $n is newer.';
  }

  @override
  String adminMockNewerWaits(String n) {
    return 'Version $n is newer. Waiting for the direct connection.';
  }

  @override
  String adminMockNewerExpired(String n) {
    return 'Version $n is newer. It has expired. Ask for it again in Talk.';
  }

  @override
  String adminMockNewerFailed(String n) {
    return 'Version $n is newer. Download failed. Try again on the Mocks page.';
  }

  @override
  String get adminMockOpenNewer => 'Open new version';
}
