import '../db/database_helper.dart';
import '../models/models.dart';
import '../services/sync_queue_service.dart';

class LocalFirstRepository {
  LocalFirstRepository({
    DatabaseHelper? database,
    SyncQueueService? syncQueue,
  })  : _database = database ?? DatabaseHelper.instance,
        _syncQueue = syncQueue ?? SyncQueueService.instance;

  final DatabaseHelper _database;
  final SyncQueueService _syncQueue;

  Future<List<NoteModel>> getNotes() => _database.getNotes();

  Future<int> saveManualNote({
    required String title,
    required String content,
  }) async {
    final noteId = await _database.insertNote(
      NoteModel(
        title: title,
        content: content,
        sourceType: 'manual',
        createdAt: DateTime.now(),
      ),
    );

    await _syncQueue.enqueueChange(
      entityType: 'note',
      action: 'upsert',
      payload: {
        'id': noteId,
        'title': title,
        'source_type': 'manual',
        'updated_at': DateTime.now().toIso8601String(),
      },
    );

    return noteId;
  }

  Future<int> replaceNote({
    required int existingId,
    required String title,
    required String content,
  }) async {
    final updated = await _database.updateNote(
      NoteModel(
        id: existingId,
        title: title,
        content: content,
        sourceType: 'manual',
        createdAt: DateTime.now(),
      ),
    );
    if (!updated) {
      throw StateError('NOTE_UPDATE_FAILED');
    }

    await _syncQueue.enqueueChange(
      entityType: 'note',
      action: 'upsert',
      payload: {
        'id': existingId,
        'title': title,
        'source_type': 'manual',
        'updated_at': DateTime.now().toIso8601String(),
      },
    );
    return existingId;
  }

  Future<void> deleteNote(int id) async {
    await _database.deleteNote(id);
    await _syncQueue.enqueueChange(
      entityType: 'note',
      action: 'delete',
      payload: {
        'id': id,
        'deleted_at': DateTime.now().toIso8601String(),
      },
    );
  }
}
