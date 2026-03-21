import '../db/database_helper.dart';
import '../models/models.dart';
import '../services/sync_queue_service.dart';

class LocalFirstRepository {
  LocalFirstRepository({DatabaseHelper? database, SyncQueueService? syncQueue})
    : _database = database ?? DatabaseHelper.instance,
      _syncQueue = syncQueue ?? SyncQueueService.instance;

  final DatabaseHelper _database;
  final SyncQueueService _syncQueue;

  Future<List<NoteModel>> getNotes() => _database.getNotes();

  Future<int> saveManualNote({
    required String title,
    required String content,
  }) async {
    final createdAt = DateTime.now();
    final noteId = await _database.insertNote(
      NoteModel(
        title: title,
        content: content,
        sourceType: 'manual',
        createdAt: createdAt,
      ),
    );
    if (noteId <= 0) {
      throw StateError('NOTE_CREATE_FAILED');
    }

    await _syncQueue.enqueueChange(
      entityType: 'note',
      action: 'upsert',
      payload: {
        'id': noteId,
        'title': title,
        'content': content,
        'source_type': 'manual',
        'created_at': createdAt.toIso8601String(),
        'updated_at': createdAt.toIso8601String(),
      },
    );

    return noteId;
  }

  Future<NoteModel> replaceNote({
    required NoteModel existingNote,
    required String title,
    required String content,
  }) async {
    final existingId = existingNote.id;
    if (existingId == null) {
      throw StateError('NOTE_NOT_FOUND');
    }
    final updatedAt = DateTime.now();
    final updatedNote = NoteModel(
      id: existingId,
      title: title,
      content: content,
      sourceType: existingNote.sourceType,
      createdAt: existingNote.createdAt,
    );
    final updated = await _database.updateNote(updatedNote);
    if (!updated) {
      throw StateError('NOTE_UPDATE_FAILED');
    }

    await _syncQueue.enqueueChange(
      entityType: 'note',
      action: 'upsert',
      payload: {
        'id': existingId,
        'title': title,
        'content': content,
        'source_type': existingNote.sourceType,
        'created_at': existingNote.createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      },
    );
    return updatedNote;
  }

  Future<void> deleteNote(int id) async {
    await _database.deleteNote(id);
    await _syncQueue.enqueueChange(
      entityType: 'note',
      action: 'delete',
      payload: {'id': id, 'deleted_at': DateTime.now().toIso8601String()},
    );
  }
}
