import '../../../core/failure.dart';
import 'admin_file.dart';
import 'admin_file_rules.dart';

enum AdminFileState {
  sending,
  sent,
  failed,
  receiving,
  ready,
  expired,
  updateNeeded,

  /// An older mock push that a newer one replaced. Only a tombstone (kept so the
  /// push is never added or downloaded again); never in the list.
  replaced,
}

/// The owner took the approval back; [listed] once the computer was seen still listing it.
enum AdminTakeBack { none, sent, listed }

/// One file row of a Talk conversation (either direction).
/// Above this a picture stays a file row and is never decoded.
const adminMaxPicturePixels = 40000000;

/// False when a side is unknown.
bool adminPictureTooBig(int? w, int? h) =>
    w != null && h != null && w * h > adminMaxPicturePixels;

final class AdminFileEntry {
  const AdminFileEntry({
    required this.id,
    required this.dir,
    required this.name,
    required this.size,
    required this.state,
    required this.at,
    this.conv,
    this.srcPath,
    this.shrinkSrc,
    this.pointer,
    this.localPath,
    this.progress,
    this.meta,
    this.preview = false,
    this.mock,
    this.mockName,
    this.version,
    this.approved = false,
    this.gone = false,
    this.waits = false,
    this.takeBack = AdminTakeBack.none,
    this.approvalId,
    this.seq,
    this.waiting = false,
    this.mime,
  });

  /// Up: client-made id; down: the item id.
  final String id;
  final AdminFileDir dir;

  /// Display name only.
  final String name;

  /// Plaintext bytes.
  final int size;
  final AdminFileState state;

  /// Ms since epoch when this phone first saw or made it (ordering).
  final int at;
  final String? conv;

  /// Up only: the picked copy kept until sent, so a retry can seal it again.
  final String? srcPath;

  /// Up video only: the source copy while it is not shrunk yet, so a restart can delete it.
  final String? shrinkSrc;

  /// Down only, while the file is not yet received (holds the key).
  final AdminFilePointer? pointer;

  /// Down only, once ready.
  final String? localPath;

  /// 0..1 while sending/receiving, NOT persisted.
  final double? progress;

  /// Down only: optional media fields of the pointer, kept after the pointer (and its key) is dropped.
  final AdminFileMeta? meta;

  /// Down only: the pointer carried the preview mark (set at ingest, kept after the pointer is dropped).
  final bool preview;

  /// Live mock number 1..999999 (only with [preview]).
  final int? mock;

  /// The mock's one-line feature name (only with [mock]).
  final String? mockName;

  /// The mock's version counter, when the computer sent one (only with [mock]).
  final int? version;

  /// The owner approved this mock version (only with [mock]); a newer version is a new entry, so it starts unapproved.
  final bool approved;

  /// Down only: the computer no longer has the file; it is not asked again.
  final bool gone;

  /// A received file that is failed only because the direct way is not there yet; not a real failure.
  final bool waits;

  /// Set by a take-back; approving again clears it.
  final AdminTakeBack takeBack;

  /// The answer id of the message that approved this version (only with [approved]); the computer names it when that approval is taken back.
  final String? approvalId;

  /// The send order of the push (the item's `seq`), when known; a higher number was sent later.
  final int? seq;

  /// True while an own file waits on the phone for a way out.
  final bool waiting;

  /// Up only: the type name, kept for a send that waits over a restart.
  final String? mime;

  /// A picture from the computer: its content check read a real image header (w and h).
  bool get isReceivedPhoto {
    final m = pointer?.meta ?? meta;
    return dir == AdminFileDir.down &&
        !preview &&
        m?.media == 'image' &&
        m?.w != null &&
        m?.h != null &&
        !adminPictureTooBig(m?.w, m?.h);
  }

  /// True for a received down mock: it shows in the Mock tab.
  bool get isMock =>
      dir == AdminFileDir.down && preview && mock != null && mockName != null;

  /// True only for a received down file with the mark: the viewer may open it.
  bool get opensPreview =>
      dir == AdminFileDir.down &&
      state == AdminFileState.ready &&
      preview &&
      localPath != null;

  AdminFileEntry copyWith({
    AdminFileState? state,
    double? progress,
    String? localPath,
    String? srcPath,
    bool clearPointer = false,
    bool clearSrcPath = false,
    bool clearProgress = false,
    bool? approved,
    bool? gone,
    bool? waits,
    AdminTakeBack? takeBack,
    String? approvalId,
    AdminFileMeta? meta,
    bool? waiting,
    String? mime,
    String? conv,
  }) {
    return AdminFileEntry(
      id: id,
      dir: dir,
      name: name,
      size: size,
      state: state ?? this.state,
      at: at,
      conv: conv ?? this.conv,
      srcPath: clearSrcPath ? null : (srcPath ?? this.srcPath),
      shrinkSrc: shrinkSrc,
      pointer: clearPointer ? null : pointer,
      localPath: localPath ?? this.localPath,
      progress: clearProgress ? null : (progress ?? this.progress),
      meta: meta ?? this.meta,
      preview: preview,
      mock: mock,
      mockName: mockName,
      version: version,
      approved: approved ?? this.approved,
      gone: gone ?? this.gone,
      waits: waits ?? this.waits,
      takeBack: takeBack ?? this.takeBack,
      approvalId: approvalId ?? this.approvalId,
      seq: seq,
      waiting: waiting ?? this.waiting,
      mime: mime ?? this.mime,
    );
  }

  /// For the store. Includes `ptr` only when dir is down and a pointer is held; never progress.
  Map<String, Object?> toJson() {
    final map = <String, Object?>{
      'id': id,
      'dir': dir.wire,
      'name': name,
      'size': size,
      'state': state.name,
      'at': at,
    };
    if (conv != null) map['conv'] = conv;
    if (srcPath != null) map['src'] = srcPath;
    if (shrinkSrc != null) map['vsrc'] = shrinkSrc;
    if (dir == AdminFileDir.down && pointer != null) {
      map['ptr'] = pointer!.toJson();
    }
    if (meta != null && !meta!.isEmpty) map['meta'] = meta!.toJson();
    if (localPath != null) map['path'] = localPath;
    if (preview) map['view'] = 'preview';
    if (mock != null) map['mock'] = mock;
    if (mockName != null) map['mockName'] = mockName;
    if (version != null) map['version'] = version;
    if (approved) map['approved'] = true;
    if (gone) map['gone'] = true;
    if (waits) map['waits'] = true;
    if (approvalId != null) map['approvalId'] = approvalId;
    if (takeBack != AdminTakeBack.none) map['takeBack'] = takeBack.name;
    if (seq != null) map['seq'] = seq;
    if (waiting) map['waiting'] = true;
    if (mime != null) map['mime'] = mime;
    return map;
  }

  /// Never throws: null when a required field is missing or wrong-typed or the state name/dir is unknown. An up entry saved as sending loads as failed.
  static AdminFileEntry? fromJson(Map<String, Object?> j) {
    final id = j['id'];
    final dirWire = j['dir'];
    final name = j['name'];
    final size = j['size'];
    final stateName = j['state'];
    final at = j['at'];
    if (id is! String ||
        dirWire is! String ||
        name is! String ||
        size is! int ||
        stateName is! String ||
        at is! int) {
      return null;
    }
    final dir = AdminFileDir.values.where((d) => d.wire == dirWire).firstOrNull;
    var state = AdminFileState.values
        .where((s) => s.name == stateName)
        .firstOrNull;
    if (dir == null || state == null) return null;
    // A waiting file stays on its way over a restart; any other send that was cut off failed.
    final waiting = j['waiting'] == true && state == AdminFileState.sending;
    if (dir == AdminFileDir.up &&
        !waiting &&
        (state == AdminFileState.sending ||
            state == AdminFileState.receiving)) {
      state = AdminFileState.failed;
    }

    AdminFilePointer? pointer;
    final ptr = j['ptr'];
    if (dir == AdminFileDir.down && ptr != null) {
      if (ptr is! Map) return null;
      pointer = AdminFilePointer.tryParse(
        Map<String, Object?>.from(ptr),
        AdminFileDir.down,
      );
      if (pointer == null) return null;
    }

    final conv = j['conv'];
    final src = j['src'];
    final path = j['path'];
    final metaRaw = j['meta'];
    final meta = metaRaw is Map
        ? AdminFileMeta.fromJson(Map<String, Object?>.from(metaRaw))
        : null;
    final mockRaw = j['mock'];
    final nameRaw = j['mockName'];
    // The mock rules are checked again here: bad stored fields make a plain file.
    final int? mock =
        dir == AdminFileDir.down &&
            j['view'] == 'preview' &&
            mockRaw is int &&
            adminMockNumberOk(mockRaw)
        ? mockRaw
        : null;
    final String? mockName =
        mock != null && nameRaw is String && adminMockNameOk(nameRaw)
        ? nameRaw
        : null;
    final isMock = mock != null && mockName != null;
    final versionRaw = j['version'];
    final version =
        isMock &&
            versionRaw is int &&
            versionRaw >= 1 &&
            versionRaw <= 2147483647
        ? versionRaw
        : null;
    return AdminFileEntry(
      id: id,
      dir: dir,
      name: name,
      size: size,
      state: state,
      at: at,
      conv: conv is String ? conv : null,
      srcPath: src is String ? src : null,
      shrinkSrc: j['vsrc'] is String ? j['vsrc'] as String : null,
      pointer: pointer,
      localPath: path is String ? path : null,
      meta: meta,
      preview: isMock,
      mock: isMock ? mock : null,
      mockName: isMock ? mockName : null,
      version: version,
      approved: isMock && j['approved'] == true,
      gone: dir == AdminFileDir.down && j['gone'] == true,
      waits: dir == AdminFileDir.down && j['waits'] == true,
      approvalId: isMock && j['approvalId'] is String
          ? j['approvalId'] as String
          : null,
      takeBack: isMock
          ? (AdminTakeBack.values.asNameMap()[j['takeBack']] ??
                AdminTakeBack.none)
          : AdminTakeBack.none,
      seq: j['seq'] is int ? j['seq'] as int : null,
      waiting: waiting,
      mime: j['mime'] is String ? j['mime'] as String : null,
    );
  }
}

/// Pending file rows kept on the phone (encrypted store: the pointer holds the key). Never throws.
abstract interface class AdminFileStore {
  Future<List<AdminFileEntry>> load();

  /// An empty list removes the entry.
  Future<void> save(List<AdminFileEntry> entries);
  Future<void> clear();
}

/// Keeps the rows in memory only (the default until main replaces it).
final class MemoryAdminFileStore implements AdminFileStore {
  List<AdminFileEntry> _entries = [];

  @override
  Future<List<AdminFileEntry>> load() async => List.of(_entries);

  @override
  Future<void> save(List<AdminFileEntry> entries) async =>
      _entries = List.of(entries);

  @override
  Future<void> clear() async => _entries = [];
}

/// A transfer that must hear of a wipe before anything is deleted.
abstract interface class AdminWipeAware {
  /// Transfers that fail from now on are not tried again on another road.
  void beginWipe();
}

/// The bytes of file sending and receiving. Never throws; failures come back as Err.
abstract interface class AdminFileTransfer {
  /// Seals [srcPath] with a NEW random key and uploads it to a NEW random path (every call, retries included); returns the pointer to send. Err when the file is over adminFileMaxBytes (NotAllowedFailure), unreadable, or the upload fails. [conv] and [text] go into the pointer.
  Future<Result<AdminFilePointer>> upload({
    required String srcPath,
    required String name,
    required String mime,
    String? conv,
    String? text,
    void Function(double fraction)? onProgress,
  });

  /// Downloads, verifies and decrypts [p] (a down pointer) per the spec order; Ok = path of the plaintext copy in the app-private folder, and the server copy is then deleted (best effort). Err otherwise; temp files are removed.
  Future<Result<String>> receive(
    AdminFilePointer p, {
    required String? bridgeUid,
    void Function(double fraction)? onProgress,
  });

  /// Best-effort delete of the server object [path] (when a pointer could not be sent).
  Future<void> deleteObject(String path);

  /// Best-effort delete of the local file [path].
  Future<void> deleteFile(String path);

  /// Copies the sent own file [srcPath] into the admin files folder (so Wipe clears it), then deletes [srcPath]. Ok = the new path; Err = nothing changed (the picker copy is kept).
  Future<Result<String>> keepSent(String srcPath);

  /// Deletes every received file and every temp file this transfer made.
  Future<void> wipe();
}
