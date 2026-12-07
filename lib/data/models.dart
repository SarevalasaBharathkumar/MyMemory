import 'note_text.dart';

class Folder {
  final String id;
  final String name;
  final int createdAt;
  final int updatedAt;
  final bool deleted;

  const Folder({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  Folder copyWith({String? name, int? updatedAt, bool? deleted}) => Folder(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deleted: deleted ?? this.deleted,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted': deleted ? 1 : 0,
      };

  factory Folder.fromMap(Map<String, Object?> m) => Folder(
        id: m['id'] as String,
        name: m['name'] as String,
        createdAt: m['created_at'] as int,
        updatedAt: m['updated_at'] as int,
        deleted: (m['deleted'] as int? ?? 0) == 1,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory Folder.fromJson(Map<String, dynamic> j) => Folder(
        id: j['id'] as String,
        name: j['name'] as String,
        createdAt: j['createdAt'] as int,
        updatedAt: j['updatedAt'] as int,
        deleted: j['deleted'] as bool? ?? false,
      );
}

class Note {
  final String id;
  final String title;
  final String content;
  final String? folderId;
  final bool pinned;
  final int color; // index into NoteColors, 0 = default
  final int createdAt;
  final int updatedAt;
  final bool deleted;

  const Note({
    required this.id,
    required this.title,
    required this.content,
    this.folderId,
    this.pinned = false,
    this.color = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deleted = false,
  });

  Note copyWith({
    String? title,
    String? content,
    Object? folderId = _unset,
    bool? pinned,
    int? color,
    int? updatedAt,
    bool? deleted,
  }) =>
      Note(
        id: id,
        title: title ?? this.title,
        content: content ?? this.content,
        folderId: identical(folderId, _unset) ? this.folderId : folderId as String?,
        pinned: pinned ?? this.pinned,
        color: color ?? this.color,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deleted: deleted ?? this.deleted,
      );

  bool get isEmpty =>
      title.trim().isEmpty && NoteText.plain(content).trim().isEmpty;

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'content': content,
        'folder_id': folderId,
        'pinned': pinned ? 1 : 0,
        'color': color,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'deleted': deleted ? 1 : 0,
      };

  factory Note.fromMap(Map<String, Object?> m) => Note(
        id: m['id'] as String,
        title: m['title'] as String,
        content: m['content'] as String,
        folderId: m['folder_id'] as String?,
        pinned: (m['pinned'] as int? ?? 0) == 1,
        color: m['color'] as int? ?? 0,
        createdAt: m['created_at'] as int,
        updatedAt: m['updated_at'] as int,
        deleted: (m['deleted'] as int? ?? 0) == 1,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'content': content,
        'folderId': folderId,
        'pinned': pinned,
        'color': color,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  factory Note.fromJson(Map<String, dynamic> j) => Note(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        content: j['content'] as String? ?? '',
        folderId: j['folderId'] as String?,
        pinned: j['pinned'] as bool? ?? false,
        color: j['color'] as int? ?? 0,
        createdAt: j['createdAt'] as int,
        updatedAt: j['updatedAt'] as int,
        deleted: j['deleted'] as bool? ?? false,
      );
}

const Object _unset = Object();

/// A matching piece of a note returned by local search.
class SearchHit {
  final Note note;
  final String snippet;
  const SearchHit(this.note, this.snippet);
}
