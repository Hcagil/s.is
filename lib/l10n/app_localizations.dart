import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_tr.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('tr'),
  ];

  /// Screen-reader label of the clock tick on a message waiting to go out
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get deliverySending;

  /// Screen-reader label of the one-tick state
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get deliverySent;

  /// Screen-reader label of the two-grey-ticks state
  ///
  /// In en, this message translates to:
  /// **'Delivered'**
  String get deliveryDelivered;

  /// Screen-reader label of the two-blue-ticks state
  ///
  /// In en, this message translates to:
  /// **'Read'**
  String get deliveryRead;

  /// Settings row: themes
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearance;

  /// Settings row and page title: text size
  ///
  /// In en, this message translates to:
  /// **'Text size'**
  String get settingsTextSize;

  /// Settings row and page title: language
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// Settings row (not available yet)
  ///
  /// In en, this message translates to:
  /// **'Auto-download'**
  String get settingsAutoDownload;

  /// Theme name
  ///
  /// In en, this message translates to:
  /// **'Violet'**
  String get themeViolet;

  /// Theme name
  ///
  /// In en, this message translates to:
  /// **'Ocean'**
  String get themeOcean;

  /// Theme name
  ///
  /// In en, this message translates to:
  /// **'Forest'**
  String get themeForest;

  /// Theme name
  ///
  /// In en, this message translates to:
  /// **'Sunset'**
  String get themeSunset;

  /// Theme name
  ///
  /// In en, this message translates to:
  /// **'Graphite'**
  String get themeGraphite;

  /// Theme name
  ///
  /// In en, this message translates to:
  /// **'Rose'**
  String get themeRose;

  /// Section label on the Appearance page
  ///
  /// In en, this message translates to:
  /// **'Built-in themes'**
  String get appearanceBuiltIn;

  /// Section label for custom themes (not available yet)
  ///
  /// In en, this message translates to:
  /// **'My themes'**
  String get appearanceMyThemes;

  /// Button to make a custom theme (not available yet)
  ///
  /// In en, this message translates to:
  /// **'New theme'**
  String get appearanceNewTheme;

  /// Hint under the themes
  ///
  /// In en, this message translates to:
  /// **'Themes stay on this phone. There is no export.'**
  String get appearanceNoExport;

  /// Row for the chat wallpaper (not available yet)
  ///
  /// In en, this message translates to:
  /// **'Wallpaper'**
  String get appearanceWallpaper;

  /// Slider label for picture wallpaper (not available yet)
  ///
  /// In en, this message translates to:
  /// **'Dim'**
  String get appearanceDim;

  /// Slider label for picture wallpaper (not available yet)
  ///
  /// In en, this message translates to:
  /// **'Blur'**
  String get appearanceBlur;

  /// Sample incoming message in the live preview
  ///
  /// In en, this message translates to:
  /// **'Is everyone still in for Saturday?'**
  String get previewTheirs;

  /// Sample outgoing message in the live preview
  ///
  /// In en, this message translates to:
  /// **'Great, I\'ll bring the cake'**
  String get previewMine;

  /// Section label
  ///
  /// In en, this message translates to:
  /// **'Chat text size'**
  String get textChatSize;

  /// Section label
  ///
  /// In en, this message translates to:
  /// **'App text size'**
  String get textAppSize;

  /// Sample line for the app text size
  ///
  /// In en, this message translates to:
  /// **'Settings and chat list text'**
  String get textAppSample;

  /// Text size
  ///
  /// In en, this message translates to:
  /// **'Small'**
  String get textSmall;

  /// Text size
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get textMedium;

  /// Text size
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get textLarge;

  /// Language option: follow the phone
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// Subtitle of the System language option
  ///
  /// In en, this message translates to:
  /// **'Follows the phone'**
  String get languageSystemHint;

  /// Language option, written in its own language
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// Language option, written in its own language
  ///
  /// In en, this message translates to:
  /// **'Türkçe'**
  String get languageTurkish;

  /// Long-press card on a chat row: expandable mute row
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get chatMenuMute;

  /// Long-press card: ends a chat's mute
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get chatMenuUnmute;

  /// Long-press card: pin row
  ///
  /// In en, this message translates to:
  /// **'Pin chat'**
  String get chatMenuPin;

  /// Pill revealed by swiping a chat row in the chat list
  ///
  /// In en, this message translates to:
  /// **'Archive'**
  String get chatArchive;

  /// Pill revealed by swiping a chat row on the Archived screen
  ///
  /// In en, this message translates to:
  /// **'Unarchive'**
  String get chatUnarchive;

  /// Row above the chat list (pull down to reveal) and title of the Archived screen
  ///
  /// In en, this message translates to:
  /// **'Archived chats'**
  String get archivedChatsTitle;

  /// Subtitle of the Archived screen: how many chats are archived
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 chat} other{{count} chats}}'**
  String archivedChatsCount(int count);

  /// Note at the top of the Archived screen
  ///
  /// In en, this message translates to:
  /// **'Archived chats stay archived when a new message arrives, with no sound, notification or badge.'**
  String get archivedChatsHint;

  /// Archived screen with nothing in it
  ///
  /// In en, this message translates to:
  /// **'No archived chats'**
  String get archivedChatsEmpty;

  /// Screen-reader label of the bell on a muted chat row
  ///
  /// In en, this message translates to:
  /// **'Muted'**
  String get chatMutedLabel;

  /// Mute length choice
  ///
  /// In en, this message translates to:
  /// **'1 hour'**
  String get muteOneHour;

  /// Mute length choice
  ///
  /// In en, this message translates to:
  /// **'8 hours'**
  String get muteEightHours;

  /// Mute length choice
  ///
  /// In en, this message translates to:
  /// **'1 day'**
  String get muteOneDay;

  /// Mute length choice
  ///
  /// In en, this message translates to:
  /// **'3 days'**
  String get muteThreeDays;

  /// Mute length choice
  ///
  /// In en, this message translates to:
  /// **'1 week'**
  String get muteOneWeek;

  /// Group info: section label
  ///
  /// In en, this message translates to:
  /// **'Group settings'**
  String get groupSettingsTitle;

  /// Group info: greyed setting
  ///
  /// In en, this message translates to:
  /// **'Members can change the group photo'**
  String get groupPickSwitch;

  /// Group info: greyed setting
  ///
  /// In en, this message translates to:
  /// **'Members can add people'**
  String get groupAddSwitch;

  /// Group info: greyed setting
  ///
  /// In en, this message translates to:
  /// **'New members see earlier messages'**
  String get groupHistSwitch;

  /// Group info: greyed setting row
  ///
  /// In en, this message translates to:
  /// **'Who may pin messages'**
  String get groupPinWho;

  /// Notice after the group was deleted by an admin
  ///
  /// In en, this message translates to:
  /// **'Group deleted'**
  String get groupDeletedNotice;

  /// Group info: leave button and confirm button
  ///
  /// In en, this message translates to:
  /// **'Leave group'**
  String get groupLeave;

  /// Leave confirm card title
  ///
  /// In en, this message translates to:
  /// **'Leave group?'**
  String get groupLeaveTitle;

  /// Leave confirm card text
  ///
  /// In en, this message translates to:
  /// **'The group stays for the others. You can be added again.'**
  String get groupLeaveBody;

  /// Leave confirm card cancel
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get groupLeaveCancel;

  /// Crop screen title
  ///
  /// In en, this message translates to:
  /// **'Crop photo'**
  String get cropTitle;

  /// Crop screen confirm button
  ///
  /// In en, this message translates to:
  /// **'Choose'**
  String get cropChoose;

  /// Crop screen preview label
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get cropPreview;

  /// Crop screen preview text
  ///
  /// In en, this message translates to:
  /// **'This is how the photo will look'**
  String get cropPreviewHint;

  /// Crop screen gesture hint
  ///
  /// In en, this message translates to:
  /// **'Pinch to zoom, drag to move'**
  String get cropGestureHint;

  /// Notice after leaving a group
  ///
  /// In en, this message translates to:
  /// **'You left the group'**
  String get groupLeftNotice;

  /// Notice after leaving a group when queued messages were dropped
  ///
  /// In en, this message translates to:
  /// **'You left the group. Messages still waiting to send were not sent.'**
  String get groupLeftUnsentNotice;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get attachPhoto;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get attachVideo;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get attachFile;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'Voice message'**
  String get attachVoice;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get attachLocation;

  /// Title of the share-location page
  ///
  /// In en, this message translates to:
  /// **'Share location'**
  String get locationShareTitle;

  /// Row on the share-location page: send where the phone is now
  ///
  /// In en, this message translates to:
  /// **'Share current location'**
  String get locationShareCurrent;

  /// Small line under the share-current-location row
  ///
  /// In en, this message translates to:
  /// **'Sends where you are now'**
  String get locationShareCurrentSub;

  /// Small line under the share-current-location row once a position is known
  ///
  /// In en, this message translates to:
  /// **'Accurate to about {meters} m'**
  String locationShareAccuracy(int meters);

  /// Row on the share-location page and title of the pick page
  ///
  /// In en, this message translates to:
  /// **'Pick a place'**
  String get locationPickTitle;

  /// Small line under the pick-a-place row
  ///
  /// In en, this message translates to:
  /// **'Move the pin on the map'**
  String get locationPickSub;

  /// Note under the share-location card
  ///
  /// In en, this message translates to:
  /// **'Location permission is asked only when you tap Share'**
  String get locationPermNote;

  /// Hint of the place search field
  ///
  /// In en, this message translates to:
  /// **'Search a place'**
  String get locationSearchHint;

  /// Button on the pick page
  ///
  /// In en, this message translates to:
  /// **'Send this place'**
  String get locationSendThis;

  /// Shown when the location permission is refused
  ///
  /// In en, this message translates to:
  /// **'Location is turned off for SIS. Turn it on in the phone settings, or pick a place on the map.'**
  String get locationDenied;

  /// Shown when no position could be found
  ///
  /// In en, this message translates to:
  /// **'Could not find your position. Check that location is on.'**
  String get locationUnavailable;

  /// Chat list preview of a location message
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get locationPreviewLine;

  /// Title of the confirmation before the maps app opens
  ///
  /// In en, this message translates to:
  /// **'Open in Maps?'**
  String get locationOpenTitle;

  /// Confirm button of the open-in-maps card
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get locationOpen;

  /// Cancel button of the open-in-maps card
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get locationCancel;

  /// Notice when the maps app could not be opened
  ///
  /// In en, this message translates to:
  /// **'No maps app could open this place. Install a maps app and try again.'**
  String get locationOpenFailed;

  /// Shown under the place search when nothing matches
  ///
  /// In en, this message translates to:
  /// **'No places found'**
  String get locationNoResults;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'Contact'**
  String get attachContact;

  /// Attach card tile under the composer
  ///
  /// In en, this message translates to:
  /// **'Poll'**
  String get attachPoll;

  /// Sign-in button, iPhone only
  ///
  /// In en, this message translates to:
  /// **'Sign in with Apple'**
  String get signInWithApple;

  /// Shown on the sign-in screen when Apple gave a hidden email
  ///
  /// In en, this message translates to:
  /// **'SIS needs your real email address. In Apple\'s sign-in choose Share My Email and try again.'**
  String get signInHiddenEmail;

  /// New chat page row
  ///
  /// In en, this message translates to:
  /// **'Find people from your phone contacts'**
  String get findFromContacts;

  /// Share picker caption box
  ///
  /// In en, this message translates to:
  /// **'Add a caption'**
  String get pickerAddCaption;

  /// Picker top row
  ///
  /// In en, this message translates to:
  /// **'New chat'**
  String get pickerNewChat;

  /// Picker section header
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get pickerRecent;

  /// Heading of a What's new card in the SIS chat
  ///
  /// In en, this message translates to:
  /// **'Version {version}'**
  String whatsNewVersion(String version);

  /// Mark above the SIS chat's footer when no update is waiting
  ///
  /// In en, this message translates to:
  /// **'You\'re up to date'**
  String get whatsNewUpToDate;

  /// Mark on the What's new card of the version the member runs
  ///
  /// In en, this message translates to:
  /// **'Installed (your version)'**
  String get whatsNewInstalled;

  /// Long-press card row: reply
  ///
  /// In en, this message translates to:
  /// **'Reply'**
  String get messageActionReply;

  /// Long-press card row: copy the text
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get messageActionCopy;

  /// Long-press card row: forward
  ///
  /// In en, this message translates to:
  /// **'Forward'**
  String get messageActionForward;

  /// Long-press card row: edit an own message
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get messageActionEdit;

  /// Long-press card row: pin
  ///
  /// In en, this message translates to:
  /// **'Pin message'**
  String get messageActionPin;

  /// Long-press card row: unpin
  ///
  /// In en, this message translates to:
  /// **'Unpin message'**
  String get messageActionUnpin;

  /// Long-press card: unpin row
  ///
  /// In en, this message translates to:
  /// **'Unpin chat'**
  String get chatMenuUnpin;

  /// Notice when a sixth chat is pinned
  ///
  /// In en, this message translates to:
  /// **'You can pin up to 5 chats. Unpin one to pin another.'**
  String get chatPinLimit;

  /// Chat line when someone pins a message
  ///
  /// In en, this message translates to:
  /// **'{name} pinned a message'**
  String eventPinned(String name);

  /// Profile row title, opens the security code page
  ///
  /// In en, this message translates to:
  /// **'Encryption'**
  String get encryptionRowTitle;

  /// Profile row subtitle under Encryption
  ///
  /// In en, this message translates to:
  /// **'Messages are end-to-end encrypted. Tap to verify.'**
  String get encryptionRowSubtitle;

  /// Title of the security code page
  ///
  /// In en, this message translates to:
  /// **'Verify security code'**
  String get securityCodeTitle;

  /// Explanation under the security code
  ///
  /// In en, this message translates to:
  /// **'Compare this code with the one on {name}\'s phone, in person or on a call. If they match, tap Matches. Your choice is saved on this phone only.'**
  String securityCodeIntro(String name);

  /// Chat line in a 1:1 when the security code changed
  ///
  /// In en, this message translates to:
  /// **'Your security code with {name} changed. Tap to verify.'**
  String securityCodeChanged(String name);

  /// Chat line in a 1:1 when a verified person's code changed
  ///
  /// In en, this message translates to:
  /// **'Your security code with {name} changed and is no longer verified. Tap to verify.'**
  String securityCodeChangedUnverified(String name);

  /// No description provided for @securityCodeMatches.
  ///
  /// In en, this message translates to:
  /// **'Matches'**
  String get securityCodeMatches;

  /// No description provided for @securityCodeDiffers.
  ///
  /// In en, this message translates to:
  /// **'Doesn\'t match'**
  String get securityCodeDiffers;

  /// No description provided for @securityCodeVerified.
  ///
  /// In en, this message translates to:
  /// **'Verified'**
  String get securityCodeVerified;

  /// No description provided for @securityCodeVerifiedNote.
  ///
  /// In en, this message translates to:
  /// **'Saved on this phone only. {name} is not notified.'**
  String securityCodeVerifiedNote(String name);

  /// No description provided for @securityCodeUnverify.
  ///
  /// In en, this message translates to:
  /// **'Remove verification'**
  String get securityCodeUnverify;

  /// No description provided for @securityCodeMismatchTitle.
  ///
  /// In en, this message translates to:
  /// **'The codes are different'**
  String get securityCodeMismatchTitle;

  /// No description provided for @securityCodeMismatchBody.
  ///
  /// In en, this message translates to:
  /// **'This can happen if {name} got a new phone or reinstalled SIS. It can also mean someone is intercepting your messages. Check with {name} in person or on a call, and do not send anything sensitive until you are sure. Nothing was marked as verified.'**
  String securityCodeMismatchBody(String name);

  /// No description provided for @securityCodeWaits.
  ///
  /// In en, this message translates to:
  /// **'{name} has a new security code, often because of a new phone. Your messages to {name} wait until you check it.'**
  String securityCodeWaits(String name);

  /// No description provided for @securityCodeAccept.
  ///
  /// In en, this message translates to:
  /// **'Send without checking'**
  String get securityCodeAccept;

  /// No description provided for @securityCodeOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get securityCodeOk;

  /// No description provided for @encryptionRowVerified.
  ///
  /// In en, this message translates to:
  /// **'Verified'**
  String get encryptionRowVerified;

  /// No description provided for @securityCodeUnavailable.
  ///
  /// In en, this message translates to:
  /// **'No security code yet. It appears after you and {name} have exchanged messages.'**
  String securityCodeUnavailable(String name);

  /// No description provided for @securityCodeNewPhoneNote.
  ///
  /// In en, this message translates to:
  /// **'If {name} gets a new phone, the code changes and you need to check it again.'**
  String securityCodeNewPhoneNote(String name);

  /// Bar under the chat header
  ///
  /// In en, this message translates to:
  /// **'Pinned message'**
  String get pinnedBarTitle;

  /// Pinned bar text when the message is only a photo
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get pinnedBarPhoto;

  /// Who may pin messages: value
  ///
  /// In en, this message translates to:
  /// **'All members'**
  String get groupPinAll;

  /// Who may pin messages: value
  ///
  /// In en, this message translates to:
  /// **'Admins only'**
  String get groupPinAdmins;

  /// Chat list section header
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get listPinnedHeader;

  /// Chat list section header
  ///
  /// In en, this message translates to:
  /// **'Chats'**
  String get listChatsHeader;

  /// Line above the first unread message when a chat opens (no number)
  ///
  /// In en, this message translates to:
  /// **'Unread messages'**
  String get chatUnreadDivider;

  /// Chat list filter chip: every chat
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get listFilterAll;

  /// Chat list filter chip: group chats only
  ///
  /// In en, this message translates to:
  /// **'Groups'**
  String get listFilterGroups;

  /// Long-press card row: hide on my devices only
  ///
  /// In en, this message translates to:
  /// **'Delete for me'**
  String get messageActionDeleteForMe;

  /// Long-press card row: remove for everyone in the chat
  ///
  /// In en, this message translates to:
  /// **'Delete for everyone'**
  String get messageActionDeleteForEveryone;

  /// Pill above a tapped own message: how many members have read it
  ///
  /// In en, this message translates to:
  /// **'Seen by {count}'**
  String messageSeenBy(int count);

  /// Screen-reader label of the plus button on the reactions bar
  ///
  /// In en, this message translates to:
  /// **'More reactions'**
  String get messageMoreReactions;

  /// Delete confirm card: title
  ///
  /// In en, this message translates to:
  /// **'Delete message?'**
  String get messageDeleteTitle;

  /// Delete confirm card: body for Delete for me
  ///
  /// In en, this message translates to:
  /// **'It is hidden for you only.'**
  String get messageDeleteForMeBody;

  /// Delete confirm card: body for Delete for everyone
  ///
  /// In en, this message translates to:
  /// **'It is removed for everyone in this chat.'**
  String get messageDeleteForEveryoneBody;

  /// Delete confirm card: cancel
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get messageDeleteCancel;

  /// Retry button after something failed to load
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get commonTryAgain;

  /// Name shown for a member who has no display name
  ///
  /// In en, this message translates to:
  /// **'Member'**
  String get commonMember;

  /// Name shown when a person in an event line is unknown
  ///
  /// In en, this message translates to:
  /// **'Someone'**
  String get commonSomeone;

  /// Settings title or tooltip
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get commonSettings;

  /// Notifications title
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get commonNotifications;

  /// Sound label
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get commonSound;

  /// Vibration label
  ///
  /// In en, this message translates to:
  /// **'Vibration'**
  String get commonVibration;

  /// Section header above the list of people the member already knows
  ///
  /// In en, this message translates to:
  /// **'Your contacts'**
  String get commonYourPeople;

  /// Empty result of a people search
  ///
  /// In en, this message translates to:
  /// **'Nobody found'**
  String get commonNobodyFound;

  /// Button and page title to start a group
  ///
  /// In en, this message translates to:
  /// **'New group'**
  String get commonNewGroup;

  /// Message label or text field hint
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get commonMessage;

  /// Photo gallery button
  ///
  /// In en, this message translates to:
  /// **'Gallery'**
  String get commonGallery;

  /// Add people to a group
  ///
  /// In en, this message translates to:
  /// **'Add members'**
  String get commonAddMembers;

  /// Save button
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// Continue button
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get commonContinue;

  /// Settings row and page title for privacy
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get settingsPrivacy;

  /// Settings row and page title for the account
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get settingsAccount;

  /// Settings row and page title for the About page
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get settingsAbout;

  /// Title of the profile settings page
  ///
  /// In en, this message translates to:
  /// **'Profile'**
  String get settingsProfile;

  /// Notice after the profile was saved
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get settingsSaved;

  /// Notice after the profile picture was removed
  ///
  /// In en, this message translates to:
  /// **'Profile photo removed'**
  String get settingsPictureRemoved;

  /// Notice after the profile picture was changed
  ///
  /// In en, this message translates to:
  /// **'Profile photo updated'**
  String get settingsPictureUpdated;

  /// Privacy switch for the online status
  ///
  /// In en, this message translates to:
  /// **'Show when I am online'**
  String get settingsShowOnline;

  /// Privacy switch for the typing indicator
  ///
  /// In en, this message translates to:
  /// **'Show when I am typing'**
  String get settingsShowTyping;

  /// Privacy switch for last seen
  ///
  /// In en, this message translates to:
  /// **'Show my last seen'**
  String get settingsShowLastSeen;

  /// Explains the last seen switch
  ///
  /// In en, this message translates to:
  /// **'While this is off, you can\'t see anyone else\'s either.'**
  String get settingsShowLastSeenHint;

  /// Privacy switch for read receipts
  ///
  /// In en, this message translates to:
  /// **'Show when I have read messages'**
  String get settingsShowRead;

  /// Explains the read receipts switch
  ///
  /// In en, this message translates to:
  /// **'While this is off, you can\'t see when others read yours.'**
  String get settingsShowReadHint;

  /// Calm notice: a privacy switch is off here, not yet for others
  ///
  /// In en, this message translates to:
  /// **'It\'s off on this phone, and SIS keeps trying to turn it off for others too.'**
  String get settingsSwitchOffNotSent;

  /// Error: a privacy switch turned off could not be stored on the phone
  ///
  /// In en, this message translates to:
  /// **'This setting couldn\'t be saved on this phone. Check later that it\'s still off.'**
  String get shareOffNotKept;

  /// Error: the server refused to turn a privacy switch off
  ///
  /// In en, this message translates to:
  /// **'\"{setting}\" couldn\'t be turned off, so others can see it. Try again.'**
  String settingsSwitchOffRefused(String setting);

  /// Heading above the profile picture audience options
  ///
  /// In en, this message translates to:
  /// **'Who can see my profile photo'**
  String get settingsAvatarVisibility;

  /// Profile picture audience: everyone
  ///
  /// In en, this message translates to:
  /// **'Everyone'**
  String get settingsAvatarEveryone;

  /// Explains the everyone option
  ///
  /// In en, this message translates to:
  /// **'Anyone who can see your profile'**
  String get settingsAvatarEveryoneHint;

  /// Profile picture audience: saved contacts
  ///
  /// In en, this message translates to:
  /// **'My contacts'**
  String get settingsAvatarContacts;

  /// Explains the contacts option
  ///
  /// In en, this message translates to:
  /// **'Only people you have saved'**
  String get settingsAvatarContactsHint;

  /// Profile picture audience: nobody
  ///
  /// In en, this message translates to:
  /// **'Nobody'**
  String get settingsAvatarNobody;

  /// Explains the nobody option
  ///
  /// In en, this message translates to:
  /// **'Only you. Others see your initials.'**
  String get settingsAvatarNobodyHint;

  /// Label above the signed-in email
  ///
  /// In en, this message translates to:
  /// **'Signed in as'**
  String get settingsSignedInAs;

  /// Shown when the email is not known
  ///
  /// In en, this message translates to:
  /// **'Unknown account'**
  String get settingsUnknownAccount;

  /// Sign out button
  ///
  /// In en, this message translates to:
  /// **'Sign out'**
  String get settingsSignOut;

  /// Installed app version on the About page
  ///
  /// In en, this message translates to:
  /// **'Version {name}'**
  String settingsVersion(String name);

  /// Short app tagline on the sign-in and About pages
  ///
  /// In en, this message translates to:
  /// **'Stay in sync'**
  String get appTagline;

  /// Row that opens the licences page
  ///
  /// In en, this message translates to:
  /// **'Open-source licenses'**
  String get settingsLicences;

  /// Subtitle of the master notifications switch
  ///
  /// In en, this message translates to:
  /// **'New messages when the app is closed'**
  String get notifSwitchHint;

  /// Header above the notification preview options
  ///
  /// In en, this message translates to:
  /// **'On the lock screen'**
  String get notifLockScreen;

  /// Preview option: sender and text shown
  ///
  /// In en, this message translates to:
  /// **'Name and message'**
  String get notifPreviewFull;

  /// Preview option: only the sender shown
  ///
  /// In en, this message translates to:
  /// **'Sender only'**
  String get notifPreviewSender;

  /// Preview option: nothing shown
  ///
  /// In en, this message translates to:
  /// **'No details'**
  String get notifPreviewNone;

  /// Sample notification text under the name-and-message option
  ///
  /// In en, this message translates to:
  /// **'Ayşe: See you at 8'**
  String get notifSampleFull;

  /// Sample notification text under the sender-only option
  ///
  /// In en, this message translates to:
  /// **'Ayşe: New message'**
  String get notifSampleSender;

  /// Sample notification text under the no-details option
  ///
  /// In en, this message translates to:
  /// **'SIS: New message'**
  String get notifSampleNone;

  /// Empty state of the muted list
  ///
  /// In en, this message translates to:
  /// **'Nothing is muted'**
  String get notifNothingMuted;

  /// Name of a muted chat that is no longer in the list
  ///
  /// In en, this message translates to:
  /// **'A chat'**
  String get notifAChat;

  /// Title of the mute row on a chat or person page
  ///
  /// In en, this message translates to:
  /// **'Mute notifications'**
  String get notifMuteTitle;

  /// A mute with no end
  ///
  /// In en, this message translates to:
  /// **'Always'**
  String get muteAlways;

  /// Mute ends later today
  ///
  /// In en, this message translates to:
  /// **'Until {time}'**
  String muteUntilToday(String time);

  /// Mute ends tomorrow
  ///
  /// In en, this message translates to:
  /// **'Until tomorrow {time}'**
  String muteUntilTomorrow(String time);

  /// Mute ends on a later day
  ///
  /// In en, this message translates to:
  /// **'Until {date} {time}'**
  String muteUntilDate(DateTime date, String time);

  /// Header of the alert defaults section
  ///
  /// In en, this message translates to:
  /// **'Sound and vibration'**
  String get alertSoundAndVibration;

  /// Subtitle of the sound switch
  ///
  /// In en, this message translates to:
  /// **'Play a sound for new messages'**
  String get alertSoundHint;

  /// Row that picks the notification tone
  ///
  /// In en, this message translates to:
  /// **'Tone'**
  String get alertTone;

  /// Tone name when none was picked
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get alertToneDefault;

  /// Subtitle of the vibration switch
  ///
  /// In en, this message translates to:
  /// **'Vibrate for new messages'**
  String get alertVibrationHint;

  /// Per-chat alert choice: follow the defaults
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get alertChoiceDefault;

  /// Per-chat alert choice: on
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get alertChoiceOn;

  /// Per-chat alert choice: off
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get alertChoiceOff;

  /// Headline of the notification permission explainer
  ///
  /// In en, this message translates to:
  /// **'SIS will tell you about new messages'**
  String get notifExplainerTitle;

  /// Name shown for the signed-in member in their own messages and quotes
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get commonYou;

  /// Fallback title of a group, or the subtitle of a group in a list
  ///
  /// In en, this message translates to:
  /// **'Group'**
  String get commonGroup;

  /// Send button
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get commonSend;

  /// Remove button or tooltip
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get commonRemove;

  /// Skip button
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get commonSkip;

  /// Hint of the search field above a list of people
  ///
  /// In en, this message translates to:
  /// **'Search contacts'**
  String get commonSearchPeople;

  /// Label on a forwarded message and notice after forwarding
  ///
  /// In en, this message translates to:
  /// **'Forwarded'**
  String get commonForwarded;

  /// Shown where a picture could not be loaded
  ///
  /// In en, this message translates to:
  /// **'Image unavailable'**
  String get commonImageUnavailable;

  /// Notice when more than 10 photos were picked
  ///
  /// In en, this message translates to:
  /// **'Only the first 10 photos were sent.'**
  String get composerPhotoLimit;

  /// Footer of the read-only SIS chat
  ///
  /// In en, this message translates to:
  /// **'Only SIS can post here'**
  String get composerReadOnlySystem;

  /// Footer of a group the member has left or was removed from
  ///
  /// In en, this message translates to:
  /// **'You\'re no longer in this group'**
  String get composerLeftGroup;

  /// Tooltip of the photo button in the composer
  ///
  /// In en, this message translates to:
  /// **'Send a photo'**
  String get composerSendPhoto;

  /// Title of the reply bar above the composer
  ///
  /// In en, this message translates to:
  /// **'Replying to {name}'**
  String composerReplyingTo(String name);

  /// Tooltip of the close button on the reply bar
  ///
  /// In en, this message translates to:
  /// **'Cancel reply'**
  String get composerCancelReply;

  /// Tooltip of the X on the link preview strip above the composer: the link goes without a card
  ///
  /// In en, this message translates to:
  /// **'Send as a plain link'**
  String get composerLinkRemove;

  /// Screen-reader label of a link card in a message
  ///
  /// In en, this message translates to:
  /// **'Open link'**
  String get linkCardOpen;

  /// Title of the edit bar above the composer
  ///
  /// In en, this message translates to:
  /// **'Editing message'**
  String get composerEditing;

  /// Tooltip of the close button on the edit bar
  ///
  /// In en, this message translates to:
  /// **'Cancel edit'**
  String get composerCancelEdit;

  /// Quoted message that can no longer be found
  ///
  /// In en, this message translates to:
  /// **'Original message'**
  String get quoteOriginal;

  /// Placeholder for a deleted message, in a quote and in the chat
  ///
  /// In en, this message translates to:
  /// **'This message was deleted'**
  String get quoteDeleted;

  /// Notification: a photo without a caption. The notice texts are the words the server uses for an ordinary message (push_targets_for_message); the iPhone says the same from rust/src/notice.rs
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get noticePhoto;

  /// Notification: a video without a caption
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get noticeVideo;

  /// Notification: a voice note
  ///
  /// In en, this message translates to:
  /// **'Voice message'**
  String get noticeVoice;

  /// Notification: a document
  ///
  /// In en, this message translates to:
  /// **'File: {name}'**
  String noticeFile(String name);

  /// Notification: a shared place
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get noticePlace;

  /// Notification: a shared contact
  ///
  /// In en, this message translates to:
  /// **'Contact: {name}'**
  String noticeContact(String name);

  /// Notification: a sticker
  ///
  /// In en, this message translates to:
  /// **'Sticker'**
  String get noticeSticker;

  /// Notification: a sticker album card
  ///
  /// In en, this message translates to:
  /// **'Sticker album'**
  String get noticeAlbum;

  /// Notification: a poll
  ///
  /// In en, this message translates to:
  /// **'Poll: {question}'**
  String noticePoll(String question);

  /// A quoted message that is only a photo
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get quotePhoto;

  /// A quoted photo album
  ///
  /// In en, this message translates to:
  /// **'{count} photos'**
  String quotePhotos(int count);

  /// Photo viewer menu, a photo of an album: delete it for everyone (the album's other photos stay)
  ///
  /// In en, this message translates to:
  /// **'Delete this photo'**
  String get messageActionDeletePhoto;

  /// Preview line of a conversation with no messages
  ///
  /// In en, this message translates to:
  /// **'No messages yet'**
  String get listNoMessages;

  /// Preview line when the member wrote the last message
  ///
  /// In en, this message translates to:
  /// **'You: {message}'**
  String listYouPrefix(String message);

  /// Empty state of the conversation list
  ///
  /// In en, this message translates to:
  /// **'No conversations yet.\nStart one with New chat.'**
  String get listEmpty;

  /// Hint of the search field on the conversation list
  ///
  /// In en, this message translates to:
  /// **'Search messages'**
  String get listSearchHint;

  /// No result for a message search
  ///
  /// In en, this message translates to:
  /// **'No messages found'**
  String get listNoResults;

  /// Fallback title of a conversation without a name
  ///
  /// In en, this message translates to:
  /// **'Conversation'**
  String get listConversation;

  /// Header status while the other person types
  ///
  /// In en, this message translates to:
  /// **'typing…'**
  String get statusTyping;

  /// Group header status while several people type
  ///
  /// In en, this message translates to:
  /// **'{count} people are typing…'**
  String statusPeopleTyping(int count);

  /// Group header status while one person types
  ///
  /// In en, this message translates to:
  /// **'{name} is typing…'**
  String statusWhoTyping(String name);

  /// Header status of a person who is online
  ///
  /// In en, this message translates to:
  /// **'online'**
  String get statusOnline;

  /// Last seen less than a minute ago
  ///
  /// In en, this message translates to:
  /// **'last seen just now'**
  String get lastSeenJustNow;

  /// Last seen within the hour
  ///
  /// In en, this message translates to:
  /// **'last seen {minutes} min ago'**
  String lastSeenMinutes(int minutes);

  /// Last seen earlier today
  ///
  /// In en, this message translates to:
  /// **'last seen today at {time}'**
  String lastSeenToday(String time);

  /// Last seen yesterday
  ///
  /// In en, this message translates to:
  /// **'last seen yesterday at {time}'**
  String lastSeenYesterday(String time);

  /// Day chip above the first message of today
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get dayChipToday;

  /// Day line above the first message of yesterday, and the time of a conversation whose last message was yesterday, in the Admin Talk panel
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get dayChipYesterday;

  /// Read time, yesterday
  ///
  /// In en, this message translates to:
  /// **'yesterday at {time}'**
  String seenYesterdayAt(String time);

  /// Read time on an older day
  ///
  /// In en, this message translates to:
  /// **'{date} at {time}'**
  String seenDateAt(String date, String time);

  /// Last seen on an older date
  ///
  /// In en, this message translates to:
  /// **'last seen {date}'**
  String lastSeenDate(String date);

  /// Empty state of a conversation
  ///
  /// In en, this message translates to:
  /// **'No messages yet. Say hello.'**
  String get messageEmpty;

  /// Notice after adding members
  ///
  /// In en, this message translates to:
  /// **'Added to the group'**
  String get addMembersDone;

  /// Empty state of the add members page
  ///
  /// In en, this message translates to:
  /// **'Nobody left to add'**
  String get addMembersNoneTitle;

  /// Explains the empty state of the add members page
  ///
  /// In en, this message translates to:
  /// **'Everyone in your contacts is already in this group.'**
  String get addMembersNoneBody;

  /// Switch on the add members page
  ///
  /// In en, this message translates to:
  /// **'Show earlier messages'**
  String get addMembersOldTitle;

  /// Explains the old messages switch
  ///
  /// In en, this message translates to:
  /// **'New members see earlier messages'**
  String get addMembersOldHint;

  /// Note on the add members page for a non-admin: the group switch decides about history
  ///
  /// In en, this message translates to:
  /// **'Group admins decide whether new members see earlier messages'**
  String get addMembersAdminDecides;

  /// Label of the add button while it works
  ///
  /// In en, this message translates to:
  /// **'Adding…'**
  String get addMembersAdding;

  /// Add button on the add members page
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get addMembersAdd;

  /// Add button with the number of chosen people
  ///
  /// In en, this message translates to:
  /// **'Add ({count})'**
  String addMembersAddCount(int count);

  /// Notice after saving a person as a contact
  ///
  /// In en, this message translates to:
  /// **'Added to contacts'**
  String get contactAdded;

  /// Notice after removing a contact
  ///
  /// In en, this message translates to:
  /// **'Removed from contacts'**
  String get contactRemoved;

  /// Button that saves a person as a contact
  ///
  /// In en, this message translates to:
  /// **'Add to contacts'**
  String get contactAdd;

  /// Button that removes a contact
  ///
  /// In en, this message translates to:
  /// **'Remove from contacts'**
  String get contactRemove;

  /// Hint of the tag search on the new chat page
  ///
  /// In en, this message translates to:
  /// **'Find by exact tag'**
  String get newChatTagHint;

  /// No person found for the tag
  ///
  /// In en, this message translates to:
  /// **'Nobody has that tag'**
  String get newChatNoTag;

  /// Header above the person found by tag
  ///
  /// In en, this message translates to:
  /// **'Found'**
  String get newChatFound;

  /// Button that opens a chat with the person found
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get newChatChat;

  /// Empty state of the new chat page
  ///
  /// In en, this message translates to:
  /// **'Nobody yet — find someone by their tag'**
  String get newChatEmpty;

  /// Notice after forwarding to several chats
  ///
  /// In en, this message translates to:
  /// **'Forwarded to {count} chats'**
  String forwardDoneMany(int count);

  /// Title of the forward page
  ///
  /// In en, this message translates to:
  /// **'Forward to'**
  String get forwardTitle;

  /// Hint of the search field on the forward page
  ///
  /// In en, this message translates to:
  /// **'Search chats and contacts'**
  String get forwardSearch;

  /// Label before the preview of the message being forwarded
  ///
  /// In en, this message translates to:
  /// **'Forwarding: '**
  String get forwardPrefix;

  /// Header above people on the forward page
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get forwardPeople;

  /// No result on the forward page
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get forwardNothing;

  /// Send button with the number of chosen chats
  ///
  /// In en, this message translates to:
  /// **'Send ({count})'**
  String forwardSendCount(int count);

  /// Title of the page that opens when another app shares into SIS
  ///
  /// In en, this message translates to:
  /// **'Share to'**
  String get shareTitle;

  /// Strip above the chat list: how many photos are being shared
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo to share} other{{count} photos to share}}'**
  String sharePhotos(int count);

  /// Strip above the chat list: how many videos are being shared
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 video to share} other{{count} videos to share}}'**
  String shareVideos(int count);

  /// Strip above the chat list: photos and videos together
  ///
  /// In en, this message translates to:
  /// **'{count} items to share'**
  String shareItems(int count);

  /// Notice while a share is being sent
  ///
  /// In en, this message translates to:
  /// **'Sending…'**
  String get shareSending;

  /// Notice after a share was handed to the chats
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Sent to 1 chat} other{Sent to {count} chats}}'**
  String shareDone(int count);

  /// Notice when shared photos could not be read
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo could not be read and was not sent.} other{{count} photos could not be read and were not sent.}}'**
  String shareUnreadable(int count);

  /// Notice: nothing shared by another app could be taken
  ///
  /// In en, this message translates to:
  /// **'Could not share'**
  String get shareFailed;

  /// Notice: another app shared more than 10 files
  ///
  /// In en, this message translates to:
  /// **'Only the first 10 were added'**
  String get shareFirstTen;

  /// Notice: some shared files could not be taken
  ///
  /// In en, this message translates to:
  /// **'Some were not added'**
  String get shareSomeFailed;

  /// Picture menu: use the camera
  ///
  /// In en, this message translates to:
  /// **'Take photo'**
  String get avatarTakePhoto;

  /// Picture menu: pick from the gallery
  ///
  /// In en, this message translates to:
  /// **'Choose from gallery'**
  String get avatarChoose;

  /// Picture menu: remove the picture
  ///
  /// In en, this message translates to:
  /// **'Remove photo'**
  String get avatarRemove;

  /// Notice when the camera fails
  ///
  /// In en, this message translates to:
  /// **'The camera could not take a photo.'**
  String get cameraFailed;

  /// Label of the group name field
  ///
  /// In en, this message translates to:
  /// **'Group name'**
  String get newGroupName;

  /// Empty state of the new group page
  ///
  /// In en, this message translates to:
  /// **'Nobody else has signed in yet'**
  String get newGroupNobody;

  /// Button that creates the group
  ///
  /// In en, this message translates to:
  /// **'Create group'**
  String get newGroupCreate;

  /// Notice after removing a member
  ///
  /// In en, this message translates to:
  /// **'{name} removed'**
  String membersRemoved(String name);

  /// Notice after making a member admin
  ///
  /// In en, this message translates to:
  /// **'{name} is now an admin'**
  String membersNowAdmin(String name);

  /// Notice after removing admin rights
  ///
  /// In en, this message translates to:
  /// **'{name} is no longer an admin'**
  String membersNoLongerAdmin(String name);

  /// Empty state of the members tab
  ///
  /// In en, this message translates to:
  /// **'No members'**
  String get membersEmpty;

  /// The signed-in member's own row in the members tab
  ///
  /// In en, this message translates to:
  /// **'{name} (you)'**
  String membersYou(String name);

  /// Badge of an admin
  ///
  /// In en, this message translates to:
  /// **'Admin'**
  String get membersAdmin;

  /// Menu action
  ///
  /// In en, this message translates to:
  /// **'Dismiss admin'**
  String get membersRemoveAdmin;

  /// Menu action
  ///
  /// In en, this message translates to:
  /// **'Promote to admin'**
  String get membersMakeAdmin;

  /// Badge of a member who left
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get membersLeft;

  /// Badge of a member who was removed
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get membersRemovedBadge;

  /// Placeholder of a message an admin deleted
  ///
  /// In en, this message translates to:
  /// **'Deleted by an admin'**
  String get bubbleDeletedByAdmin;

  /// Shown in place of a message that this phone cannot open (bubble and chat-list preview)
  ///
  /// In en, this message translates to:
  /// **'This message could not be opened. Ask the sender to send it again.'**
  String get chatLockedMessage;

  /// Shown in place of a locked message this phone is still opening (bubble and chat-list preview)
  ///
  /// In en, this message translates to:
  /// **'Opening message…'**
  String get chatOpeningMessage;

  /// Chat list preview of a file message
  ///
  /// In en, this message translates to:
  /// **'File: {name}'**
  String filePreviewLine(String name);

  /// Mark on an edited message
  ///
  /// In en, this message translates to:
  /// **'edited {time}'**
  String bubbleEdited(String time);

  /// Empty state of the links tab
  ///
  /// In en, this message translates to:
  /// **'No links shared yet'**
  String get linksEmpty;

  /// Notice when a link cannot be opened
  ///
  /// In en, this message translates to:
  /// **'Could not open {host}'**
  String linkOpenFailed(String host);

  /// Empty state of the media tab
  ///
  /// In en, this message translates to:
  /// **'No media shared yet'**
  String get mediaEmpty;

  /// Group event line
  ///
  /// In en, this message translates to:
  /// **'{name} left'**
  String eventLeft(String name);

  /// Group event line
  ///
  /// In en, this message translates to:
  /// **'{name} was removed'**
  String eventRemoved(String name);

  /// Group event line
  ///
  /// In en, this message translates to:
  /// **'{name} changed the group photo'**
  String eventPictureChanged(String name);

  /// Group event line
  ///
  /// In en, this message translates to:
  /// **'{name} was added'**
  String eventAdded(String name);

  /// Tooltip on the photo preview
  ///
  /// In en, this message translates to:
  /// **'Remove this photo'**
  String get previewRemovePhoto;

  /// Subtitle on the SIS chat page
  ///
  /// In en, this message translates to:
  /// **'What\'s new in the app'**
  String get systemChatSubtitle;

  /// Position in the photo viewer
  ///
  /// In en, this message translates to:
  /// **'{index} of {total}'**
  String viewerCounter(int index, int total);

  /// Tooltip of the photo viewer menu button
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get viewerMore;

  /// Hint of the in-chat search field
  ///
  /// In en, this message translates to:
  /// **'Search in this chat'**
  String get searchInChat;

  /// No result in the in-chat search
  ///
  /// In en, this message translates to:
  /// **'No results'**
  String get searchNoResults;

  /// Notice after copying a message
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get messageCopied;

  /// Notice when a picked photo cannot be opened
  ///
  /// In en, this message translates to:
  /// **'That photo could not be opened.'**
  String get photoOpenFailed;

  /// Notice when a photo cannot be cropped
  ///
  /// In en, this message translates to:
  /// **'That photo could not be used.'**
  String get cropUnusable;

  /// Screen-reader label of the area that closes a menu
  ///
  /// In en, this message translates to:
  /// **'Close menu'**
  String get menuClose;

  /// Notice
  ///
  /// In en, this message translates to:
  /// **'Group photo removed'**
  String get groupPictureRemoved;

  /// Notice
  ///
  /// In en, this message translates to:
  /// **'Group photo updated'**
  String get groupPictureUpdated;

  /// Member count under the group name
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 member} other{{count} members}}'**
  String groupMemberCount(int count);

  /// Tab of the group page
  ///
  /// In en, this message translates to:
  /// **'Members'**
  String get groupTabMembers;

  /// Tab of the group page
  ///
  /// In en, this message translates to:
  /// **'Media'**
  String get groupTabMedia;

  /// Tab of the group page
  ///
  /// In en, this message translates to:
  /// **'Links'**
  String get groupTabLinks;

  /// Notice in the attach sheet
  ///
  /// In en, this message translates to:
  /// **'Could not load more photos.'**
  String get attachLoadMoreFailed;

  /// Talk gallery: where the send goes
  ///
  /// In en, this message translates to:
  /// **'To: {name}'**
  String adminSendTo(String name);

  /// Talk gallery: the send starts a conversation
  ///
  /// In en, this message translates to:
  /// **'To a new conversation'**
  String get adminSendToNew;

  /// Notice when the photo limit is reached
  ///
  /// In en, this message translates to:
  /// **'You can send up to {count} photos at once.'**
  String attachLimit(int count);

  /// Notice
  ///
  /// In en, this message translates to:
  /// **'Those photos could not be opened.'**
  String get attachOpenFailedMany;

  /// Notice
  ///
  /// In en, this message translates to:
  /// **'Some photos could not be opened.'**
  String get attachOpenFailedSome;

  /// Notice
  ///
  /// In en, this message translates to:
  /// **'This item could not be opened. Pick another one.'**
  String get attachOpenFailed;

  /// Header of the photo grid
  ///
  /// In en, this message translates to:
  /// **'Recent photos'**
  String get attachRecentPhotos;

  /// Button that widens the photo access
  ///
  /// In en, this message translates to:
  /// **'Allow more'**
  String get attachAllowMore;

  /// Empty photo grid
  ///
  /// In en, this message translates to:
  /// **'No photos yet'**
  String get attachNoPhotos;

  /// Send button of the attach sheet
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Send 1 photo} other{Send {count} photos}}'**
  String attachSendPhotos(int count);

  /// Screen-reader label of the tick circle on a photo that is not selected
  ///
  /// In en, this message translates to:
  /// **'Select photo'**
  String get attachTickSelect;

  /// Screen-reader label of the tick circle on a selected photo
  ///
  /// In en, this message translates to:
  /// **'Selected'**
  String get attachTickSelected;

  /// Title of the photo permission prompt
  ///
  /// In en, this message translates to:
  /// **'Send photos faster'**
  String get attachFasterTitle;

  /// Explains the photo permission prompt
  ///
  /// In en, this message translates to:
  /// **'Allow access so your gallery loads right here. Nothing is uploaded until you send it.'**
  String get attachFasterBody;

  /// Button when the permission was denied for good
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get attachOpenSettings;

  /// Button that asks for photo access
  ///
  /// In en, this message translates to:
  /// **'Allow photos'**
  String get attachAllowPhotos;

  /// Button that dismisses the prompt
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get attachNotNow;

  /// Camera tile in the attach sheet
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get attachCamera;

  /// Title of the first-run screen
  ///
  /// In en, this message translates to:
  /// **'Welcome'**
  String get onboardingWelcome;

  /// Heading of the first-run screen
  ///
  /// In en, this message translates to:
  /// **'How should others see you?'**
  String get onboardingHeading;

  /// Explains that name and tag can be changed later
  ///
  /// In en, this message translates to:
  /// **'You can change both later in Settings.'**
  String get onboardingHint;

  /// Tag field status while checking
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get tagChecking;

  /// Tag field status
  ///
  /// In en, this message translates to:
  /// **'@{tag} is available'**
  String tagFree(String tag);

  /// Tag field status
  ///
  /// In en, this message translates to:
  /// **'@{tag} is taken'**
  String tagTaken(String tag);

  /// Tag field status
  ///
  /// In en, this message translates to:
  /// **'Could not check availability'**
  String get tagUnknown;

  /// Label of the display name field
  ///
  /// In en, this message translates to:
  /// **'Display name'**
  String get profileDisplayName;

  /// Helper under the display name field
  ///
  /// In en, this message translates to:
  /// **'Others see this name. Two people can have the same name.'**
  String get profileDisplayNameHint;

  /// Label of the tag field
  ///
  /// In en, this message translates to:
  /// **'Tag'**
  String get profileTag;

  /// Helper under the tag field
  ///
  /// In en, this message translates to:
  /// **'Nobody else can have this tag. Use 3 to 20 letters, digits or _.'**
  String get profileTagHint;

  /// Sign-in screen description
  ///
  /// In en, this message translates to:
  /// **'Messaging for the people you know.'**
  String get signInBody;

  /// Google sign-in button
  ///
  /// In en, this message translates to:
  /// **'Continue with Google'**
  String get signInGoogle;

  /// Sign-in screen footnote
  ///
  /// In en, this message translates to:
  /// **'Only invited accounts can sign in.'**
  String get signInInvitedOnly;

  /// Title of the screen for an account that is not approved
  ///
  /// In en, this message translates to:
  /// **'Access denied'**
  String get statusDeniedTitle;

  /// Body of the access denied screen
  ///
  /// In en, this message translates to:
  /// **'This Google account can\'t use SIS yet. Ask the person who invited you to add this email, or sign out and use another Google account.'**
  String get statusDeniedBody;

  /// Title of the screen shown on a phone that another phone replaced
  ///
  /// In en, this message translates to:
  /// **'You signed in on another phone'**
  String get replacedTitle;

  /// Body of the replaced-phone screen
  ///
  /// In en, this message translates to:
  /// **'SIS works on one phone at a time. Sign in again to use it here; the other phone will be signed out.'**
  String get replacedBody;

  /// Button on the replaced-phone screen
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get replacedSignIn;

  /// Title of the screen shown to a user who was removed from the allowed list
  ///
  /// In en, this message translates to:
  /// **'You no longer have access to SIS'**
  String get removedTitle;

  /// Body of the removed-from-allowed-list screen
  ///
  /// In en, this message translates to:
  /// **'Ask the person who invited you if you think this is a mistake.'**
  String get removedBody;

  /// Line on the replaced-phone screen: how many unsent messages were deleted
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 unsent message was deleted from this phone.} other{{count} unsent messages were deleted from this phone.}}'**
  String replacedUnsentDeleted(int count);

  /// Title of the connection error screen
  ///
  /// In en, this message translates to:
  /// **'Could not connect'**
  String get statusConnectTitle;

  /// Title of the start-up error screen
  ///
  /// In en, this message translates to:
  /// **'Could not start SIS'**
  String get statusStartTitle;

  /// Body of the start-up error screen
  ///
  /// In en, this message translates to:
  /// **'Restart the app. If it keeps failing, please try again later.\n\n{reason}'**
  String statusStartBody(String reason);

  /// Update banner
  ///
  /// In en, this message translates to:
  /// **'Update available'**
  String get updateAvailable;

  /// Update banner: dismiss
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get updateLater;

  /// Update banner: start the download
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get updateAction;

  /// Update banner while downloading
  ///
  /// In en, this message translates to:
  /// **'Downloading update…'**
  String get updateDownloading;

  /// Update banner when the download is done
  ///
  /// In en, this message translates to:
  /// **'Ready to install'**
  String get updateReady;

  /// Update banner: install and restart
  ///
  /// In en, this message translates to:
  /// **'Restart'**
  String get updateRestart;

  /// Title of the blocking update screen
  ///
  /// In en, this message translates to:
  /// **'Update required'**
  String get updateRequiredTitle;

  /// Body of the blocking update screen
  ///
  /// In en, this message translates to:
  /// **'Update SIS to keep using it. This version is no longer supported.'**
  String get updateRequiredBody;

  /// Button on the blocking update screen
  ///
  /// In en, this message translates to:
  /// **'Update now'**
  String get updateNow;

  /// Notice when Update now cannot open TestFlight on iPhone
  ///
  /// In en, this message translates to:
  /// **'Could not open TestFlight. Open the TestFlight app and tap Update.'**
  String get updateTestFlightOpenFailed;

  /// Error: notice when Update now cannot open Google Play on Android
  ///
  /// In en, this message translates to:
  /// **'Could not open Google Play. To update SIS, tap your profile icon in Google Play.'**
  String get updatePlayOpenFailed;

  /// Hint under Update now on the iPhone update card
  ///
  /// In en, this message translates to:
  /// **'The TestFlight app opens. Tap Update next to SIS.'**
  String get updateTestFlightHint;

  /// Number of licences of a package
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 license} other{{count} licenses}}'**
  String licencesCount(int count);

  /// Fallback title for a chat whose name is not known yet
  ///
  /// In en, this message translates to:
  /// **'Conversation'**
  String get commonConversation;

  /// Reason shown on the start-up error screen when start-up itself failed
  ///
  /// In en, this message translates to:
  /// **'SIS could not start. Try again.'**
  String get statusStartBootstrap;

  /// Menu card row on a custom theme
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get appearanceRename;

  /// Menu card row on a theme
  ///
  /// In en, this message translates to:
  /// **'Duplicate'**
  String get appearanceDuplicate;

  /// Menu card row on a custom theme
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get appearanceDelete;

  /// Cancel button of the rename card
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get appearanceCancel;

  /// Title of the rename card
  ///
  /// In en, this message translates to:
  /// **'Rename theme'**
  String get appearanceRenameTitle;

  /// Hint of the theme name field
  ///
  /// In en, this message translates to:
  /// **'Theme name'**
  String get appearanceThemeName;

  /// Screen-reader label of the dots button on a custom theme
  ///
  /// In en, this message translates to:
  /// **'Theme options'**
  String get appearanceThemeMenu;

  /// Name given to a duplicated theme
  ///
  /// In en, this message translates to:
  /// **'{name} copy'**
  String appearanceCopyName(String name);

  /// Title of the new theme card
  ///
  /// In en, this message translates to:
  /// **'Create a new theme'**
  String get appearanceCreateTheme;

  /// Create button of the new theme card
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get appearanceCreate;

  /// Shown when the new theme name is empty
  ///
  /// In en, this message translates to:
  /// **'Name cannot be empty'**
  String get appearanceNameEmpty;

  /// Hint of the new theme name field
  ///
  /// In en, this message translates to:
  /// **'My theme'**
  String get appearanceThemePlaceholder;

  /// Theme editor tab
  ///
  /// In en, this message translates to:
  /// **'Accent color'**
  String get themeTabAccent;

  /// Theme editor tab
  ///
  /// In en, this message translates to:
  /// **'Background'**
  String get themeTabBackground;

  /// Theme editor tab
  ///
  /// In en, this message translates to:
  /// **'My messages'**
  String get themeTabMyMessages;

  /// Theme editor accent tab label
  ///
  /// In en, this message translates to:
  /// **'Pick an accent color'**
  String get themePickAccent;

  /// Theme editor background tab label
  ///
  /// In en, this message translates to:
  /// **'Pick a background color'**
  String get themePickBackground;

  /// Theme editor my messages tab label
  ///
  /// In en, this message translates to:
  /// **'Pick a color for your messages'**
  String get themePickMine;

  /// Tooltip and label of the tile that makes my bubble follow the accent
  ///
  /// In en, this message translates to:
  /// **'Follow accent'**
  String get themeMineFollow;

  /// Hint under my-messages swatches while following the accent
  ///
  /// In en, this message translates to:
  /// **'The bubble follows your accent color.'**
  String get themeMineFollowHint;

  /// Hint under my-messages swatches while a fixed color is picked
  ///
  /// In en, this message translates to:
  /// **'This color stays when you change the accent.'**
  String get themeMineFixedHint;

  /// Theme editor warning
  ///
  /// In en, this message translates to:
  /// **'This accent color may be hard to read. Try a darker shade.'**
  String get themeLowContrast;

  /// Theme editor mode switch label
  ///
  /// In en, this message translates to:
  /// **'Appearance mode'**
  String get themeModeLabel;

  /// Theme editor mode
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeModeLight;

  /// Theme editor mode
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeModeDark;

  /// Theme editor mode, follows the phone
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get themeModeAuto;

  /// Theme editor reset button
  ///
  /// In en, this message translates to:
  /// **'Reset to default'**
  String get themeReset;

  /// Screen-reader label of a colour swatch
  ///
  /// In en, this message translates to:
  /// **'Color {hex}'**
  String themeSwatch(String hex);

  /// Wallpaper tab
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get wallpaperColour;

  /// Wallpaper tab
  ///
  /// In en, this message translates to:
  /// **'Gradient'**
  String get wallpaperGradient;

  /// Wallpaper tab
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get wallpaperPicture;

  /// Button to pick a wallpaper photo
  ///
  /// In en, this message translates to:
  /// **'Choose photo'**
  String get wallpaperChoosePhoto;

  /// Shown when the chosen wallpaper photo could not be read
  ///
  /// In en, this message translates to:
  /// **'That photo could not be used. Try another.'**
  String get wallpaperPickFailed;

  /// Row at the bottom of the wallpaper page; opens the confirm card
  ///
  /// In en, this message translates to:
  /// **'Reset chat wallpapers'**
  String get wallpaperReset;

  /// Info line under the reset row
  ///
  /// In en, this message translates to:
  /// **'Removes the chat wallpapers you added and restores the built-in ones.'**
  String get wallpaperResetInfo;

  /// Title of the reset confirm card
  ///
  /// In en, this message translates to:
  /// **'Reset chat wallpapers?'**
  String get wallpaperResetTitle;

  /// Question on the reset confirm card
  ///
  /// In en, this message translates to:
  /// **'Your own wallpapers will be removed.'**
  String get wallpaperResetConfirm;

  /// Confirm button of the reset card
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get wallpaperResetAction;

  /// Tooltip of the pin button in the selection bar
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get chatSelPin;

  /// Selection bar menu: mark the selected chats read
  ///
  /// In en, this message translates to:
  /// **'Mark as read'**
  String get chatSelMarkRead;

  /// Chat menu and selection bar: mark the chat unread by hand (shows a dot until the chat is opened)
  ///
  /// In en, this message translates to:
  /// **'Mark as unread'**
  String get chatMenuMarkUnread;

  /// Chat menu row that starts selecting chats
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get commonSelect;

  /// Short notice (no action button) shown after marking a chat unread
  ///
  /// In en, this message translates to:
  /// **'Chat marked as unread'**
  String get chatMarkedUnread;

  /// Delete button of the selection bar and of the many-chats dialog
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get chatDeleteAction;

  /// Cancel button of the delete-chat dialogs
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get chatDeleteCancel;

  /// Button of the undo bar after deleting chats
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get chatDeleteUndo;

  /// Title and button of the delete dialog for one chat or group
  ///
  /// In en, this message translates to:
  /// **'Delete chat'**
  String get chatDeleteChat;

  /// Delete dialog for one person; the name between ** is shown bold
  ///
  /// In en, this message translates to:
  /// **'Delete the chat with **{name}** just for you? {name} will still have it.'**
  String chatDeleteSure(String name);

  /// Undo bar after deleting one chat
  ///
  /// In en, this message translates to:
  /// **'Chat deleted'**
  String get chatDeletedUndo;

  /// Title of the delete dialog for a group
  ///
  /// In en, this message translates to:
  /// **'Leave group?'**
  String get chatLeaveGroupTitle;

  /// Delete dialog for a group; the name between ** is shown bold
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete and leave the group **{name}**?'**
  String chatDeleteLeaveSure(String name);

  /// Undo bar after deleting a group the member only leaves
  ///
  /// In en, this message translates to:
  /// **'You left the group'**
  String get chatGroupLeftUndo;

  /// Title of the delete dialog for several chats
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Delete 1 chat} other{Delete {count} chats}}'**
  String chatDeleteFewTitle(int count);

  /// Body of the delete dialog for several chats
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete these chats?'**
  String get chatDeleteFewSure;

  /// Undo bar after deleting several chats
  ///
  /// In en, this message translates to:
  /// **'Chats deleted'**
  String get chatsDeletedUndo;

  /// Title of the create-poll screen
  ///
  /// In en, this message translates to:
  /// **'New poll'**
  String get pollNewTitle;

  /// Section label above the poll question field
  ///
  /// In en, this message translates to:
  /// **'Question'**
  String get pollQuestionLabel;

  /// Hint inside the poll question field
  ///
  /// In en, this message translates to:
  /// **'Ask a question'**
  String get pollQuestionHint;

  /// Section label above the poll options
  ///
  /// In en, this message translates to:
  /// **'Options'**
  String get pollOptionsLabel;

  /// Hint inside an empty poll option field
  ///
  /// In en, this message translates to:
  /// **'Option'**
  String get pollOptionHint;

  /// Row that adds another poll option
  ///
  /// In en, this message translates to:
  /// **'Add option'**
  String get pollAddOption;

  /// Shown when the poll has the maximum number of options
  ///
  /// In en, this message translates to:
  /// **'You have added the maximum number of options.'**
  String get pollOptionsMax;

  /// Switch: members may pick more than one option
  ///
  /// In en, this message translates to:
  /// **'Allow multiple answers'**
  String get pollMultipleTitle;

  /// Switch: votes are anonymous
  ///
  /// In en, this message translates to:
  /// **'Anonymous voting'**
  String get pollAnonymousTitle;

  /// Subtitle of the anonymous votes switch
  ///
  /// In en, this message translates to:
  /// **'Nobody sees who voted for what'**
  String get pollAnonymousSubtitle;

  /// Button that sends the new poll
  ///
  /// In en, this message translates to:
  /// **'Send poll'**
  String get pollSend;

  /// Title of the leave-create-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Discard poll?'**
  String get pollDiscardTitle;

  /// Body of the leave-create-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Your question and options will be lost.'**
  String get pollDiscardBody;

  /// Confirm button of the leave-create-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get pollDiscardConfirm;

  /// Cancel button of the leave-create-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get pollDiscardCancel;

  /// Subtitle of an anonymous poll bubble
  ///
  /// In en, this message translates to:
  /// **'Anonymous poll'**
  String get pollTypeAnonymous;

  /// Subtitle of a public poll bubble
  ///
  /// In en, this message translates to:
  /// **'Poll'**
  String get pollTypePublic;

  /// Subtitle of a closed poll bubble
  ///
  /// In en, this message translates to:
  /// **'Final results'**
  String get pollTypeClosed;

  /// Vote count in a poll bubble footer
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 vote} other{{count} votes}}'**
  String pollVotes(int count);

  /// Footer of a poll bubble nobody voted in
  ///
  /// In en, this message translates to:
  /// **'No votes'**
  String get pollNoVotes;

  /// Button that submits the chosen options of a several-answers poll
  ///
  /// In en, this message translates to:
  /// **'Vote'**
  String get pollVoteButton;

  /// Button that opens who voted for what
  ///
  /// In en, this message translates to:
  /// **'View votes ({count})'**
  String pollViewVotes(int count);

  /// Title of the voters list
  ///
  /// In en, this message translates to:
  /// **'Poll results'**
  String get pollResultsTitle;

  /// Votes of one option in the voters list
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 vote} other{{count} votes}}'**
  String pollOptionVoters(int count);

  /// Message menu: take your vote back
  ///
  /// In en, this message translates to:
  /// **'Retract vote'**
  String get messageActionRetractVote;

  /// Message menu: close your own poll
  ///
  /// In en, this message translates to:
  /// **'Stop poll'**
  String get messageActionStopPoll;

  /// Title of the stop-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Stop poll?'**
  String get pollStopTitle;

  /// Body of the stop-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'If you stop this poll, nobody can vote in it anymore. This cannot be undone.'**
  String get pollStopBody;

  /// Confirm button of the stop-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get pollStopConfirm;

  /// Cancel button of the stop-poll confirmation
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get pollStopCancel;

  /// Notice when voting in a poll that was just closed
  ///
  /// In en, this message translates to:
  /// **'This poll is closed.'**
  String get pollClosedNotice;

  /// Chat list preview of a poll message
  ///
  /// In en, this message translates to:
  /// **'Poll: {question}'**
  String pollPreviewLine(String question);

  /// Title of the send-a-contact page
  ///
  /// In en, this message translates to:
  /// **'Send a contact'**
  String get contactPickerTitle;

  /// Search field hint on the send-a-contact page
  ///
  /// In en, this message translates to:
  /// **'Search phone contacts'**
  String get contactSearchHint;

  /// Button that sends the picked phone contact
  ///
  /// In en, this message translates to:
  /// **'Send contact'**
  String get contactSend;

  /// Title shown when contacts permission is missing
  ///
  /// In en, this message translates to:
  /// **'Allow access to your contacts'**
  String get contactAccessTitle;

  /// Body shown when contacts permission is missing
  ///
  /// In en, this message translates to:
  /// **'SIS asks for your contacts only when you open this list. Nothing is uploaded until you send a contact.'**
  String get contactAccessBody;

  /// Button that asks for contacts permission
  ///
  /// In en, this message translates to:
  /// **'Allow access'**
  String get contactAllowAccess;

  /// Empty state of the contacts list
  ///
  /// In en, this message translates to:
  /// **'No contacts with a phone number'**
  String get contactEmpty;

  /// Empty search result on the contacts list
  ///
  /// In en, this message translates to:
  /// **'No contact matches your search'**
  String get contactNoMatch;

  /// Chat list preview of a contact message
  ///
  /// In en, this message translates to:
  /// **'Contact: {name}'**
  String contactPreviewLine(String name);

  /// Note under the Send contact button: when the contacts permission is asked
  ///
  /// In en, this message translates to:
  /// **'Contacts permission is asked only when you open this list'**
  String get contactPermNote;

  /// Auto-download page: section title
  ///
  /// In en, this message translates to:
  /// **'Media auto-download'**
  String get autoDownloadSection;

  /// Auto-download preset
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get autoDownloadEnable;

  /// Auto-download preset
  ///
  /// In en, this message translates to:
  /// **'Only on Wi-Fi'**
  String get autoDownloadWifiOnly;

  /// Auto-download preset
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get autoDownloadDisabled;

  /// Auto-download page: section title
  ///
  /// In en, this message translates to:
  /// **'Choose what downloads'**
  String get autoDownloadChoose;

  /// Auto-download row
  ///
  /// In en, this message translates to:
  /// **'When using mobile data'**
  String get autoDownloadMobile;

  /// Auto-download row
  ///
  /// In en, this message translates to:
  /// **'When connected to Wi-Fi'**
  String get autoDownloadWifi;

  /// Auto-download row
  ///
  /// In en, this message translates to:
  /// **'When roaming'**
  String get autoDownloadRoaming;

  /// Media kind
  ///
  /// In en, this message translates to:
  /// **'Photos'**
  String get autoDownloadPhotos;

  /// Media kind
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get autoDownloadAudio;

  /// Media kind
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get autoDownloadVideos;

  /// Media kind
  ///
  /// In en, this message translates to:
  /// **'Documents'**
  String get autoDownloadDocuments;

  /// Auto-download row value: every kind is on
  ///
  /// In en, this message translates to:
  /// **'All media'**
  String get autoDownloadAllMedia;

  /// Auto-download row value: nothing is on
  ///
  /// In en, this message translates to:
  /// **'No media'**
  String get autoDownloadNoMedia;

  /// Auto-download dialog button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get autoDownloadCancel;

  /// Auto-download dialog button
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get autoDownloadOk;

  /// File bubble sub line before download
  ///
  /// In en, this message translates to:
  /// **'{size} · Tap to download'**
  String fileTapToDownload(String size);

  /// Notice after picking files over the limit
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file is over 50 MB and was not sent.} other{{count} files are over 50 MB and were not sent.}}'**
  String fileTooBig(int count);

  /// Notice after picking files over 25 MB in an admin Talk
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file is over 25 MB and was not sent.} other{{count} files are over 25 MB and were not sent.}}'**
  String adminTalkFileTooBig(int count);

  /// Admin file row: upload failed, tap retries
  ///
  /// In en, this message translates to:
  /// **'Not sent. Tap to try again.'**
  String get adminTalkFileNotSent;

  /// Admin file row: received file is downloading
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get adminTalkFileDownloading;

  /// Admin file row: download failed, tap retries
  ///
  /// In en, this message translates to:
  /// **'Download failed. Tap to try again.'**
  String get adminTalkFileDownloadFailed;

  /// Admin file row: ready file, tap opens it
  ///
  /// In en, this message translates to:
  /// **'Tap to open'**
  String get adminTalkFileTapToOpen;

  /// Admin file row: file older than 7 days
  ///
  /// In en, this message translates to:
  /// **'Expired. Files are kept for 7 days.'**
  String get adminTalkFileExpired;

  /// Admin file row: file needs a newer app
  ///
  /// In en, this message translates to:
  /// **'Update SIS to view this file'**
  String get adminTalkFileUpdateNeeded;

  /// Talk file card: press-and-hold menu item to save the file
  ///
  /// In en, this message translates to:
  /// **'Save to Downloads'**
  String get adminTalkFileSaveToDownloads;

  /// Talk file card: notice after the file is saved successfully
  ///
  /// In en, this message translates to:
  /// **'File saved to Downloads.'**
  String get adminTalkFileSaved;

  /// Talk file card: notice when saving the file fails
  ///
  /// In en, this message translates to:
  /// **'Could not save the file. Try again.'**
  String get adminTalkFileSaveFailed;

  /// Talk file card: notice when no app on the phone can open the file
  ///
  /// In en, this message translates to:
  /// **'No app on this phone can open this file.'**
  String get adminTalkFileNoApp;

  /// Talk file card: notice when the text viewer cannot read the file
  ///
  /// In en, this message translates to:
  /// **'Could not open this file.'**
  String get adminTalkFileOpenFailed;

  /// Talk file text viewer: screen reader label of the back arrow
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get adminTalkFileViewerBack;

  /// Talk mock card of an older push a newer version replaced: quiet line, no retry
  ///
  /// In en, this message translates to:
  /// **'Replaced by a newer version'**
  String get adminFileReplaced;

  /// Screen-reader label of a replaced mock card; opens the newest version
  ///
  /// In en, this message translates to:
  /// **'Open the newest version of {mockName}'**
  String adminFileReplacedA11y(String mockName);

  /// Admin Talk paper-clip button name
  ///
  /// In en, this message translates to:
  /// **'Send files'**
  String get adminTalkAttach;

  /// Notice when a file cannot be opened
  ///
  /// In en, this message translates to:
  /// **'No app on this phone can open this file.'**
  String get fileCannotOpen;

  /// Accessibility label on a photo waiting for a tap
  ///
  /// In en, this message translates to:
  /// **'Tap to download the photo'**
  String get filePhotoTapToDownload;

  /// Title of the page that lists the picked videos before sending
  ///
  /// In en, this message translates to:
  /// **'Videos'**
  String get videoReviewTitle;

  /// Button sending the picked videos
  ///
  /// In en, this message translates to:
  /// **'Send ({count})'**
  String videoSendCount(int count);

  /// Label on a video bubble while it is being shrunk
  ///
  /// In en, this message translates to:
  /// **'Compressing {percent}%'**
  String videoCompressing(int percent);

  /// Label on a video bubble while it uploads
  ///
  /// In en, this message translates to:
  /// **'Sending {percent}%'**
  String videoSending(int percent);

  /// Label on a video bubble that is waiting for the connection
  ///
  /// In en, this message translates to:
  /// **'Waiting for network'**
  String get videoWaitingNetwork;

  /// Label on a video bubble queued behind another send
  ///
  /// In en, this message translates to:
  /// **'Waiting…'**
  String get videoWaiting;

  /// Accessibility label of the x that stops shrinking a video
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get videoCancelSend;

  /// Notice after picking videos over the limit
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 video is over 5 minutes and was not added.} other{{count} videos are over 5 minutes and were not added.}}'**
  String videoTooLong(int count);

  /// Notice when a shrunk video is still over the size limit
  ///
  /// In en, this message translates to:
  /// **'This video is too large to send. Pick a smaller one.'**
  String get videoTooBig;

  /// Notice after picked videos could not be read or copied
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{This video could not be sent. Try again.} other{{count} videos could not be sent. Try again.}}'**
  String videoPickFailed(int count);

  /// Notice when shrinking a video failed
  ///
  /// In en, this message translates to:
  /// **'This video could not be prepared.'**
  String get videoFailed;

  /// Button in the video player that opens the share sheet
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get videoShare;

  /// Accessibility label of the player's close button
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get videoClose;

  /// Accessibility label of the player's sound button when sound is on
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get videoMute;

  /// Accessibility label of the player's sound button when muted
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get videoUnmute;

  /// Accessibility label of the play button
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get videoPlay;

  /// Accessibility label of the pause button
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get videoPause;

  /// Notice when the player cannot open a video
  ///
  /// In en, this message translates to:
  /// **'This video cannot be played.'**
  String get videoCannotPlay;

  /// Accessibility label of a video tile on the review page
  ///
  /// In en, this message translates to:
  /// **'Select video'**
  String get videoSelectLabel;

  /// Empty video grid
  ///
  /// In en, this message translates to:
  /// **'No videos yet'**
  String get videoGridEmpty;

  /// Title of the video library permission prompt
  ///
  /// In en, this message translates to:
  /// **'Pick videos right here'**
  String get videoAccessTitle;

  /// Explains the video library permission prompt
  ///
  /// In en, this message translates to:
  /// **'Allow access so your videos show up here. Nothing is uploaded until you send it.'**
  String get videoAccessBody;

  /// Button that asks for video library access
  ///
  /// In en, this message translates to:
  /// **'Allow videos'**
  String get videoAllow;

  /// Button that opens the phone's own video picker instead of the grid
  ///
  /// In en, this message translates to:
  /// **'Use the phone\'s picker'**
  String get videoUsePhonePicker;

  /// Notice in the video grid
  ///
  /// In en, this message translates to:
  /// **'Could not load more videos.'**
  String get videoLoadMoreFailed;

  /// Chat list preview of a voice message
  ///
  /// In en, this message translates to:
  /// **'Voice message'**
  String get voicePreviewLine;

  /// Summary notification when one message is waiting
  ///
  /// In en, this message translates to:
  /// **'1 new message'**
  String get notifSummaryOne;

  /// Summary notification when several messages wait in one chat
  ///
  /// In en, this message translates to:
  /// **'{count} new messages'**
  String notifSummaryMany(int count);

  /// Summary notification when messages wait in several chats
  ///
  /// In en, this message translates to:
  /// **'{count} new messages from {chats} chats'**
  String notifSummaryChats(int count, int chats);

  /// Name of the summary notification channel
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get notifChannelSummary;

  /// Description of the message notification channel
  ///
  /// In en, this message translates to:
  /// **'New messages'**
  String get notifChannelMessages;

  /// Notice when the button was released too early
  ///
  /// In en, this message translates to:
  /// **'Hold to record, release to send'**
  String get voiceHoldHint;

  /// Notice when the microphone is refused
  ///
  /// In en, this message translates to:
  /// **'Allow the microphone in Settings to record.'**
  String get voiceMicDenied;

  /// Notice when recording cannot start
  ///
  /// In en, this message translates to:
  /// **'Could not start recording.'**
  String get voiceMicFailed;

  /// Accessibility label of the pause button while recording is locked
  ///
  /// In en, this message translates to:
  /// **'Pause recording'**
  String get voicePauseRecording;

  /// Accessibility label of the resume button while recording is paused
  ///
  /// In en, this message translates to:
  /// **'Resume recording'**
  String get voiceResumeRecording;

  /// Notice when dictation cannot start
  ///
  /// In en, this message translates to:
  /// **'Dictation is not available for this language on this phone.'**
  String get voiceDictationUnavailable;

  /// Hint while recording
  ///
  /// In en, this message translates to:
  /// **'Slide to cancel'**
  String get voiceSlideToCancel;

  /// Cancel button while a recording is locked
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get voiceCancel;

  /// Shows the transcript under a voice message
  ///
  /// In en, this message translates to:
  /// **'Show text'**
  String get voiceShowText;

  /// Hides the transcript under a voice message
  ///
  /// In en, this message translates to:
  /// **'Hide text'**
  String get voiceHideText;

  /// Notice when a voice message will not play
  ///
  /// In en, this message translates to:
  /// **'This voice message cannot be played.'**
  String get voiceCannotPlay;

  /// Accessibility label of the composer button in voice mode
  ///
  /// In en, this message translates to:
  /// **'Record a voice message'**
  String get voiceButtonVoice;

  /// Accessibility label of the composer button in dictation mode
  ///
  /// In en, this message translates to:
  /// **'Dictate text'**
  String get voiceButtonDictation;

  /// Accessibility label of the send button while a recording is locked
  ///
  /// In en, this message translates to:
  /// **'Send voice message'**
  String get voiceSend;

  /// Chat list preview of a sticker message
  ///
  /// In en, this message translates to:
  /// **'Sticker'**
  String get stickerPreviewLine;

  /// Chat list preview of a shared sticker album
  ///
  /// In en, this message translates to:
  /// **'Sticker album'**
  String get stickerAlbumPreviewLine;

  /// Tooltip of the sticker button beside the message box
  ///
  /// In en, this message translates to:
  /// **'Stickers'**
  String get stickerButtonTooltip;

  /// Tooltip of the button that brings the keyboard back
  ///
  /// In en, this message translates to:
  /// **'Keyboard'**
  String get stickerKeyboardTooltip;

  /// Sticker panel tab
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get stickerTabRecent;

  /// Sticker panel tab
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get stickerTabFavourites;

  /// Sticker panel tab
  ///
  /// In en, this message translates to:
  /// **'SIS starter pack'**
  String get stickerTabStarter;

  /// Sticker panel tab
  ///
  /// In en, this message translates to:
  /// **'My stickers'**
  String get stickerTabMine;

  /// Sticker panel tab
  ///
  /// In en, this message translates to:
  /// **'+ New'**
  String get stickerTabNew;

  /// Empty Recent tab
  ///
  /// In en, this message translates to:
  /// **'Stickers you send show up here.'**
  String get stickerEmptyRecent;

  /// Empty Favourites tab
  ///
  /// In en, this message translates to:
  /// **'Long-press a sticker in a chat to add it to your favorites.'**
  String get stickerEmptyFavourites;

  /// Empty album
  ///
  /// In en, this message translates to:
  /// **'This album is empty.'**
  String get stickerEmptyAlbum;

  /// My stickers tab with no album
  ///
  /// In en, this message translates to:
  /// **'No albums yet. Make one to keep your stickers.'**
  String get stickerNoAlbums;

  /// Screen-reader label of a sticker
  ///
  /// In en, this message translates to:
  /// **'Sticker'**
  String get stickerLabel;

  /// Shown in place of a sticker that did not load
  ///
  /// In en, this message translates to:
  /// **'Could not load this sticker.'**
  String get stickerLoadFailed;

  /// Message menu: keep a received sticker
  ///
  /// In en, this message translates to:
  /// **'Add to favorites'**
  String get messageActionStickerFavourite;

  /// Message menu: put a received sticker in an album
  ///
  /// In en, this message translates to:
  /// **'Add to album'**
  String get messageActionStickerAlbum;

  /// Notice after adding a sticker to favourites
  ///
  /// In en, this message translates to:
  /// **'Added to favorites'**
  String get stickerAddedFavourite;

  /// Notice after adding a sticker to an album
  ///
  /// In en, this message translates to:
  /// **'Added to {name}'**
  String stickerAddedAlbum(String name);

  /// Title of the album picker
  ///
  /// In en, this message translates to:
  /// **'Add to album'**
  String get stickerPickAlbumTitle;

  /// Row and title for making an album
  ///
  /// In en, this message translates to:
  /// **'New album'**
  String get stickerNewAlbum;

  /// Hint of the album name field
  ///
  /// In en, this message translates to:
  /// **'Album name'**
  String get stickerAlbumNameHint;

  /// Button that makes the album
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get stickerAlbumCreate;

  /// Title of the rename card
  ///
  /// In en, this message translates to:
  /// **'Rename album'**
  String get stickerAlbumRenameTitle;

  /// Title of the albums page
  ///
  /// In en, this message translates to:
  /// **'My albums'**
  String get stickerAlbumsTitle;

  /// How many are used of the limit
  ///
  /// In en, this message translates to:
  /// **'{count} of {max}'**
  String stickerAlbumsCount(int count, int max);

  /// Album menu: send the album card to this chat
  ///
  /// In en, this message translates to:
  /// **'Share album'**
  String get stickerAlbumShare;

  /// Album menu
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get stickerAlbumRename;

  /// Album menu
  ///
  /// In en, this message translates to:
  /// **'Delete album'**
  String get stickerAlbumDelete;

  /// Title of the delete-album confirmation
  ///
  /// In en, this message translates to:
  /// **'Delete this album?'**
  String get stickerAlbumDeleteTitle;

  /// Body of the delete-album confirmation
  ///
  /// In en, this message translates to:
  /// **'The album is deleted for you only. Stickers in chats stay.'**
  String get stickerAlbumDeleteBody;

  /// Confirm button of the delete-album confirmation
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get stickerDelete;

  /// Cancel button of the sticker cards
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get stickerCancel;

  /// Notice after sharing an album
  ///
  /// In en, this message translates to:
  /// **'Album shared'**
  String get stickerAlbumShared;

  /// Size line of an album card
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 sticker} other{{count} stickers}}'**
  String stickerAlbumStickers(int count);

  /// Button on a shared album card
  ///
  /// In en, this message translates to:
  /// **'Add album'**
  String get stickerAlbumAdd;

  /// Button on a shared album card
  ///
  /// In en, this message translates to:
  /// **'Add to favorites'**
  String get stickerAlbumAddFavourites;

  /// Notice after adding a shared album
  ///
  /// In en, this message translates to:
  /// **'Album added'**
  String get stickerAlbumAdded;

  /// Notice after adding a shared album to favourites
  ///
  /// In en, this message translates to:
  /// **'Added to your favorites'**
  String get stickerAlbumFavouritesAdded;

  /// Notice when a shared album was deleted
  ///
  /// In en, this message translates to:
  /// **'This album is no longer available.'**
  String get stickerAlbumGone;

  /// Sticker menu inside an album
  ///
  /// In en, this message translates to:
  /// **'Remove from album'**
  String get stickerRemoveFromAlbum;

  /// Sticker menu inside favourites
  ///
  /// In en, this message translates to:
  /// **'Remove from favorites'**
  String get stickerRemoveFavourite;

  /// Notice at the album limit
  ///
  /// In en, this message translates to:
  /// **'You can have up to {max} albums.'**
  String stickerLimitAlbums(int max);

  /// Notice at the per-album limit
  ///
  /// In en, this message translates to:
  /// **'An album holds up to {max} stickers.'**
  String stickerLimitInAlbum(int max);

  /// Notice at the favourites limit
  ///
  /// In en, this message translates to:
  /// **'You can keep up to {max} favorites.'**
  String stickerLimitFavourites(int max);

  /// Title of the card that starts making a sticker
  ///
  /// In en, this message translates to:
  /// **'Create sticker'**
  String get stickerCreateTitle;

  /// Button that starts making a sticker from a photo
  ///
  /// In en, this message translates to:
  /// **'Use a photo'**
  String get makerUsePhoto;

  /// Button that closes the create-sticker card
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get makerCancel;

  /// Title of the cut-out step
  ///
  /// In en, this message translates to:
  /// **'Remove background'**
  String get makerCutoutTitle;

  /// Choice: keep the whole picture
  ///
  /// In en, this message translates to:
  /// **'Whole image'**
  String get makerWhole;

  /// Choice: keep only the subject
  ///
  /// In en, this message translates to:
  /// **'No background'**
  String get makerCut;

  /// Brush that erases parts
  ///
  /// In en, this message translates to:
  /// **'Erase'**
  String get makerErase;

  /// Brush that brings parts back
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get makerRestore;

  /// Undo the last stroke
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get makerUndo;

  /// Forget all brush strokes
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get makerReset;

  /// Hint under the cut-out brush
  ///
  /// In en, this message translates to:
  /// **'Paint to erase or bring back parts'**
  String get makerBrushHint;

  /// Shown while background removal is being prepared
  ///
  /// In en, this message translates to:
  /// **'Removing background…'**
  String get makerCutoutPreparing;

  /// Notice when background removal failed or timed out
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove the background right now. Your image stays as it is.'**
  String get makerCutoutUnavailable;

  /// Notice when the phone has no background removal
  ///
  /// In en, this message translates to:
  /// **'This phone can\'t remove backgrounds. Your image stays as it is.'**
  String get makerCutoutNoSupport;

  /// Title of the sticker editor
  ///
  /// In en, this message translates to:
  /// **'Edit sticker'**
  String get makerEditTitle;

  /// Hint on the sticker editor
  ///
  /// In en, this message translates to:
  /// **'Add text or draw on your sticker'**
  String get makerEditHint;

  /// Button to go to the save step
  ///
  /// In en, this message translates to:
  /// **'Save to album'**
  String get makerToAlbum;

  /// Title of the text step
  ///
  /// In en, this message translates to:
  /// **'Text'**
  String get makerTextTitle;

  /// Placeholder of the sticker text field
  ///
  /// In en, this message translates to:
  /// **'Type your text'**
  String get makerTextHint;

  /// Label of the text size slider
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get makerSize;

  /// Plain font choice
  ///
  /// In en, this message translates to:
  /// **'Sans'**
  String get makerFontSans;

  /// Serif font choice
  ///
  /// In en, this message translates to:
  /// **'Serif'**
  String get makerFontSerif;

  /// Handwriting font choice
  ///
  /// In en, this message translates to:
  /// **'Handwriting'**
  String get makerFontHand;

  /// Title of the draw step
  ///
  /// In en, this message translates to:
  /// **'Draw'**
  String get makerDrawTitle;

  /// Thin pen
  ///
  /// In en, this message translates to:
  /// **'Thin'**
  String get makerThin;

  /// Medium pen
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get makerMedium;

  /// Thick pen
  ///
  /// In en, this message translates to:
  /// **'Thick'**
  String get makerThick;

  /// Title of the save step
  ///
  /// In en, this message translates to:
  /// **'Save sticker'**
  String get makerSaveTitle;

  /// Shown on an album that is full
  ///
  /// In en, this message translates to:
  /// **'Full'**
  String get makerFull;

  /// Shown on the new-album row at the album limit
  ///
  /// In en, this message translates to:
  /// **'Limit reached'**
  String get makerLimitReached;

  /// Option to also favourite the new sticker
  ///
  /// In en, this message translates to:
  /// **'Also add to favorites'**
  String get makerAlsoFavourite;

  /// Button that saves the sticker
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get makerSave;

  /// Button after the sticker was saved
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get makerDone;

  /// Notice when saving failed
  ///
  /// In en, this message translates to:
  /// **'Could not save the sticker. Try again.'**
  String get makerSaveFailed;

  /// Label above the album list
  ///
  /// In en, this message translates to:
  /// **'Save to album ({count}/{max})'**
  String makerSaveToCount(int count, int max);

  /// Used count of an album or of the favourites
  ///
  /// In en, this message translates to:
  /// **'{count}/{max}'**
  String makerCountOf(int count, int max);

  /// Confirmation after saving
  ///
  /// In en, this message translates to:
  /// **'Saved to {name}'**
  String makerSavedTo(String name);

  /// Title of the full-page photo picker of the sticker maker
  ///
  /// In en, this message translates to:
  /// **'Choose a photo'**
  String get makerGalleryTitle;

  /// Label above the newest photos in the sticker maker picker
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get makerRecent;

  /// Close button of the video player card
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get videoPlayerClose;

  /// iPhone name of the close button of the video player card
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get videoPlayerDone;

  /// Copy-link button of the video player card
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get videoPlayerCopy;

  /// Notice after copying the video link
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get videoPlayerCopied;

  /// Button that opens the video in its own app or site
  ///
  /// In en, this message translates to:
  /// **'{site, select, youtube{Open in YouTube} instagram{Open in Instagram} tiktok{Open in TikTok} x{Open in X} other{Open in browser}}'**
  String videoOpenIn(String site);

  /// Line inside the video player
  ///
  /// In en, this message translates to:
  /// **'{site} sees your IP address and device while you watch. SIS deletes its cookies when you close.'**
  String videoPlayerPrivacy(String site);

  /// Reason shown when the site refuses a video
  ///
  /// In en, this message translates to:
  /// **'This video is private.'**
  String get videoRefusedPrivate;

  /// Reason shown when the site refuses a video
  ///
  /// In en, this message translates to:
  /// **'This video was deleted.'**
  String get videoRefusedDeleted;

  /// Reason shown when the site refuses a video
  ///
  /// In en, this message translates to:
  /// **'This video is not available in your region.'**
  String get videoRefusedRegion;

  /// Reason shown when the site refuses a video
  ///
  /// In en, this message translates to:
  /// **'Sign in to watch this video.'**
  String get videoRefusedLogin;

  /// Reason shown when the site refuses a video
  ///
  /// In en, this message translates to:
  /// **'This video could not be loaded.'**
  String get videoRefusedOther;

  /// Second line under the refusal reason
  ///
  /// In en, this message translates to:
  /// **'It cannot play inside SIS.'**
  String get videoRefusedMore;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'I don\'t know that command.'**
  String get adminUnk;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'That command needs an email address.'**
  String get adminNoem;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'That email address doesn\'t look right.'**
  String get adminBad;

  /// Staff chat title fallback
  ///
  /// In en, this message translates to:
  /// **'Team chat'**
  String get staffChatTitleFallback;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Commands:'**
  String get adminHelpHeader;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Added {email} to the allowlist. Apple will email the invite. Tell them to sign in with the same email.'**
  String adminIosOk(String email);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Sending the invite to Apple…'**
  String get adminP1;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Apple is slow. Trying again (2 of 3)…'**
  String get adminP2;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Apple accepted. The invite email is on its way.'**
  String get adminP3;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Type the command again to retry. The Apple step failed for {email}: {reason}. The allowlist row is saved.'**
  String adminFail(String email, String reason);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Added {email} to the allowlist. One step by hand: add this email to the internal testers list in Play Console.'**
  String adminAndOk(String email);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Ready to forward'**
  String get adminFwdTitle;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Hi! You can test SIS on Android now.\n1. Open this link and accept the invite: {link}\n2. Install SIS from Google Play.\n3. Sign in with this email: {email}'**
  String adminFwdBody(String email, String link);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get adminCopy;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get adminCopied;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get adminShare;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Remove this tester?'**
  String get adminConfTitle;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'{email} loses access to SIS.'**
  String adminConfBody(String email);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get adminConfNo;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get adminConfYes;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get adminConfDone;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Canceled'**
  String get adminConfCancelled;

  /// Button on a server-written confirm card. Does the action the card asks about.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get adminCardConfirm;

  /// Button on a server-written confirm card. Closes it without doing anything.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get adminCardCancel;

  /// State line on a confirm card after Confirm was tapped.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get adminCardDone;

  /// State line on a confirm card that is no longer valid.
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get adminCardExpired;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Removed {email} from the allowlist. Now remove it by hand in Play: Play Console > Internal testing > Testers: delete this email from the internal testers list.'**
  String adminRmOk(String email);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Canceled. Nothing was removed.'**
  String get adminCanOk;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'{email} is not on the tester list.'**
  String adminNoList(String email);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Removing {email} from the TestFlight group…'**
  String adminR1(String email);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Apple is slow. Trying again (2 of 3)…'**
  String get adminR2;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Removed from TestFlight.'**
  String get adminR3;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Type the command again to retry. The Apple step failed for {email}: {reason}. The allowlist row is already removed.'**
  String adminFailRm(String email, String reason);

  /// Admin chat: why the Apple step failed
  ///
  /// In en, this message translates to:
  /// **'Apple did not answer in time'**
  String get adminReasonTimeout;

  /// Admin chat: why the Apple step failed
  ///
  /// In en, this message translates to:
  /// **'Apple refused the request'**
  String get adminReasonRejected;

  /// Admin chat: why the Apple step failed
  ///
  /// In en, this message translates to:
  /// **'GitHub could not start the job'**
  String get adminReasonDispatch;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Testers: {count}'**
  String adminListHeader(int count);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'iPhone ({count})'**
  String adminListIos(int count);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Android ({count})'**
  String adminListAnd(int count);

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Too many commands. Wait a minute and try again.'**
  String get adminRate;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Canceled: this card is no longer valid.'**
  String get adminKeep;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Nothing was changed.'**
  String get adminErr;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'The Play opt-in link is not set yet. Ask the owner to set it, then type the command again.'**
  String get adminNoLink;

  /// Admin chat reply text
  ///
  /// In en, this message translates to:
  /// **'Other ({count})'**
  String adminListOther(int count);

  /// Find people page title
  ///
  /// In en, this message translates to:
  /// **'Find people'**
  String get findPeopleTitle;

  /// Find people page subtitle
  ///
  /// In en, this message translates to:
  /// **'From your phone contacts'**
  String get findPeopleSub;

  /// Section header: contacts who are members
  ///
  /// In en, this message translates to:
  /// **'On SIS'**
  String get findOnSis;

  /// Section header: contacts who are not members
  ///
  /// In en, this message translates to:
  /// **'Not on SIS yet'**
  String get findNotOnSis;

  /// Line under a contact who is not a member
  ///
  /// In en, this message translates to:
  /// **'Not on SIS'**
  String get findNotOnSisSub;

  /// Button that opens a chat with a contact who is a member
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get findMessage;

  /// Greyed button; invite comes later
  ///
  /// In en, this message translates to:
  /// **'Invite'**
  String get findInvite;

  /// Disclosure title, shown before contacts are read
  ///
  /// In en, this message translates to:
  /// **'Find people from your phone contacts'**
  String get findDiscTitle;

  /// Disclosure body
  ///
  /// In en, this message translates to:
  /// **'SIS sends the coded (hashed) email addresses of your contacts to the SIS server to show which of them use SIS. This happens each time you open Find people. The codes are not stored; SIS only keeps a note of which members you found. Names and phone numbers stay on your phone.'**
  String get findDiscBody;

  /// Disclosure accept button
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get findContinue;

  /// Disclosure and permission decline button
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get findNotNow;

  /// Contacts permission screen title
  ///
  /// In en, this message translates to:
  /// **'Find your friends on SIS'**
  String get findAskTitle;

  /// Contacts permission screen body
  ///
  /// In en, this message translates to:
  /// **'SIS can look at your phone contacts to show who is already here.'**
  String get findAskBody;

  /// Button that asks for contacts permission
  ///
  /// In en, this message translates to:
  /// **'Allow access to contacts'**
  String get findAllow;

  /// Shown when the server search limit is reached
  ///
  /// In en, this message translates to:
  /// **'Try again later.'**
  String get findLater;

  /// Shown when the phone has no contacts
  ///
  /// In en, this message translates to:
  /// **'No contacts found'**
  String get findEmpty;

  /// Appearance row name and title of its choice card
  ///
  /// In en, this message translates to:
  /// **'Light or dark'**
  String get appearanceModeTitle;

  /// Light or dark option: match the phone setting
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get appearanceModeFollow;

  /// Small line under the Follow phone option
  ///
  /// In en, this message translates to:
  /// **'Matches your phone’s Light or Dark setting'**
  String get appearanceModeFollowHint;

  /// Light or dark option
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get appearanceModeLight;

  /// Light or dark option
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get appearanceModeDark;

  /// Note on the light or dark card when a built-in theme is active
  ///
  /// In en, this message translates to:
  /// **'Your theme keeps its own colors; this only picks the light or dark version.'**
  String get appearanceModeNoteBuiltIn;

  /// Note on the light or dark card for an automatic custom theme
  ///
  /// In en, this message translates to:
  /// **'“{name}” follows this choice.'**
  String appearanceModeNoteFollows(String name);

  /// Note on the light or dark card for a custom theme fixed to light
  ///
  /// In en, this message translates to:
  /// **'“{name}” is always light. It stays light whatever you choose here.'**
  String appearanceModeNoteAlwaysLight(String name);

  /// Note on the light or dark card for a custom theme fixed to dark
  ///
  /// In en, this message translates to:
  /// **'“{name}” is always dark. It stays dark whatever you choose here.'**
  String appearanceModeNoteAlwaysDark(String name);

  /// Photo crop bottom bar, left
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cropCancel;

  /// Photo crop bottom bar, right
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get cropDone;

  /// Photo crop reset text, centre of the tool row
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get cropReset;

  /// Photo crop aspect chip: keep the photo's own shape
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get cropOriginal;

  /// Photo crop aspect chip: 1 to 1
  ///
  /// In en, this message translates to:
  /// **'Square'**
  String get cropSquare;

  /// Photo crop aspect chip: no fixed shape
  ///
  /// In en, this message translates to:
  /// **'Free'**
  String get cropFree;

  /// Accessibility label of the crop button in the send preview
  ///
  /// In en, this message translates to:
  /// **'Crop photo'**
  String get cropButtonLabel;

  /// Accessibility label of the rotate button
  ///
  /// In en, this message translates to:
  /// **'Rotate'**
  String get cropRotateLabel;

  /// Top card for a message from another chat when its text is hidden (private chat not opened on this phone, or the preview setting hides text)
  ///
  /// In en, this message translates to:
  /// **'New message'**
  String get noticeNewMessage;

  /// Top card for a reaction when the emoji is not known (same text as the reaction_generic notification)
  ///
  /// In en, this message translates to:
  /// **'New reaction to your message'**
  String get noticeReactionGeneric;

  /// Top card for a reaction to a message with no quote and no media kind (same as reaction_to_message)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to your message'**
  String noticeReactionToMessage(String emoji);

  /// Top card for a reaction; quote is the start of the reacted message as the user typed it (same as reaction_to_quote)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to: \"{quote}\"'**
  String noticeReactionToQuote(String emoji, String quote);

  /// Top card for a reaction to a photo with no caption (same as reaction_to_photo)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to your photo'**
  String noticeReactionToPhoto(String emoji);

  /// Top card for a reaction to a video with no caption (same as reaction_to_video)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to your video'**
  String noticeReactionToVideo(String emoji);

  /// Top card for a reaction to a sticker (same as reaction_to_sticker)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to your sticker'**
  String noticeReactionToSticker(String emoji);

  /// Top card for a reaction to a voice message (same as reaction_to_voice)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to your voice message'**
  String noticeReactionToVoice(String emoji);

  /// Top card for a reaction to a file (same as reaction_to_file)
  ///
  /// In en, this message translates to:
  /// **'Reacted {emoji} to your file'**
  String noticeReactionToFile(String emoji);

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'Total money'**
  String get salesTitle;

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'Previous day\'s total ({date})'**
  String salesPrevTitle(String date);

  /// Staff chat command reply; the source name comes from the server
  ///
  /// In en, this message translates to:
  /// **'Fetched from {source} at {time}'**
  String salesFetched(String source, String time);

  /// Staff chat command reply when the server sent no source name
  ///
  /// In en, this message translates to:
  /// **'Fetched at {time}'**
  String salesFetchedNoSource(String time);

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'The service did not answer. Try again later.'**
  String get salesFail;

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'This command is turned off.'**
  String get salesOff;

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'Unknown command. Try {cmd}.'**
  String salesUnknown(String cmd);

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'Too many commands. Wait a minute and try again.'**
  String get salesRate;

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'{cmd} is turned on.'**
  String salesSwOn(String cmd);

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'{cmd} is turned off.'**
  String salesSwOff(String cmd);

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'Type / for commands'**
  String get salesHint;

  /// Admin chat field hint
  ///
  /// In en, this message translates to:
  /// **'Type / for commands'**
  String get adminHint;

  /// Command list argument hint
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get cmdArgEmail;

  /// Label in the command list: this command needs an account tag
  ///
  /// In en, this message translates to:
  /// **'Tag'**
  String get cmdArgTag;

  /// Screen reader label of one command row
  ///
  /// In en, this message translates to:
  /// **'{command}, {meaning}'**
  String cmdRowLabel(String command, String meaning);

  /// Staff chat command reply
  ///
  /// In en, this message translates to:
  /// **'Not end-to-end encrypted'**
  String get salesNotEnc;

  /// Delete box question
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete this message?'**
  String get messageDeleteQuestion;

  /// Delete box question when 2 or more messages (an album) are deleted
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to delete these messages?'**
  String get messageDeleteFewQuestion;

  /// 1:1 delete box checkbox
  ///
  /// In en, this message translates to:
  /// **'Also delete for {name}'**
  String messageDeleteAlsoFor(String name);

  /// Delete box red button and menu row
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get messageDeleteConfirm;

  /// Group delete box checkbox
  ///
  /// In en, this message translates to:
  /// **'Delete for all members'**
  String get messageDeleteForAllMembers;

  /// Delete box note under the question, media messages
  ///
  /// In en, this message translates to:
  /// **'Forwarded copies and copies saved outside SIS won\'t be deleted.'**
  String get messageDeleteMediaNote;

  /// Notice when the server refuses delete for everyone after the time limit
  ///
  /// In en, this message translates to:
  /// **'Too late: {hours} hours have passed'**
  String messageDeleteTooLate(int hours);

  /// Close group confirm card title
  ///
  /// In en, this message translates to:
  /// **'Close group?'**
  String get groupCloseTitle;

  /// Close group confirm card text
  ///
  /// In en, this message translates to:
  /// **'Closing this group will remove all members, including you. Nobody can write in it again. This can\'t be undone.'**
  String get groupCloseBody;

  /// Red button of the close group confirm card and of the group info page
  ///
  /// In en, this message translates to:
  /// **'Close group'**
  String get groupCloseAction;

  /// Extra red line in the close box of the Debug group
  ///
  /// In en, this message translates to:
  /// **'Testers send their feedback to this group. If you close it, they can\'t send feedback here again.'**
  String get groupCloseDebugWarning;

  /// Footer of a closed group, instead of the composer
  ///
  /// In en, this message translates to:
  /// **'This group was closed by {name}'**
  String composerGroupClosed(String name);

  /// Bar instead of the composer in a closed group, while the closer's name loads or if it failed
  ///
  /// In en, this message translates to:
  /// **'This group was closed'**
  String get composerGroupClosedNoName;

  /// Group event line when an admin closes the group
  ///
  /// In en, this message translates to:
  /// **'{name} closed the group'**
  String eventClosed(String name);

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Could not check this person\'s encryption keys. Try again.'**
  String get failPeerKeysCheck;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Not sent. This person\'s SIS is too old to open this kind of message. Send it again after they update SIS.'**
  String get failPeerAppOld;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Not sent. This person can\'t receive locked messages right now. Try again after they open SIS.'**
  String get failPeerKeysMissing;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Not sent. This person\'s security code changed. Tap the line in the chat to check it.'**
  String get failPeerKeysChanged;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Enter a name'**
  String get failNameEmpty;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'You don\'t have permission to do that.'**
  String get failDenied;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Too many searches. Try again in a little while.'**
  String get failSearchLimit;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'You have reached the sticker limit.'**
  String get failStickerLimit;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Could not create the sticker.'**
  String get failStickerCreate;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'This poll is closed.'**
  String get failPollClosed;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'This video could not be prepared.'**
  String get failVideoPrepare;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Canceled.'**
  String get failCanceled;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Location is turned off for SIS.'**
  String get failLocationOff;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Could not find your position. Check that location is on.'**
  String get failPositionNotFound;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'SIS needs your real email address. In Apple\'s sign-in choose Share My Email and try again.'**
  String get failAppleEmail;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Setting up encryption. Try again in a moment.'**
  String get failEncryptionSetup;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Could not save the encryption keys on this phone.'**
  String get failKeysSave;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Try again.'**
  String get failGeneric;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'No connection. Check your internet and try again.'**
  String get failOffline;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Something went wrong on our side. Try again.'**
  String get failServer;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Could not sign in. Try again.'**
  String get failSignIn;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Sign-in canceled.'**
  String get failSignInCanceled;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Could not save the message on this phone.'**
  String get failMessageSave;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Place search isn\'t available right now.'**
  String get failPlaceSearch;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'This file is not available.'**
  String get failFileUnavailable;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'This photo is not available.'**
  String get failPhotoUnavailable;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'That tag was just taken. Choose another one.'**
  String get failTagTaken;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'That name or tag is not allowed.'**
  String get failNameNotAllowed;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Use at least 3 characters'**
  String get failTagShort;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Use at most 20 characters'**
  String get failTagLong;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Start with a letter'**
  String get failTagStart;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Use letters, digits and _ only'**
  String get failTagChars;

  /// Error text shown to the member
  ///
  /// In en, this message translates to:
  /// **'Use at most {max} characters'**
  String failNameTooLong(int max);

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Admin Panels'**
  String get adminTitle;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Talk'**
  String get adminTalk;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Questions'**
  String get adminQuestions;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get adminTasks;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Dashboard'**
  String get adminDashboard;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Could not load. Try again.'**
  String get adminLoadFailed;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get adminRetry;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get adminRename;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get adminDelete;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Do you want to permanently delete this conversation?'**
  String get adminDeleteConfirm;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Message the manager'**
  String get adminTalkHint;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'No conversations yet. Write below to start one.'**
  String get adminTalkEmpty;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Message not sent. Your text is still here. Try again.'**
  String get adminSendFailed;

  /// Admin panels Talk pin text
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get adminTalkPin;

  /// Admin panels Talk pin text
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get adminTalkUnpin;

  /// Admin panels Talk pin text
  ///
  /// In en, this message translates to:
  /// **'Pinned'**
  String get adminTalkPinned;

  /// Admin panels Talk pin text
  ///
  /// In en, this message translates to:
  /// **'Could not pin. Try again.'**
  String get adminTalkPinFailed;

  /// Admin panels Talk rename text
  ///
  /// In en, this message translates to:
  /// **'Rename conversation'**
  String get adminTalkRenameTitle;

  /// Admin panels Talk rename text
  ///
  /// In en, this message translates to:
  /// **'Conversation name'**
  String get adminTalkRenameHint;

  /// Admin panels Talk rename text
  ///
  /// In en, this message translates to:
  /// **'Write the name on one line'**
  String get adminTalkRenameOneLine;

  /// Admin panels Talk rename text
  ///
  /// In en, this message translates to:
  /// **'Name not changed. Your computer did not accept it.'**
  String get adminTalkRenameRejected;

  /// Admin panels Talk rename text
  ///
  /// In en, this message translates to:
  /// **'Could not rename. Try again.'**
  String get adminTalkRenameFailed;

  /// Admin panels Talk pin text
  ///
  /// In en, this message translates to:
  /// **'Could not unpin. Try again.'**
  String get adminTalkUnpinFailed;

  /// Admin panels Talk done button
  ///
  /// In en, this message translates to:
  /// **'Reopen'**
  String get adminTalkReopen;

  /// Admin panels Talk done text
  ///
  /// In en, this message translates to:
  /// **'Could not mark as done. Try again.'**
  String get adminTalkDoneFailed;

  /// Admin panels Talk done text
  ///
  /// In en, this message translates to:
  /// **'Could not reopen. Try again.'**
  String get adminTalkReopenFailed;

  /// Admin dashboard switch text
  ///
  /// In en, this message translates to:
  /// **'Could not change the mode. Try again.'**
  String get adminSwitchFailed;

  /// Admin dashboard switch name
  ///
  /// In en, this message translates to:
  /// **'Eco Mode'**
  String get adminDashEco;

  /// Admin dashboard switch name
  ///
  /// In en, this message translates to:
  /// **'Focus'**
  String get adminDashFocus;

  /// Admin dashboard switch name
  ///
  /// In en, this message translates to:
  /// **'Ultra Focus'**
  String get adminDashUltra;

  /// Admin panels Talk: heading of the list of finished conversations
  ///
  /// In en, this message translates to:
  /// **'Done ({count})'**
  String adminTalkDoneSection(int count);

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get adminRecommended;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Other (write your own answer)'**
  String get adminOther;

  /// Admin panels Talk: button that marks a conversation as done
  ///
  /// In en, this message translates to:
  /// **'Mark as done'**
  String get adminTalkMarkDone;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get adminDone;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Send} other{Send ({count})}}'**
  String adminSend(int count);

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Sent, not read yet'**
  String get adminWaiting;

  /// Admin question page top bar: position
  ///
  /// In en, this message translates to:
  /// **'{i} of {n}'**
  String adminQuestionPosition(int i, int n);

  /// Admin panels, decided question page
  ///
  /// In en, this message translates to:
  /// **'Your answer'**
  String get adminQuestionYourAnswer;

  /// Admin panels, decided question page
  ///
  /// In en, this message translates to:
  /// **'Closed without an answer'**
  String get adminQuestionClosedNoAnswer;

  /// Admin question pages: the conversation of the question no longer exists
  ///
  /// In en, this message translates to:
  /// **'Talk: deleted conversation'**
  String get adminQuestionTalkDeleted;

  /// Admin question page: heading of the why box
  ///
  /// In en, this message translates to:
  /// **'Why we ask'**
  String get adminQuestionWhy;

  /// Admin question page: save a written answer
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get adminSave;

  /// Admin question page: placeholder of the write box
  ///
  /// In en, this message translates to:
  /// **'Write your answer'**
  String get adminWriteAnswer;

  /// Admin questions: headline of the last page
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{Question answered} other{All {n} questions answered}}'**
  String adminAllAnsweredTitle(int n);

  /// Admin questions: headline of the last page when some questions are not answered
  ///
  /// In en, this message translates to:
  /// **'{a} of {n, plural, =1{1 question} other{{n} questions}} answered'**
  String adminSomeAnsweredTitle(int a, int n);

  /// Admin questions: hint on the last page
  ///
  /// In en, this message translates to:
  /// **'Swipe right to go back and change an answer.'**
  String get adminAllAnsweredHint;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Talk about this'**
  String get adminTalkAbout;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'No open questions'**
  String get adminQuestionsEmpty;

  /// Label on an admin question card: the Talk conversation it came from
  ///
  /// In en, this message translates to:
  /// **'From {conv}'**
  String adminQuestionFromLabel(String conv);

  /// Count of open questions on an admin question group header
  ///
  /// In en, this message translates to:
  /// **'{n} to answer'**
  String adminQuestionCountText(int n);

  /// Admin question group header: everything of the group is sent
  ///
  /// In en, this message translates to:
  /// **'Sent'**
  String get adminQuestionsSent;

  /// Admin questions end page: heading of the topics with unsent answers
  ///
  /// In en, this message translates to:
  /// **'Not sent yet'**
  String get adminQuestionsNotSentYet;

  /// Admin question group header: every question answered, not sent yet
  ///
  /// In en, this message translates to:
  /// **'Ready to send'**
  String get adminQuestionsReadyToSend;

  /// Screen reader name of a group button with the send arrow: group, questions, answers not sent yet
  ///
  /// In en, this message translates to:
  /// **'{group, select, urgent{Urgent} job{Job waiting} noRush{No rush} other{All}}, {q, plural, =1{1 question} other{{q} questions}}, {n, plural, =1{1 answer not sent yet} other{{n} answers not sent yet}}'**
  String adminQuestionsDraftA11y(String group, int q, int n);

  /// Admin questions end page title: every answer of the round was sent
  ///
  /// In en, this message translates to:
  /// **'{s, plural, =1{Answer sent} other{All answers sent}}'**
  String adminQuestionsAllSent(int s);

  /// Admin questions end page: line when everything is sent
  ///
  /// In en, this message translates to:
  /// **'Nothing else to answer here.'**
  String get adminEndNothingElse;

  /// Admin questions end page title: some sent, others open
  ///
  /// In en, this message translates to:
  /// **'{s, plural, =1{1 answer sent} other{{s} answers sent}}'**
  String adminEndAnswersSent(int s);

  /// Admin questions end page line: some sent, others open
  ///
  /// In en, this message translates to:
  /// **'{o, plural, =1{1 question is still open. Swipe right to go back and answer it.} other{{o} questions are still open. Swipe right to go back and answer them.}}'**
  String adminEndStillOpen(int o);

  /// Admin questions end page line: nothing answered
  ///
  /// In en, this message translates to:
  /// **'Nothing sent yet. Swipe right to go back and answer.'**
  String get adminEndNothingSent;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Manager'**
  String get adminBoxM;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'AI Control'**
  String get adminBoxC;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Support'**
  String get adminBoxS;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Based on'**
  String get adminBasis;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Go'**
  String get adminGo;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get adminDiscard;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Decision saved'**
  String get adminDecided;

  /// Admin tasks, Your go: nothing to decide
  ///
  /// In en, this message translates to:
  /// **'Nothing waits for you'**
  String get adminTasksEmpty;

  /// Admin tasks: button of the part that waits for the owner
  ///
  /// In en, this message translates to:
  /// **'Waits for you {n}'**
  String adminTasksWaitYou(int n);

  /// Admin tasks: button of the part with all other tasks
  ///
  /// In en, this message translates to:
  /// **'Other tasks {n}'**
  String adminTasksOther(int n);

  /// Admin tasks, All tasks: the list is empty
  ///
  /// In en, this message translates to:
  /// **'No other tasks'**
  String get adminTasksAllEmpty;

  /// Admin tasks: small line under the title of a group with Go or Discard
  ///
  /// In en, this message translates to:
  /// **'Tap a task, then Go or Discard'**
  String get adminTasksGoLine;

  /// Admin tasks, Your go: group title, who proposed the tasks
  ///
  /// In en, this message translates to:
  /// **'From {who}'**
  String adminTasksFrom(String who);

  /// Admin tasks: button under a long group
  ///
  /// In en, this message translates to:
  /// **'Show all {n}'**
  String adminTasksShowAll(int n);

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Cards'**
  String get adminCards;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'No cards yet'**
  String get adminCardsEmpty;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'No cards found'**
  String get adminCardsNoMatch;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Search cards'**
  String get adminCardsSearch;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get adminCardsAll;

  /// Admin panels, Cards tab: filter button label and tooltip
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get adminCardsFilters;

  /// Admin panels, Cards tab: filter button screen reader label when filters are on
  ///
  /// In en, this message translates to:
  /// **'Filters, {count} on'**
  String adminCardsFiltersOn(int count);

  /// Admin panels, Cards tab: filter sheet title
  ///
  /// In en, this message translates to:
  /// **'Filters'**
  String get adminCardsFiltersTitle;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get adminCardsActive;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Proposed'**
  String get adminCardsProposed;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Rule'**
  String get adminCardsRule;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'App'**
  String get adminCardsApp;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Applies to'**
  String get adminCardApplies;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Area'**
  String get adminCardArea;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'When'**
  String get adminCardWhen;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Your words'**
  String get adminCardWords;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Allows'**
  String get adminCardAllows;

  /// Admin panels, Cards tab text
  ///
  /// In en, this message translates to:
  /// **'Forbids'**
  String get adminCardForbids;

  /// Dashboard, AI usage limits section: title
  ///
  /// In en, this message translates to:
  /// **'AI usage limits'**
  String get adminDashUsage;

  /// Dashboard, AI usage limits section: title of the 5-hour row
  ///
  /// In en, this message translates to:
  /// **'5-hour limit'**
  String get adminDashUsageSession;

  /// Dashboard, AI usage limits section: title of the weekly row
  ///
  /// In en, this message translates to:
  /// **'Weekly limit'**
  String get adminDashUsageWeek;

  /// Dashboard, AI usage limits section: title of the spend row
  ///
  /// In en, this message translates to:
  /// **'Spend limit'**
  String get adminDashUsageSpend;

  /// Dashboard, AI usage limits section: row subtitle with percent used and reset time
  ///
  /// In en, this message translates to:
  /// **'{percent}% used · resets {time}'**
  String adminDashUsageLine(int percent, String time);

  /// Dashboard, AI usage limits section: screen-reader label of the 5-hour row
  ///
  /// In en, this message translates to:
  /// **'5-hour limit: {percent}% used, resets {time}'**
  String adminDashUsageSessionA11y(int percent, String time);

  /// Dashboard, AI usage limits section: screen-reader label of the weekly row
  ///
  /// In en, this message translates to:
  /// **'Weekly limit: {percent}% used, resets {time}'**
  String adminDashUsageWeekA11y(int percent, String time);

  /// Dashboard, AI usage limits section: screen-reader label of the spend row
  ///
  /// In en, this message translates to:
  /// **'Spend limit: {percent}% used, resets {time}'**
  String adminDashUsageSpendA11y(int percent, String time);

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Context size'**
  String get adminDashContext;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Running now'**
  String get adminDashWorking;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Computer load'**
  String get adminDashComputer;

  /// Admin panels: connection icon, direct
  ///
  /// In en, this message translates to:
  /// **'Connected directly to your computer'**
  String get adminConnDirect;

  /// Admin panels: connection icon, cloud
  ///
  /// In en, this message translates to:
  /// **'Connected through the cloud server'**
  String get adminConnCloud;

  /// Admin questions filter chip
  ///
  /// In en, this message translates to:
  /// **'Urgent {n}'**
  String adminQuestionsUrgent(int n);

  /// Admin questions filter chip
  ///
  /// In en, this message translates to:
  /// **'Job waiting {n}'**
  String adminQuestionsJobWaiting(int n);

  /// Admin questions filter chip
  ///
  /// In en, this message translates to:
  /// **'No rush {n}'**
  String adminQuestionsNoRush(int n);

  /// Admin questions filter chip
  ///
  /// In en, this message translates to:
  /// **'All {n}'**
  String adminQuestionsAll(int n);

  /// Admin questions: empty Urgent group
  ///
  /// In en, this message translates to:
  /// **'No urgent questions'**
  String get adminQuestionsUrgentEmpty;

  /// Admin questions: empty Job waiting group
  ///
  /// In en, this message translates to:
  /// **'No job is waiting for your answer'**
  String get adminQuestionsJobEmpty;

  /// Admin questions: empty No rush group
  ///
  /// In en, this message translates to:
  /// **'No questions that can wait'**
  String get adminQuestionsNoRushEmpty;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'Your review'**
  String get adminDashTasksWaitYou;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'You look, answer or do a step'**
  String get adminDashTasksWaitYouLine;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'Tester review'**
  String get adminDashTasksTesters;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'Testers try it on their phones'**
  String get adminDashTasksTestersLine;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'Human designer'**
  String get adminDashTasksDesigner;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'Waits for the human designer\'s drawing or answer'**
  String get adminDashTasksDesignerLine;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get adminDashTasksWorking;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'Being built or tested now'**
  String get adminDashTasksWorkingLine;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get adminDashTasksReady;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'Goes out with the next release'**
  String get adminDashTasksReadyLine;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'Not started'**
  String get adminDashTasksNotStarted;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'Waits for its turn to start'**
  String get adminDashTasksNotStartedLine;

  /// Admin tasks, All tasks: group title
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get adminDashTasksLater;

  /// Admin tasks, All tasks: small line under the group title
  ///
  /// In en, this message translates to:
  /// **'Waits for a date or another task'**
  String get adminDashTasksLaterLine;

  /// Admin tasks, task details page title
  ///
  /// In en, this message translates to:
  /// **'Task details'**
  String get adminDashTaskDetails;

  /// Task details page heading
  ///
  /// In en, this message translates to:
  /// **'What it is'**
  String get adminDashTaskWhat;

  /// Task details page heading, task that waits for the owner
  ///
  /// In en, this message translates to:
  /// **'What you need to do'**
  String get adminDashTaskToDo;

  /// Task details page heading
  ///
  /// In en, this message translates to:
  /// **'What it waits for'**
  String get adminDashTaskWaitsFor;

  /// Admin tasks, title of the card with the open to-do lists
  ///
  /// In en, this message translates to:
  /// **'To-do lists'**
  String get adminDashTodo;

  /// Admin tasks, small line under the to-do lists title
  ///
  /// In en, this message translates to:
  /// **'Small steps being done right now'**
  String get adminDashTodoLine;

  /// Admin tasks, tasks the computer did not send
  ///
  /// In en, this message translates to:
  /// **'{n} more on the computer'**
  String adminDashTasksMore(int n);

  /// Admin panels: screen-reader label of the connection icon while the first check runs
  ///
  /// In en, this message translates to:
  /// **'Connecting'**
  String get adminConnConnecting;

  /// Admin panels: screen-reader label of the connection icon when the last check failed
  ///
  /// In en, this message translates to:
  /// **'No connection to your computer. Nobody there can read a new message now.'**
  String get adminConnOffline;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Nothing open'**
  String get adminDashEmpty;

  /// Dashboard, Running now row: screen-reader state word for a working agent
  ///
  /// In en, this message translates to:
  /// **'running'**
  String get adminDashWorkStateRunning;

  /// Dashboard, Running now row: screen-reader state word for an agent waiting on a command
  ///
  /// In en, this message translates to:
  /// **'running a command'**
  String get adminDashWorkStateShell;

  /// Dashboard, Running now row: screen-reader state word for an agent that sent no news for a while
  ///
  /// In en, this message translates to:
  /// **'not responding'**
  String get adminDashWorkStateStale;

  /// Dashboard, Running now row: screen-reader state word when the computer sent no state
  ///
  /// In en, this message translates to:
  /// **'state unknown'**
  String get adminDashWorkStateUnknown;

  /// Dashboard, Running now row: screen-reader label, the state and the name of who started this agent
  ///
  /// In en, this message translates to:
  /// **'{state}, started by {caller}'**
  String adminDashWorkCalledBy(String state, String caller);

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Link this phone'**
  String get adminLinkTitle;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Compare this code with the one in the Questions panel on your computer. If they match, tap Matches.'**
  String get adminLinkBody;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Matches'**
  String get adminLinkButton;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'You can link this phone only at your computer.'**
  String get adminLinkStatusIdle;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Waiting for your computer to confirm…'**
  String get adminLinkStatusWorking;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'This phone is linked'**
  String get adminLinkStatusDone;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Could not link this phone. Try again.'**
  String get adminLinkStatusFailed;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'The code changed. Check the new code at your computer before you tap Matches.'**
  String get adminLinkCodeChanged;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Unlock your phone to open Admin Panels'**
  String get adminUnlockReason;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'To open Admin Panels, set a screen lock (PIN, pattern, fingerprint or face) in your phone\'s Settings, then come back.'**
  String get adminUnlockNoLock;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Admin Panels stay closed. Unlock your phone to see them.'**
  String get adminUnlockCancelled;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get adminUnlockRetry;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Only the latest messages are shown here.'**
  String get adminTalkTruncated;

  /// Admin panels Talk: loading line while the computer sends a conversation's older messages
  ///
  /// In en, this message translates to:
  /// **'Loading older messages…'**
  String get adminTalkHistoryLoading;

  /// Admin panels Talk: hint when the computer could not send the whole conversation
  ///
  /// In en, this message translates to:
  /// **'Older messages are not available.'**
  String get adminTalkOlderMissing;

  /// Admin panels Questions: button that opens a Talk conversation about the question
  ///
  /// In en, this message translates to:
  /// **'Talk in the Box'**
  String get adminQuestionTalkInBox;

  /// Admin panels Questions: notice when Talk in the Box was not sent
  ///
  /// In en, this message translates to:
  /// **'Could not start the conversation. Try again.'**
  String get adminQuestionTalkFailed;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Sending'**
  String get adminAnswerSending;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Not sent'**
  String get adminAnswerNotSent;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Resend'**
  String get adminAnswerRetry;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Not sent yet. Your computer may be off.'**
  String get adminAnswerNotSentYet;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Send as a new conversation'**
  String get adminAnswerNewConversation;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'This conversation was deleted on your computer.'**
  String get adminReasonConvMissing;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'This was already answered or closed on your computer.'**
  String get adminReasonNotOpen;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'You can answer this only at your computer.'**
  String get adminReasonDeskOnly;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'This item no longer exists on your computer.'**
  String get adminReasonUnknownItem;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'Something went wrong. Try again.'**
  String get adminReasonGeneric;

  /// Admin panels screen text
  ///
  /// In en, this message translates to:
  /// **'No fresh status from your computer. It may be off or asleep.'**
  String get adminDashboardStale;

  /// Title of the per-chat notification settings page
  ///
  /// In en, this message translates to:
  /// **'Chat settings'**
  String get chatSettingsTitle;

  /// Note under the grey Sound and Vibration rows while the chat is muted (Android)
  ///
  /// In en, this message translates to:
  /// **'Sound and vibration are off while this chat is muted.'**
  String get chatMutedSoundVibrationNote;

  /// Note under the grey Sound row while the chat is muted (iPhone)
  ///
  /// In en, this message translates to:
  /// **'Sound is off while this chat is muted.'**
  String get chatMutedSoundNote;

  /// Small line under the Default choice of the Sound and Vibration sheets
  ///
  /// In en, this message translates to:
  /// **'Follows your notification settings'**
  String get alertChoiceDefaultHint;

  /// Invite by link: Page title; also the row name in Group settings (Q71)
  ///
  /// In en, this message translates to:
  /// **'Invite link'**
  String get groupInviteTitle;

  /// Invite by link: Line above the link
  ///
  /// In en, this message translates to:
  /// **'Only accounts invited to SIS can join with this link.'**
  String get groupInviteHelp;

  /// Invite by link: Row name; also the sheet title
  ///
  /// In en, this message translates to:
  /// **'Time limit'**
  String get groupInviteTimeLimit;

  /// Invite by link: Choice and row value
  ///
  /// In en, this message translates to:
  /// **'No limit'**
  String get groupInviteNoLimit;

  /// Invite by link: Choices 1, 7, 30
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 day} other{{count} days}}'**
  String groupInviteDays(int count);

  /// Invite by link: Note above Save
  ///
  /// In en, this message translates to:
  /// **'The time starts when you save.'**
  String get groupInviteTimeNote;

  /// Invite by link: Line under the time row
  ///
  /// In en, this message translates to:
  /// **'Works until {date}, {time}.'**
  String groupInviteValidUntil(String date, String time);

  /// Invite by link: Row
  ///
  /// In en, this message translates to:
  /// **'Share link'**
  String get groupInviteShare;

  /// Invite by link: Row
  ///
  /// In en, this message translates to:
  /// **'Reset link'**
  String get groupInviteReset;

  /// Invite by link: Red row under Reset link, admins only
  ///
  /// In en, this message translates to:
  /// **'Turn off link'**
  String get groupInviteTurnOff;

  /// Invite by link: Toast after reset
  ///
  /// In en, this message translates to:
  /// **'Link reset'**
  String get groupInviteResetDone;

  /// Invite by link: Toast after turn off
  ///
  /// In en, this message translates to:
  /// **'Link turned off'**
  String get groupInviteTurnedOff;

  /// Invite by link: Confirm title
  ///
  /// In en, this message translates to:
  /// **'Reset link?'**
  String get groupInviteResetTitle;

  /// Invite by link: Confirm text
  ///
  /// In en, this message translates to:
  /// **'The old link will stop working. A new link is made with the same time limit, and the time starts again.'**
  String get groupInviteResetBody;

  /// Invite by link: Confirm title
  ///
  /// In en, this message translates to:
  /// **'Turn off link?'**
  String get groupInviteTurnOffTitle;

  /// Invite by link: Confirm text
  ///
  /// In en, this message translates to:
  /// **'No one can join with this link anymore. You can create a new link later.'**
  String get groupInviteTurnOffBody;

  /// Invite by link: Red button
  ///
  /// In en, this message translates to:
  /// **'Turn off'**
  String get groupInviteTurnOffAction;

  /// Invite by link: Empty title
  ///
  /// In en, this message translates to:
  /// **'No link yet'**
  String get groupInviteNoneTitle;

  /// Invite by link: Empty text
  ///
  /// In en, this message translates to:
  /// **'Create a link and share it with accounts invited to SIS.'**
  String get groupInviteNoneBody;

  /// Invite by link: Button
  ///
  /// In en, this message translates to:
  /// **'Create link'**
  String get groupInviteCreate;

  /// Invite by link: Line under the grey link
  ///
  /// In en, this message translates to:
  /// **'Expired · No one can join with this link anymore.'**
  String get groupInviteExpiredNote;

  /// Invite by link: Button
  ///
  /// In en, this message translates to:
  /// **'Create new link'**
  String get groupInviteCreateNew;

  /// Invite by link: Red box (old link and time kept)
  ///
  /// In en, this message translates to:
  /// **'Could not save the change. The current link has not changed.'**
  String get groupInviteSaveFailed;

  /// Invite by link: Red box (copy and share work; time and reset grey)
  ///
  /// In en, this message translates to:
  /// **'No internet connection. You can copy and share the link, but you can\'t change it now.'**
  String get groupInviteOffline;

  /// Invite by link: Empty text
  ///
  /// In en, this message translates to:
  /// **'Connect to the internet to create a link.'**
  String get groupInviteNoneOfflineBody;

  /// Invite by link: Red box; offline page title
  ///
  /// In en, this message translates to:
  /// **'No internet connection'**
  String get inviteNoInternet;

  /// Invite by link: Text sent with the link to other apps; no group name
  ///
  /// In en, this message translates to:
  /// **'SIS group invite. In SIS, choose Join with a link and paste this link: {link}'**
  String groupInviteShareText(String link);

  /// Invite by link: Menu row and page title
  ///
  /// In en, this message translates to:
  /// **'Join with a link'**
  String get joinLinkTitle;

  /// Invite by link: Text field hint
  ///
  /// In en, this message translates to:
  /// **'Paste the invite link'**
  String get joinLinkHint;

  /// Invite by link: Help under the field
  ///
  /// In en, this message translates to:
  /// **'Ask a group admin for the invite link, then paste it here.'**
  String get joinLinkHelp;

  /// Invite by link: Small button in the field
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get commonPaste;

  /// Invite by link: Field error: the text is not a SIS invite link (checked on the phone)
  ///
  /// In en, this message translates to:
  /// **'This is not a SIS invite link. Check it and try again.'**
  String get joinLinkNotInvite;

  /// Invite by link: Error: too many tries
  ///
  /// In en, this message translates to:
  /// **'Too many tries. Try again later.'**
  String get joinLinkTooManyTries;

  /// Invite by link: Error when offline
  ///
  /// In en, this message translates to:
  /// **'No internet connection. Connect and try again.'**
  String get joinLinkOffline;

  /// Invite by link: Page title
  ///
  /// In en, this message translates to:
  /// **'Link can\'t be used'**
  String get inviteInvalidPageTitle;

  /// Invite by link: Title (one screen for expired, reset, turned off and unknown links; Q79)
  ///
  /// In en, this message translates to:
  /// **'This invite link is not valid'**
  String get inviteInvalidTitle;

  /// Invite by link: Text
  ///
  /// In en, this message translates to:
  /// **'It may have expired, or an admin may have reset or turned it off.'**
  String get inviteInvalidBody;

  /// Invite by link: Page title and button
  ///
  /// In en, this message translates to:
  /// **'Join group'**
  String get inviteJoinGroup;

  /// Invite by link: Line when the group switch is off (Q-M-00302)
  ///
  /// In en, this message translates to:
  /// **'New members can\'t see earlier messages.'**
  String get inviteJoinNoHistory;

  /// Invite by link: Status line
  ///
  /// In en, this message translates to:
  /// **'Joining the group…'**
  String get inviteJoiningStatus;

  /// Invite by link: Locked button
  ///
  /// In en, this message translates to:
  /// **'Joining…'**
  String get inviteJoining;

  /// Invite by link: Red box
  ///
  /// In en, this message translates to:
  /// **'Could not join the group. Try again.'**
  String get inviteJoinFailed;

  /// Invite by link: Text
  ///
  /// In en, this message translates to:
  /// **'You need the internet to join the group.'**
  String get inviteJoinOfflineBody;

  /// Invite by link: Red box
  ///
  /// In en, this message translates to:
  /// **'You have not joined yet.'**
  String get inviteJoinNotDone;

  /// Invite by link: Toast after joining
  ///
  /// In en, this message translates to:
  /// **'You joined the group'**
  String get inviteJoinedToast;

  /// Invite by link: Group system line, seen by all members
  ///
  /// In en, this message translates to:
  /// **'{name} joined the group via invite link'**
  String eventJoinedByLink(String name);

  /// Invite by link: Page title
  ///
  /// In en, this message translates to:
  /// **'Already a member'**
  String get inviteAlreadyTitle;

  /// Invite by link: Text
  ///
  /// In en, this message translates to:
  /// **'You are already in this group.'**
  String get inviteAlreadyBody;

  /// Invite by link: Button
  ///
  /// In en, this message translates to:
  /// **'Go to group'**
  String get inviteOpenGroup;

  /// Invite by link: Text
  ///
  /// In en, this message translates to:
  /// **'No one can join it anymore.'**
  String get inviteClosedBody;

  /// Invite by link: Page title
  ///
  /// In en, this message translates to:
  /// **'You were removed'**
  String get inviteRemovedTitle;

  /// Invite by link: Refusal text (Q-M-00319)
  ///
  /// In en, this message translates to:
  /// **'Only a group admin can add you back.'**
  String get inviteRemovedBody;

  /// No description provided for @messageShowMore.
  ///
  /// In en, this message translates to:
  /// **'Show more'**
  String get messageShowMore;

  /// No description provided for @messageShowLess.
  ///
  /// In en, this message translates to:
  /// **'Show less'**
  String get messageShowLess;

  /// Preview viewer top bar: closes the preview (copy-lead final)
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get adminPreviewClose;

  /// Preview viewer top bar: fixed label (copy-lead final)
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get adminPreviewTitle;

  /// Design preview: sends the marks of one finished subject (copy-lead pending)
  ///
  /// In en, this message translates to:
  /// **'Send marks: {name}'**
  String adminMarksSend(String name);

  /// Admin panels design marks / preview (copy-lead)
  ///
  /// In en, this message translates to:
  /// **'Marks sent: {name}'**
  String adminMarksSent(String name);

  /// Admin panels design marks / preview (copy-lead)
  ///
  /// In en, this message translates to:
  /// **'Sending marks: {name}'**
  String adminMarksSending(String name);

  /// Admin panels design marks / preview (copy-lead)
  ///
  /// In en, this message translates to:
  /// **'Marks not sent: {name}'**
  String adminMarksNotSent(String name);

  /// Admin panels design marks / preview (copy-lead)
  ///
  /// In en, this message translates to:
  /// **'The preview stopped working. Open it again.'**
  String get adminPreviewStopped;

  /// Admin panels design marks / preview (copy-lead)
  ///
  /// In en, this message translates to:
  /// **'It waited more than 29 days. Tap Resend to send it now.'**
  String get adminReasonTooOld;

  /// Admin panels design marks / preview (copy-lead)
  ///
  /// In en, this message translates to:
  /// **'Your computer doesn\'t know this conversation.'**
  String get adminReasonBadConv;

  /// Preview viewer: the preview is broken or too big (copy-lead final)
  ///
  /// In en, this message translates to:
  /// **'This preview could not be opened. Close it and open it again.'**
  String get adminPreviewError;

  /// Admin Panels bottom bar: the tab that lists live mocks (copy-lead final)
  ///
  /// In en, this message translates to:
  /// **'Mocks'**
  String get adminMockTab;

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Being changed {n}'**
  String adminMockChangingCount(int n);

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Approved {n}'**
  String adminMockApprovedCount(int n);

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'{group}, {n, plural, =1{1 mock} other{{n} mocks}}'**
  String adminMockGroupA11y(String group, int n);

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 mock} other{{n} mocks}}'**
  String adminMockCount(int n);

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'{state} · {date} · {mockId}'**
  String adminMockRowState(String state, String date, String mockId);

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'To check'**
  String get adminMockStateToCheck;

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Being changed'**
  String get adminMockStateChanging;

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'{name}, {state}, {date}, {mockId}'**
  String adminMockRowA11y(
    String name,
    String state,
    String date,
    String mockId,
  );

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Not opened yet'**
  String get adminMockNewA11y;

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Nothing is being changed'**
  String get adminMockChangingEmpty;

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Waiting for the direct connection'**
  String get adminMockFileWaits;

  /// Mocks page
  ///
  /// In en, this message translates to:
  /// **'Not on your computer'**
  String get adminMockFileGone;

  /// Talk page
  ///
  /// In en, this message translates to:
  /// **'Waiting for the direct connection. Downloads by itself.'**
  String get adminTalkFileWaits;

  /// Talk page
  ///
  /// In en, this message translates to:
  /// **'No direct connection'**
  String get adminTalkFileWaitsTap;

  /// Talk page
  ///
  /// In en, this message translates to:
  /// **'No longer on your computer. Ask for it again in Talk.'**
  String get adminTalkFileGone;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'No direct connection'**
  String get adminConnNoDirect;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'This phone has no key for it yet. It gets one by itself.'**
  String get adminConnWhyNoKey;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'The last tries failed. The next one starts within 5 minutes.'**
  String get adminConnWhyResting;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'The phone cannot find your computer. Check that Tailscale is on.'**
  String get adminConnWhyName;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'Your computer did not answer in time. Check that Tailscale is on.'**
  String get adminConnWhyNoAnswer;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'Your computer did not accept the key. The phone gets a new one by itself.'**
  String get adminConnWhyRefused;

  /// Connection sheet
  ///
  /// In en, this message translates to:
  /// **'Last try: {reason}, {time}'**
  String adminConnLastTry(String reason, String time);

  /// Connection sheet: reason of the last try
  ///
  /// In en, this message translates to:
  /// **'no key yet'**
  String get adminConnTryNoKey;

  /// Connection sheet: reason of the last try
  ///
  /// In en, this message translates to:
  /// **'key expired'**
  String get adminConnTryExpired;

  /// Connection sheet: reason of the last try
  ///
  /// In en, this message translates to:
  /// **'computer name not found'**
  String get adminConnTryName;

  /// Connection sheet: reason of the last try
  ///
  /// In en, this message translates to:
  /// **'no answer in time'**
  String get adminConnTryNoAnswer;

  /// Connection sheet: reason of the last try
  ///
  /// In en, this message translates to:
  /// **'security check failed'**
  String get adminConnTrySecurity;

  /// Connection sheet: reason of the last try
  ///
  /// In en, this message translates to:
  /// **'refused by the computer'**
  String get adminConnTryRefused;

  /// Chat sheet title over a mock
  ///
  /// In en, this message translates to:
  /// **'{name} · {mockId}'**
  String adminMockSheetTitle(String name, String mockId);

  /// Name of one live mock, n is its number as 5 digits, e.g. 00001 (owner Q-M-00518)
  ///
  /// In en, this message translates to:
  /// **'Mock-M-{n}'**
  String adminMockLabel(String n);

  /// Talk: the button under a mock message that opens that mock (copy-lead final)
  ///
  /// In en, this message translates to:
  /// **'Open mock'**
  String get adminMockOpen;

  /// Screen-reader label of the Open mock button
  ///
  /// In en, this message translates to:
  /// **'Open {mockName}'**
  String adminMockOpenA11y(String mockName);

  /// Mock tab: shown when no mock is stored
  ///
  /// In en, this message translates to:
  /// **'No mocks yet'**
  String get adminMockEmpty;

  /// Admin panels, Mock tab text
  ///
  /// In en, this message translates to:
  /// **'To check {count}'**
  String adminMockToCheckCount(int count);

  /// Admin panels, Mock tab text
  ///
  /// In en, this message translates to:
  /// **'Nothing to check'**
  String get adminMockToCheckEmpty;

  /// Admin panels, Mock tab text
  ///
  /// In en, this message translates to:
  /// **'No approved mocks yet'**
  String get adminMockApprovedEmpty;

  /// Admin panels, Talk text
  ///
  /// In en, this message translates to:
  /// **'About {name} v{version} · {mockId}'**
  String adminTalkAboutChip(String mockId, String name, int version);

  /// Admin panels, Talk text
  ///
  /// In en, this message translates to:
  /// **'About {name} · {mockId}'**
  String adminTalkAboutChipNoVersion(String mockId, String name);

  /// Admin panels, Talk text
  ///
  /// In en, this message translates to:
  /// **'Send without {name}'**
  String adminTalkAboutRemove(String name);

  /// Admin panels, Talk text
  ///
  /// In en, this message translates to:
  /// **'About {name} · {mockId}'**
  String adminTalkAboutLine(String mockId, String name);

  /// Open mock: short line when a newer version replaced it
  ///
  /// In en, this message translates to:
  /// **'Mock updated'**
  String get adminMockUpdated;

  /// Open mock: short line when an update failed and the old version stays
  ///
  /// In en, this message translates to:
  /// **'Mock not updated. The old version is still here.'**
  String get adminMockUpdateFailed;

  /// Open mock: button that opens the Talk conversation of this mock (also its tooltip)
  ///
  /// In en, this message translates to:
  /// **'Talk'**
  String get adminMockTalk;

  /// Open mock: screen-reader label of the Talk button
  ///
  /// In en, this message translates to:
  /// **'Open the conversation about this mock'**
  String get adminMockTalkA11y;

  /// Mock viewer: top bar button to approve the version
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get adminMockApprove;

  /// Mock viewer: quiet mark shown after approving
  ///
  /// In en, this message translates to:
  /// **'Approved'**
  String get adminMockApproved;

  /// Mock viewer: screen reader label of the Approve button
  ///
  /// In en, this message translates to:
  /// **'Approve this version'**
  String get adminMockApproveA11y;

  /// Mock viewer: screen reader label of the Approved mark
  ///
  /// In en, this message translates to:
  /// **'This version is approved'**
  String get adminMockApprovedA11y;

  /// Mock viewer: notice when sending the approval failed
  ///
  /// In en, this message translates to:
  /// **'Approval not sent. Tap Approve to try again.'**
  String get adminMockApproveNotSent;

  /// Mock tab: button that takes back a just-made approval
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get adminMockUndo;

  /// Mock menu: take back an earlier approval
  ///
  /// In en, this message translates to:
  /// **'Take back approval'**
  String get adminMockTakeBack;

  /// Bar after an approval was taken back
  ///
  /// In en, this message translates to:
  /// **'Taken back'**
  String get adminMockTakenBack;

  /// Line on an approved mock that can no longer be taken back
  ///
  /// In en, this message translates to:
  /// **'Shipping has started'**
  String get adminMockShippingStarted;

  /// Bar when the take-back could not be sent
  ///
  /// In en, this message translates to:
  /// **'Not sent. The approval still counts.'**
  String get adminMockTakeBackNotSent;

  /// Bar button to send the take-back again
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get adminMockTryAgain;

  /// Screen reader label of the row menu button of an approved mock
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get adminMockMoreA11y;

  /// Computer only: the empty side beside the chat list while no chat is open
  ///
  /// In en, this message translates to:
  /// **'Pick a chat to open it here'**
  String get desktopNoChat;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'This PC'**
  String get adminPcTitle;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'at {time}'**
  String adminPcTime(String time);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Processor'**
  String get adminPcProcessor;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get adminPcMemory;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Graphics {name}'**
  String adminPcGraphics(String name);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Disks'**
  String get adminPcDisks;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get adminPcNetwork;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Busy'**
  String get adminPcBusy;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Heat'**
  String get adminPcHeat;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Used'**
  String get adminPcUsed;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Memory {used} of {total} GB'**
  String adminPcCardMemory(String used, String total);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'warm'**
  String get adminPcWarm;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'too hot'**
  String get adminPcTooHot;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'no reading'**
  String get adminPcNoReading;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Signal {n}%'**
  String adminPcSignal(String n);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Down {down} · up {up} Mbps'**
  String adminPcSpeed(String down, String up);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Cable'**
  String get adminPcCable;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'No network'**
  String get adminPcNoNetwork;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Your computer has not sent these numbers yet.'**
  String get adminPcNotYet;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'This PC, numbers from {time}'**
  String adminPcA11yTitle(String time);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{part}, busy {n}%'**
  String adminPcA11yBusy(String part, String n);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Memory, {n}% used'**
  String adminPcA11yMemory(String n);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{part}, memory {used} of {total} gigabytes'**
  String adminPcA11yCardMemory(String part, String used, String total);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{part}, {n} degrees, {level}'**
  String adminPcA11yHeat(String part, String n, String level);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{size} disk'**
  String adminPcA11yDisk(String size);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{part}, use: no reading'**
  String adminPcA11yNoBusy(String part);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{part}, temperature: no reading'**
  String adminPcA11yNoHeat(String part);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Network {name}, signal {n}%'**
  String adminPcA11yNetwork(String name, String n);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'Download {down}, upload {up} megabits per second'**
  String adminPcA11ySpeed(String down, String up);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'normal'**
  String get adminPcLevelNormal;

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{used} of {total} GB'**
  String adminPcAmount(String used, String total);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{used} of {total} gigabytes used'**
  String adminPcA11yAmount(String used, String total);

  /// This PC box on the Admin dashboard
  ///
  /// In en, this message translates to:
  /// **'{part}, {n} degrees'**
  String adminPcA11yHeatOnly(String part, String n);

  /// Mock preview
  ///
  /// In en, this message translates to:
  /// **'Version {n} is newer.'**
  String adminMockNewer(String n);

  /// Mock preview
  ///
  /// In en, this message translates to:
  /// **'Version {n} is newer. Waiting for the direct connection.'**
  String adminMockNewerWaits(String n);

  /// Mock preview
  ///
  /// In en, this message translates to:
  /// **'Version {n} is newer. It has expired. Ask for it again in Talk.'**
  String adminMockNewerExpired(String n);

  /// Mock preview
  ///
  /// In en, this message translates to:
  /// **'Version {n} is newer. Download failed. Try again on the Mocks page.'**
  String adminMockNewerFailed(String n);

  /// Mock preview: button that opens the newer version
  ///
  /// In en, this message translates to:
  /// **'Open new version'**
  String get adminMockOpenNewer;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'tr'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'tr':
      return AppLocalizationsTr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
