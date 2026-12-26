# Architecture

The rules the code is held to. Source of truth: [DESIGN.md §3](DESIGN.md).

Pattern: **layered feature modules with Riverpod** for state and dependency
injection. Chosen over BLoC (double the boilerplate for this size) and over
hand-wired `ChangeNotifier`s (no enforceable boundaries).

```
lib/
  main.dart               bootstrap only: config → ProviderScope → App
  app/                    MaterialApp, theme (theme.dart), brand widgets
                          (brand.dart: logo, wordmark, glow), design tokens
                          (SisTokens) and shared widgets (GreyOption,
                          SisSettingsRow, DeliveryTick) that any
                          presentation/ may import, top-level routing
  l10n/                   app_en.arb, app_tr.arb and the generated
                          AppLocalizations (gen-l10n, checked in);
                          only presentation/ and app/ use it
  core/                   RuntimeConfig, Failure types, Result — no widgets, no SDKs
  data/                   SDK helpers shared by more than one feature's data/
                          layer (realtime_channels.dart) and the HTTP client of
                          all Supabase traffic (sis_http_client.dart); same rules
                          as data/
  features/<feature>/
    domain/               immutable models + repository interfaces (pure Dart)
    data/                 repository implementations — the ONLY layer importing
                          an SDK. tool/check_pattern.sh holds the list and is
                          the authority: flutter_rust_bridge (the encryption
                          engine binding, lib/data/crypto), supabase_flutter, supabase,
                          google_sign_in, sign_in_with_apple, in_app_update,
                          package_info_plus,
                          flutter_secure_storage, flutter_local_notifications,
                          firebase_messaging, firebase_core,
                          shared_preferences, web_socket_channel,
                          path_provider, photo_manager, imcodec, flutter_contacts, url_launcher, http,
                          connectivity_plus, file_picker, open_filex,
                          light_compressor_v2, video_player, share_plus,
                          google_maps_flutter, flutter_map, latlong2,
                          geolocator, local_auth, record, speech_to_text, webview_flutter,
                          webview_flutter_android, webview_flutter_wkwebview,
                          drift, sqlite3, path_provider_foundation (the on-phone message store)
    application/          Riverpod Notifiers: state machines; import domain only
    presentation/         widgets: watch state, call notifiers, render
```

Features in v0.1: `auth`, `update`, `home`. v0.2 adds `chat`; v0.3 adds groups
inside `chat`.

### Layer rules (mechanically checked)

A provider whose type is a widget lives in `presentation/`.
A widget that an SDK owns (the Sign in with Apple button) is built by a
plain function in `data/`; `app/` passes it to the screen as a builder.

1. `presentation/` never imports `supabase_flutter`, `google_sign_in`,
   `in_app_update`, or any `data/` file.
2. `application/` imports only `domain/` and `core/` (plus `riverpod`); no
   Flutter widgets, no SDKs.
3. Only `data/` imports SDKs. Every repository implements a `domain/`
   interface so controllers are tested with fakes.
4. Every Notifier has a unit test. Every RLS policy has a pgTAP test. Every
   repository that **queries our own database** has an integration test against
   a real local Supabase — such a repository is query shaping over an SDK, and
   a fake cannot check it: a wrong column name or a renamed RPC parameter
   passes every unit test and fails on a device.

   Repositories that wrap a *third party* — Google sign-in, the Play update
   API, the platform photo picker, the OS keystore — have no integration test,
   because there is nothing to run them against locally. `SupabaseChatRepository`
   is covered; `SupabaseAuthRepository`, `PlayUpdateRepository`,
   `PhotoManagerGallery` and `SecureSessionStorage` are not, and are
   verified on a device instead. Keep those classes thin for that reason: logic
   that could be tested belongs in `domain/`.

5. `data/` never awaits a teardown (`close()`, `removeChannel`) inside a
   `catch` block. On a failed Realtime join both can wait forever, hanging the
   failure path. Every Realtime repository joins and leaves through
   `lib/data/realtime_channels.dart` (`joinChannel`, `leaveChannel`).

6. A feature's `data/` never builds a `NetworkFailure` from an error's text
   (`'$e'`, `e.message`, `e.toString()`). SDK text is not written for people
   and, offline, is a socket dump. The error goes to `readableFailure()` in
   `lib/data/failures.dart`; only a plain sentence may be written inline.

`tool/check_pattern.sh` enforces rules 1–3 by import analysis, rule 5 by
scanning `catch` blocks under every `data/` directory and rule 6 by scanning
`NetworkFailure(` arguments under every feature's `data/`; it runs in CI
and blocks the merge on any violation. Violations are fixed by rewriting the
offending code to the pattern, not by exempting it.

### Photo albums

Photos picked together (2 to 10; more are split into albums of 10) are sent as
separate messages sharing `photo_group`. The grouping is pure `domain/`
(`buildTimeline` folds them into one `MessageEntry` with an `album` list;
`albumOf` finds the album of a photo); `presentation/` draws the entry as one
bubble (`album_layout.dart` has the tile geometry, `album_grid.dart` the
widgets). Reactions, reply, forward and delete act on the whole album, anchored
on its first photo; only the photo viewer's menu acts on one photo. This is
not the sticker `albumId`/`albumCard`.

### On-phone message store

Each phone keeps its chats in one encrypted database (details: SECURITY.md,
"On-phone message store"). The interface `MessageStore` (and
`ChatListSnapshotStore`) is pure `domain/`. The files live in
`features/chat/data/store/`, the only place that imports `drift` and `sqlite3`
(both are on the SDK list above): `tables.dart`, `store_database.dart` (with the
generated `store_database.g.dart`, checked in), `message_row_mapper.dart`,
`drift_message_store.dart`, `drift_chat_list_snapshot_store.dart`,
`drift_draft_store.dart`,
`push_feed_writer.dart`, `store_key.dart`, `store_location.dart` and
`legacy_chat_list.dart`.

`messageStoreProvider` throws until `main.dart` overrides it. The override
watches `currentUserIdProvider`, so each account gets its own store, and builds
it from `StoreKey` and `storeFile`. The chat-list store is overridden in the
same place and shares that one instance.

`StoreSyncController` (`application/store_sync_controller.dart`, started on app
start, on resume and on sign-in) keeps the store current. The rule: the server
is the truth.
- Opening a chat shows the stored messages first. The server page then replaces
  them and removes stored rows the server no longer returns.
- Catch-up: one cursor per account (`messages.updated_at`, then id) moves
  forward after each page of `changesSince` and starts 5 seconds back, so a late
  commit is not missed.
- A new phone fills the history in the background, newest chats first, in pages
  of 300 (`messagesBefore`), text and metadata only. It gives way to the chat
  that is open and resumes where it stopped.
- Search runs on the phone. The server search is asked only until a chat is fully
  stored.

### Errors

Repositories return `Result<T>` with typed `Failure`s
(`network`, `denied`, `provider(reason)`), never raw exceptions. An
incomplete runtime configuration is not one of them: it is a screen state
(`SetupRequired`), reached before any repository exists. Notifiers map failures to explicit screen states. Every failure
state shows its reason on screen; there are no silent returns to a previous
screen.

The reason is written for the member, not the developer. An error with no
domain meaning becomes one of three sentences in `lib/data/failures.dart`:
no connection, the server refused, or something else went wrong. The raw
error goes to the device log (`dart:developer`, name `sis.data`).

### Runtime configuration

`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `GOOGLE_WEB_CLIENT_ID` are
compile-time `--dart-define`s. They are public by design. An incomplete
configuration renders a "setup required" screen; it never falls back to
mock data.

## Runbook

- Run `tool/check_pattern.sh` before every commit; CI runs it on every pull request and blocks the merge on a violation.
- A violation is fixed by moving the code to the layer it belongs in, never by exempting the file.
- New feature: create `lib/features/<name>/{domain,data,application,presentation}/`; the repository interface goes in `domain/`, its Supabase implementation in `data/`, the Riverpod Notifier in `application/`.
