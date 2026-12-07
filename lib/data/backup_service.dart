import 'dart:async';
import 'dart:convert';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;

import 'models.dart';
import 'notes_repository.dart';

/// Web OAuth client id (type "Web application") from Google Cloud Console.
/// Pass with --dart-define=GOOGLE_SERVER_CLIENT_ID=xxxx.apps.googleusercontent.com
const _serverClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

class SyncResult {
  final int pulled;
  final int pushed;
  const SyncResult(this.pulled, this.pushed);
}

/// Backs notes up to the user's private Drive appDataFolder (one JSON file per
/// note + folders.json) and restores/merges them on any device.
class BackupService extends ChangeNotifier {
  BackupService(this._repo);

  static const _scopes = [drive.DriveApi.driveAppdataScope];
  static const _foldersFile = 'folders.json';

  final NotesRepository _repo;
  GoogleSignInAccount? _account;
  bool _initialized = false;
  bool syncing = false;
  DateTime? lastSynced;

  String? get email => _account?.email;
  String? get displayName => _account?.displayName;
  String? get photoUrl => _account?.photoUrl;
  bool get signedIn => _account != null;

  Future<void> init() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize(
        serverClientId: _serverClientId.isEmpty ? null : _serverClientId);
    _initialized = true;
    try {
      _account = await GoogleSignIn.instance.attemptLightweightAuthentication();
    } catch (_) {
      _account = null;
    }
    final ls = await _repo.getMeta('last_synced');
    if (ls != null) lastSynced = DateTime.fromMillisecondsSinceEpoch(int.parse(ls));
    notifyListeners();
  }

  Future<SyncResult> signInAndSync() async {
    await init();
    _account = await GoogleSignIn.instance.authenticate();
    notifyListeners();
    return syncNow();
  }

  Future<void> signOut() async {
    await GoogleSignIn.instance.signOut();
    _account = null;
    notifyListeners();
  }

  Future<drive.DriveApi> _api() async {
    final acct = _account;
    if (acct == null) throw StateError('Not signed in to Google');
    final authz = await acct.authorizationClient.authorizeScopes(_scopes);
    return drive.DriveApi(authz.authClient(scopes: _scopes));
  }

  Future<Map<String, drive.File>> _listRemote(drive.DriveApi api) async {
    final out = <String, drive.File>{};
    String? token;
    do {
      final res = await api.files.list(
        spaces: 'appDataFolder',
        $fields: 'nextPageToken, files(id, name, modifiedTime)',
        pageSize: 1000,
        pageToken: token,
      );
      for (final f in res.files ?? const <drive.File>[]) {
        if (f.name != null) out[f.name!] = f;
      }
      token = res.nextPageToken;
    } while (token != null);
    return out;
  }

  Future<String> _download(drive.DriveApi api, String id) async {
    final media = await api.files.get(id,
        downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
    final bytes = <int>[];
    await for (final chunk in media.stream) {
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  Future<void> _upload(drive.DriveApi api, String name, String json,
      String? existingId) async {
    final bytes = utf8.encode(json);
    final media = drive.Media(Stream.value(bytes), bytes.length,
        contentType: 'application/json');
    if (existingId == null) {
      await api.files.create(
          drive.File(name: name, parents: ['appDataFolder']),
          uploadMedia: media);
    } else {
      await api.files.update(drive.File(), existingId, uploadMedia: media);
    }
  }

  /// Pull remote changes (restore/merge), then push local changes.
  Future<SyncResult> syncNow() async {
    if (syncing) return const SyncResult(0, 0);
    syncing = true;
    notifyListeners();
    try {
      final api = await _api();
      final started = DateTime.now().millisecondsSinceEpoch;
      final lastPush = int.tryParse(await _repo.getMeta('last_push') ?? '') ?? 0;
      final lastPull = await _repo.getMeta('last_pull'); // ISO string or null

      // ---- pull
      var remote = await _listRemote(api);
      var pulled = 0;
      for (final e in remote.entries) {
        final f = e.value;
        if (lastPull != null &&
            f.modifiedTime != null &&
            f.modifiedTime!.toUtc().toIso8601String().compareTo(lastPull) <= 0) {
          continue;
        }
        final text = await _download(api, f.id!);
        if (e.key == _foldersFile) {
          for (final j in (jsonDecode(text) as List)) {
            if (await _repo.mergeFolder(Folder.fromJson(j as Map<String, dynamic>))) {
              pulled++;
            }
          }
        } else if (e.key.startsWith('note_')) {
          final n = Note.fromJson(jsonDecode(text) as Map<String, dynamic>);
          if (await _repo.mergeNote(n)) pulled++;
        }
      }

      await _repo.ensureHomeFolder();

      // ---- push
      var pushed = 0;
      final folders = await _repo.allFoldersRaw();
      if (folders.any((f) => f.updatedAt > lastPush) ||
          (!remote.containsKey(_foldersFile) && folders.isNotEmpty)) {
        await _upload(api, _foldersFile,
            jsonEncode(folders.map((f) => f.toJson()).toList()),
            remote[_foldersFile]?.id);
        pushed++;
      }
      for (final n in await _repo.allNotesRaw()) {
        final name = 'note_${n.id}.json';
        if (n.updatedAt > lastPush || !remote.containsKey(name)) {
          if (n.deleted && !remote.containsKey(name)) continue; // nothing to tombstone
          await _upload(api, name, jsonEncode(n.toJson()), remote[name]?.id);
          pushed++;
        }
      }

      // ---- bookkeeping
      remote = await _listRemote(api);
      String? maxTime;
      for (final f in remote.values) {
        final t = f.modifiedTime?.toUtc().toIso8601String();
        if (t != null && (maxTime == null || t.compareTo(maxTime) > 0)) maxTime = t;
      }
      if (maxTime != null) await _repo.setMeta('last_pull', maxTime);
      await _repo.setMeta('last_push', '$started');
      await _repo.setMeta('last_synced', '${DateTime.now().millisecondsSinceEpoch}');
      lastSynced = DateTime.now();
      if (pulled > 0) _repo.notifyChanged();
      return SyncResult(pulled, pushed);
    } finally {
      syncing = false;
      notifyListeners();
    }
  }
}
