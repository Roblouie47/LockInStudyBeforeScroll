import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/models/models.dart';
import '../../../../core/repositories/local_first_repository.dart';
import '../../../../core/theme/layout_tokens.dart';
import '../../../../core/widgets/app_surfaces.dart';
import '../../../../core/widgets/inline_banner_ad_slot.dart';
import '../../../../core/widgets/modern_toast.dart';

class NotesReviewScreen extends StatelessWidget {
  const NotesReviewScreen({super.key, this.initialSearchQuery});

  final String? initialSearchQuery;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Review Notes')),
      body: NotesScreen(initialSearchQuery: initialSearchQuery),
    );
  }
}

class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key, this.initialSearchQuery});

  final String? initialSearchQuery;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  static const _cardRadius = AppLayoutTokens.cardRadius;
  static const _buttonHeight = AppLayoutTokens.buttonHeight;
  static const _pinnedNotesKey = 'notes_pinned_ids';
  static const _draftTitleKey = 'notes_draft_title';
  static const _draftContentKey = 'notes_draft_content';

  final _titleController = TextEditingController();
  final _contentController = TextEditingController();
  final _searchController = TextEditingController();
  final _repository = LocalFirstRepository();

  final List<NoteModel> _notes = <NoteModel>[];
  List<NoteModel> _visibleNotes = const <NoteModel>[];
  final Set<int> _pinnedIds = <int>{};
  final Set<int> _selectedNoteIds = <int>{};
  final Map<int, String> _searchCorpusByNoteId = <int, String>{};

  Timer? _draftTimer;
  String _sourceFilter = 'all';
  String _sortMode = 'recent';
  String _searchQuery = '';
  String _lastWordCountSource = '';
  int _lastWordCount = 0;
  String _lastSavedDraftTitle = '';
  String _lastSavedDraftContent = '';
  bool _isLoading = false;
  bool _isSaving = false;
  int? _editingNoteId;
  String? _saveErrorMessage;

  bool get _isSelectionMode => _selectedNoteIds.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final initialSearch = widget.initialSearchQuery?.trim() ?? '';
    if (initialSearch.isNotEmpty) {
      _searchController.text = initialSearch;
    }
    _searchQuery = _normalizeSearchQuery(_searchController.text);
    _loadInitialState();
    _titleController.addListener(_scheduleDraftSave);
    _contentController.addListener(_scheduleDraftSave);
    _searchController.addListener(_handleSearchChanged);
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _titleController.dispose();
    _contentController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _normalizeSearchQuery(String value) => value.trim().toLowerCase();

  void _handleSearchChanged() {
    if (!mounted) {
      return;
    }
    final nextQuery = _normalizeSearchQuery(_searchController.text);
    if (_searchQuery == nextQuery) {
      return;
    }
    setState(() {
      _searchQuery = nextQuery;
      _recomputeVisibleNotes();
    });
  }

  void _recomputeVisibleNotes() {
    final query = _searchQuery;

    final items = _notes
        .where((note) {
          final id = note.id;
          if (_sourceFilter == 'pinned' &&
              (id == null || !_pinnedIds.contains(id))) {
            return false;
          }
          if (_sourceFilter == 'manual' && note.sourceType != 'manual') {
            return false;
          }
          if (_sourceFilter == 'imported' && note.sourceType == 'manual') {
            return false;
          }
          if (query.isEmpty) {
            return true;
          }
          final noteId = note.id;
          if (noteId != null) {
            final indexed = _searchCorpusByNoteId[noteId];
            if (indexed != null) {
              return indexed.contains(query);
            }
          }
          return _buildSearchCorpus(note).contains(query);
        })
        .toList(growable: false);

    items.sort((a, b) {
      final aPinned = a.id != null && _pinnedIds.contains(a.id);
      final bPinned = b.id != null && _pinnedIds.contains(b.id);
      if (aPinned != bPinned) {
        return aPinned ? -1 : 1;
      }

      switch (_sortMode) {
        case 'title':
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case 'longest':
          return b.content.length.compareTo(a.content.length);
        case 'recent':
        default:
          return b.createdAt.compareTo(a.createdAt);
      }
    });

    _visibleNotes = List<NoteModel>.unmodifiable(items);
  }

  String _buildSearchCorpus(NoteModel note) {
    return '${note.title} ${note.content}'.toLowerCase();
  }

  void _rebuildSearchCorpusIndex() {
    _searchCorpusByNoteId.clear();
    for (final note in _notes) {
      final noteId = note.id;
      if (noteId == null) {
        continue;
      }
      _searchCorpusByNoteId[noteId] = _buildSearchCorpus(note);
    }
  }

  Future<void> _loadInitialState() async {
    setState(() => _isLoading = true);
    await Future.wait([_loadNotes(), _loadPinnedIds(), _restoreDraft()]);
    if (!mounted) {
      return;
    }
    setState(() => _isLoading = false);
  }

  Future<void> _loadNotes() async {
    try {
      final notes = await _repository.getNotes();
      if (!mounted) {
        return;
      }

      _sortNotesInPlace(notes);

      setState(() {
        _notes
          ..clear()
          ..addAll(notes);
        _rebuildSearchCorpusIndex();
        _pinnedIds.removeWhere((id) => !_notes.any((n) => n.id == id));
        _selectedNoteIds.removeWhere((id) => !_notes.any((n) => n.id == id));
        _recomputeVisibleNotes();
      });
      await _persistPinnedIds();
    } catch (_) {
      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: 'Could not refresh notes right now. Pull to retry.',
        type: ToastType.error,
      );
    }
  }

  void _sortNotesInPlace(List<NoteModel> notes) {
    notes.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  NoteModel? _findNoteById(int id) {
    for (final note in _notes) {
      if (note.id == id) {
        return note;
      }
    }
    return null;
  }

  void _upsertNoteInState(NoteModel note) {
    final noteId = note.id;
    if (noteId == null) {
      return;
    }
    final index = _notes.indexWhere((candidate) => candidate.id == noteId);
    if (index == -1) {
      _notes.add(note);
    } else {
      _notes[index] = note;
    }
    _searchCorpusByNoteId[noteId] = _buildSearchCorpus(note);
    _sortNotesInPlace(_notes);
    _recomputeVisibleNotes();
  }

  String _mapSaveError(Object error, {required bool editing}) {
    final label = editing ? 'update' : 'save';
    if (error is PlatformException) {
      final details = error.message?.trim() ?? '';
      if (details.isNotEmpty) {
        return 'Could not $label note: $details';
      }
      return 'Could not $label note due to a device storage issue. Please retry.';
    }
    if (error is StateError) {
      if (error.message == 'NOTE_CREATE_FAILED') {
        return 'We could not save this note. Please try again.';
      }
      if (error.message == 'NOTE_NOT_FOUND') {
        return 'This note is no longer available. Refresh notes and try again.';
      }
      if (error.message == 'NOTE_UPDATE_FAILED') {
        return 'We could not save your note changes. Refresh notes and try again.';
      }
      return 'Could not $label note right now. Please retry.';
    }
    return 'Could not $label note right now. Please retry.';
  }

  Future<void> _loadPinnedIds() async {
    final prefs = await SharedPreferences.getInstance();
    final values = prefs.getStringList(_pinnedNotesKey) ?? const <String>[];
    if (!mounted) {
      return;
    }
    setState(() {
      _pinnedIds
        ..clear()
        ..addAll(values.map(int.tryParse).whereType<int>());
      _recomputeVisibleNotes();
    });
  }

  Future<void> _persistPinnedIds() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _pinnedNotesKey,
      _pinnedIds.map((e) => e.toString()).toList(),
    );
  }

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(milliseconds: 900), () {
      unawaited(_saveDraft());
    });
  }

  Future<void> _saveDraft() async {
    final title = _titleController.text;
    final content = _contentController.text;
    if (title == _lastSavedDraftTitle && content == _lastSavedDraftContent) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final writes = <Future<bool>>[];
    if (title != _lastSavedDraftTitle) {
      writes.add(prefs.setString(_draftTitleKey, title));
    }
    if (content != _lastSavedDraftContent) {
      writes.add(prefs.setString(_draftContentKey, content));
    }
    if (writes.isNotEmpty) {
      await Future.wait(writes);
    }
    _lastSavedDraftTitle = title;
    _lastSavedDraftContent = content;
  }

  Future<void> _restoreDraft() async {
    final prefs = await SharedPreferences.getInstance();
    final title = prefs.getString(_draftTitleKey);
    final content = prefs.getString(_draftContentKey);

    if (!mounted) {
      return;
    }

    if ((title ?? '').isNotEmpty || (content ?? '').isNotEmpty) {
      _titleController.text = title ?? '';
      _contentController.text = content ?? '';
    }
    _lastSavedDraftTitle = title ?? '';
    _lastSavedDraftContent = content ?? '';
  }

  Future<void> _clearDraft() async {
    _lastSavedDraftTitle = '';
    _lastSavedDraftContent = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_draftTitleKey);
    await prefs.remove(_draftContentKey);
  }

  Future<void> _saveNote() async {
    final title = _titleController.text.trim();
    final content = _contentController.text.trim();
    final editingNoteId = _editingNoteId;
    final existingNote = editingNoteId == null
        ? null
        : _findNoteById(editingNoteId);

    if (_isSaving) {
      return;
    }

    if (title.isEmpty || content.isEmpty) {
      setState(() {
        _saveErrorMessage =
            'Title and note content are required before saving.';
      });
      ModernToast.show(
        context,
        message: _saveErrorMessage!,
        type: ToastType.warning,
      );
      return;
    }

    final wasEditing = _editingNoteId != null;
    if (wasEditing && existingNote == null) {
      final message =
          'This note is no longer available. Refresh notes and try again.';
      setState(() {
        _saveErrorMessage = message;
        _editingNoteId = null;
      });
      ModernToast.show(context, message: message, type: ToastType.warning);
      return;
    }
    setState(() {
      _isSaving = true;
      _saveErrorMessage = null;
    });

    try {
      late final NoteModel savedNote;
      final shouldKeepPinned =
          editingNoteId != null && _pinnedIds.contains(editingNoteId);
      if (existingNote != null) {
        savedNote = await _repository.replaceNote(
          existingNote: existingNote,
          title: title,
          content: content,
        );
      } else {
        final createdAt = DateTime.now();
        final createdOrUpdatedId = await _repository.saveManualNote(
          title: title,
          content: content,
        );
        savedNote = NoteModel(
          id: createdOrUpdatedId,
          title: title,
          content: content,
          sourceType: 'manual',
          createdAt: createdAt,
        );
      }

      final savedId = savedNote.id;
      if (editingNoteId != null) {
        _pinnedIds.remove(editingNoteId);
      }
      if (savedId != null && (!wasEditing || shouldKeepPinned)) {
        _pinnedIds.add(savedId);
      }

      await _clearDraft();
      await _persistPinnedIds();

      if (!mounted) {
        return;
      }
      setState(() {
        _upsertNoteInState(savedNote);
        _titleController.clear();
        _contentController.clear();
        _editingNoteId = null;
        _saveErrorMessage = null;
      });
      unawaited(_loadNotes());
      ModernToast.show(
        context,
        message: wasEditing ? 'Note updated.' : 'Note saved.',
        type: ToastType.success,
      );
    } catch (e) {
      if (!mounted) {
        return;
      }
      final message = _mapSaveError(e, editing: wasEditing);
      setState(() {
        _saveErrorMessage = message;
      });
      ModernToast.show(
        context,
        message: message,
        type: ToastType.error,
        duration: const Duration(milliseconds: 2400),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _deleteNote(NoteModel note) async {
    final id = note.id;
    if (id == null) {
      return;
    }

    final previousNotes = List<NoteModel>.from(_notes, growable: false);
    final previousPinnedIds = Set<int>.from(_pinnedIds);
    final previousSelectedNoteIds = Set<int>.from(_selectedNoteIds);
    final wasEditingDeletedNote = _editingNoteId == id;

    if (mounted) {
      setState(() {
        _notes.removeWhere((entry) => entry.id == id);
        _searchCorpusByNoteId.remove(id);
        _pinnedIds.remove(id);
        _selectedNoteIds.remove(id);
        if (wasEditingDeletedNote) {
          _editingNoteId = null;
          _saveErrorMessage = null;
          _titleController.clear();
          _contentController.clear();
        }
        _recomputeVisibleNotes();
      });
    }

    if (wasEditingDeletedNote) {
      unawaited(_clearDraft());
    }

    await _persistPinnedIds();

    try {
      await _repository.deleteNote(id);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _notes
          ..clear()
          ..addAll(previousNotes);
        _rebuildSearchCorpusIndex();
        _pinnedIds
          ..clear()
          ..addAll(previousPinnedIds);
        _selectedNoteIds
          ..clear()
          ..addAll(previousSelectedNoteIds);
        _recomputeVisibleNotes();
      });
      ModernToast.show(
        context,
        message: 'Could not delete note right now. Please try again.',
        type: ToastType.error,
      );
      return;
    }

    unawaited(_loadNotes());
    if (!mounted) {
      return;
    }
    ModernToast.show(
      context,
      message: 'Deleted note.',
      type: ToastType.warning,
    );
  }

  void _enterSelectionMode(NoteModel note) {
    final id = note.id;
    if (id == null) {
      ModernToast.show(
        context,
        message: 'This note cannot be selected right now. Refresh and retry.',
        type: ToastType.warning,
      );
      return;
    }
    setState(() {
      _selectedNoteIds.clear();
      _selectedNoteIds.add(id);
    });
  }

  void _toggleNoteSelection(NoteModel note) {
    final id = note.id;
    if (id == null) {
      ModernToast.show(
        context,
        message: 'This note cannot be selected right now. Refresh and retry.',
        type: ToastType.warning,
      );
      return;
    }
    setState(() {
      if (_selectedNoteIds.contains(id)) {
        _selectedNoteIds.remove(id);
      } else {
        _selectedNoteIds.add(id);
      }
    });
  }

  void _clearSelectionMode() {
    if (_selectedNoteIds.isEmpty) {
      return;
    }
    setState(() => _selectedNoteIds.clear());
  }

  Future<void> _confirmDeleteSelectedNotes() async {
    final selectedCount = _selectedNoteIds.length;
    if (selectedCount == 0) {
      return;
    }

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete selected notes?'),
          content: Text(
            'Delete $selectedCount note${selectedCount == 1 ? '' : 's'}? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (shouldDelete != true) {
      return;
    }

    final toDelete = _selectedNoteIds.toList(growable: false);
    var deletedCount = 0;
    final failedIds = <int>[];
    for (final id in toDelete) {
      try {
        await _repository.deleteNote(id);
        deletedCount += 1;
      } catch (_) {
        failedIds.add(id);
      }
    }

    _pinnedIds.removeWhere((id) => toDelete.contains(id));
    await _persistPinnedIds();

    if (_editingNoteId != null && toDelete.contains(_editingNoteId)) {
      _cancelEditing();
    }

    setState(() {
      _selectedNoteIds.clear();
      _selectedNoteIds.addAll(failedIds);
    });

    await _loadNotes();
    if (!mounted) {
      return;
    }

    if (failedIds.isEmpty) {
      ModernToast.show(
        context,
        message: 'Deleted $deletedCount note${deletedCount == 1 ? '' : 's'}.',
        type: ToastType.warning,
      );
      return;
    }

    ModernToast.show(
      context,
      message:
          'Deleted $deletedCount note${deletedCount == 1 ? '' : 's'}; ${failedIds.length} failed. Try again for the rest.',
      type: ToastType.error,
      duration: const Duration(milliseconds: 2800),
    );
  }

  void _cancelEditing() {
    setState(() {
      _editingNoteId = null;
      _saveErrorMessage = null;
    });
    _titleController.clear();
    _contentController.clear();
    unawaited(_clearDraft());
  }

  void _togglePin(NoteModel note) {
    final id = note.id;
    if (id == null) {
      return;
    }
    setState(() {
      if (_pinnedIds.contains(id)) {
        _pinnedIds.remove(id);
      } else {
        _pinnedIds.add(id);
      }
      _recomputeVisibleNotes();
    });
    unawaited(_persistPinnedIds());
  }

  Future<void> _copyNote(NoteModel note) async {
    await Clipboard.setData(
      ClipboardData(text: '${note.title}\n\n${note.content}'),
    );
    if (!mounted) {
      return;
    }
    ModernToast.show(
      context,
      message: 'Copied note to clipboard.',
      type: ToastType.info,
    );
  }

  void _applyTemplate(String title, String body) {
    _titleController.text = title;
    _contentController.text = body;
  }

  int get _wordCount {
    final text = _contentController.text;
    if (text == _lastWordCountSource) {
      return _lastWordCount;
    }
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      _lastWordCountSource = text;
      _lastWordCount = 0;
      return 0;
    }
    _lastWordCountSource = text;
    _lastWordCount = trimmed
        .split(RegExp(r'\s+'))
        .where((word) => word.trim().isNotEmpty)
        .length;
    return _lastWordCount;
  }

  Future<void> _openPreview(NoteModel note, {bool startInEdit = false}) async {
    final noteId = note.id;
    if (noteId == null) {
      ModernToast.show(
        context,
        message:
            'This note is no longer available. Refresh notes and try again.',
        type: ToastType.warning,
      );
      return;
    }
    final titleController = TextEditingController(text: note.title);
    final contentController = TextEditingController(text: note.content);
    var isEditing = startInEdit;
    var isUpdating = false;
    String? inlineSaveError;
    NoteModel? updatedNote;

    try {
      updatedNote = await showModalBottomSheet<NoteModel>(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(_cardRadius),
          ),
        ),
        builder: (context) {
          final theme = Theme.of(context);

          return StatefulBuilder(
            builder: (context, setSheetState) {
              Future<void> saveInline() async {
                if (isUpdating) {
                  return;
                }
                final nextTitle = titleController.text.trim();
                final nextContent = contentController.text.trim();
                if (nextTitle.isEmpty || nextContent.isEmpty) {
                  setSheetState(() {
                    inlineSaveError =
                        'Title and content are required before saving.';
                  });
                  ModernToast.show(
                    this.context,
                    message: inlineSaveError!,
                    type: ToastType.warning,
                  );
                  return;
                }

                setSheetState(() {
                  isUpdating = true;
                  inlineSaveError = null;
                });
                try {
                  final nextNote = await _repository.replaceNote(
                    existingNote: note,
                    title: nextTitle,
                    content: nextContent,
                  );
                  if (context.mounted) {
                    Navigator.of(context).pop(nextNote);
                  }
                } catch (e) {
                  if (!mounted) {
                    return;
                  }
                  final message = _mapSaveError(e, editing: true);
                  if (context.mounted) {
                    setSheetState(() {
                      inlineSaveError = message;
                    });
                  }
                  ModernToast.show(
                    this.context,
                    message: message,
                    type: ToastType.error,
                  );
                } finally {
                  if (context.mounted) {
                    setSheetState(() => isUpdating = false);
                  }
                }
              }

              return SafeArea(
                child: SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(
                    AppLayoutTokens.pageHorizontalPaddingForWidth(
                      MediaQuery.sizeOf(context).width,
                    ),
                    12,
                    AppLayoutTokens.pageHorizontalPaddingForWidth(
                      MediaQuery.sizeOf(context).width,
                    ),
                    16 + MediaQuery.of(context).viewInsets.bottom,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: AppLayoutTokens.pageContentMaxWidth,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  isEditing ? 'Edit Note' : note.title,
                                  style: theme.textTheme.titleLarge,
                                ),
                              ),
                              if (!isEditing)
                                IconButton(
                                  onPressed: () =>
                                      setSheetState(() => isEditing = true),
                                  icon: const Icon(Icons.edit_rounded),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Created ${_formatDate(note.createdAt)} • ${note.sourceType}',
                            style: theme.textTheme.bodySmall,
                          ),
                          if (inlineSaveError != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.errorContainer,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                inlineSaveError!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          if (isEditing) ...[
                            TextField(
                              controller: titleController,
                              decoration: const InputDecoration(
                                labelText: 'Title',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 220,
                              child: TextField(
                                controller: contentController,
                                maxLines: null,
                                expands: true,
                                decoration: const InputDecoration(
                                  labelText: 'Write your study note',
                                  alignLabelWithHint: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ),
                          ] else
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight:
                                    MediaQuery.of(context).size.height * 0.42,
                              ),
                              child: SingleChildScrollView(
                                child: Text(
                                  note.content,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                            ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final compact = constraints.maxWidth < 360;
                              final secondaryButton = OutlinedButton.icon(
                                onPressed: isEditing
                                    ? () => setSheetState(() {
                                        isEditing = false;
                                        inlineSaveError = null;
                                        titleController.text = note.title;
                                        contentController.text = note.content;
                                      })
                                    : () => _copyNote(note),
                                icon: Icon(
                                  isEditing
                                      ? Icons.close_rounded
                                      : Icons.content_copy_rounded,
                                ),
                                label: Text(isEditing ? 'Cancel' : 'Copy'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
                                ),
                              );
                              final primaryButton = FilledButton.icon(
                                onPressed: isUpdating
                                    ? null
                                    : (isEditing
                                          ? saveInline
                                          : () => setSheetState(
                                              () => isEditing = true,
                                            )),
                                icon: Icon(
                                  isEditing
                                      ? Icons.save_rounded
                                      : Icons.edit_note_rounded,
                                ),
                                label: Text(
                                  isEditing
                                      ? (isUpdating ? 'Saving...' : 'Save')
                                      : 'Edit',
                                ),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
                                ),
                              );

                              if (compact) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    secondaryButton,
                                    const SizedBox(height: 10),
                                    primaryButton,
                                  ],
                                );
                              }

                              return Row(
                                children: [
                                  Expanded(child: secondaryButton),
                                  const SizedBox(width: 10),
                                  Expanded(child: primaryButton),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 300), () {
          titleController.dispose();
          contentController.dispose();
        }),
      );
    }

    if (updatedNote == null || !mounted) {
      return;
    }
    final savedNote = updatedNote;

    setState(() {
      _upsertNoteInState(savedNote);
      _saveErrorMessage = null;
      if (_editingNoteId == savedNote.id) {
        _editingNoteId = null;
      }
    });
    unawaited(_loadNotes());
    ModernToast.show(
      context,
      message: 'Note updated.',
      type: ToastType.success,
    );
  }

  String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    final hh = date.hour.toString().padLeft(2, '0');
    final mm = date.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Widget _buildNoteCard(ThemeData theme, NoteModel note) {
    final noteId = note.id;
    final pinned = noteId != null && _pinnedIds.contains(noteId);
    final selected = noteId != null && _selectedNoteIds.contains(noteId);
    final sourceLabel = note.sourceType == 'manual' ? 'Manual' : 'Imported';

    return Padding(
      key: ValueKey<int?>(noteId),
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_cardRadius),
          side: selected
              ? BorderSide(color: theme.colorScheme.primary, width: 1.4)
              : BorderSide.none,
        ),
        color: selected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.5)
            : null,
        child: InkWell(
          borderRadius: BorderRadius.circular(_cardRadius),
          onLongPress: () {
            if (_isSelectionMode) {
              _toggleNoteSelection(note);
              return;
            }
            _enterSelectionMode(note);
          },
          onTap: () {
            if (_isSelectionMode) {
              _toggleNoteSelection(note);
              return;
            }
            _openPreview(note);
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: AppLayoutTokens.iconTileSize,
                      height: AppLayoutTokens.iconTileSize,
                      decoration: BoxDecoration(
                        color: Color.alphaBlend(
                          theme.colorScheme.primary.withValues(alpha: 0.08),
                          theme.colorScheme.surfaceContainerLow,
                        ),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        pinned
                            ? Icons.push_pin_rounded
                            : Icons.note_alt_rounded,
                        color: theme.colorScheme.primary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            note.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _formatDate(note.createdAt),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _isSelectionMode
                        ? Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline,
                          )
                        : PopupMenuButton<String>(
                            onSelected: (value) async {
                              if (value == 'pin') {
                                _togglePin(note);
                                return;
                              }
                              if (value == 'edit') {
                                await _openPreview(note, startInEdit: true);
                                return;
                              }
                              if (value == 'copy') {
                                await _copyNote(note);
                                return;
                              }
                              if (value == 'delete') {
                                await _deleteNote(note);
                              }
                            },
                            itemBuilder: (context) => [
                              PopupMenuItem(
                                value: 'pin',
                                child: Text(pinned ? 'Unpin' : 'Pin'),
                              ),
                              const PopupMenuItem(
                                value: 'edit',
                                child: Text('Edit'),
                              ),
                              const PopupMenuItem(
                                value: 'copy',
                                child: Text('Copy'),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete'),
                              ),
                            ],
                          ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  note.content,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _NoteMetaChip(
                      icon: Icons.schedule_rounded,
                      label: _formatDate(note.createdAt),
                    ),
                    _NoteMetaChip(
                      icon: sourceLabel == 'Manual'
                          ? Icons.edit_note_rounded
                          : Icons.file_open_rounded,
                      label: sourceLabel,
                    ),
                    if (pinned)
                      const _NoteMetaChip(
                        icon: Icons.push_pin_rounded,
                        label: 'Pinned',
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = _visibleNotes;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final pageHorizontalPadding = AppLayoutTokens.pageHorizontalPaddingForWidth(
      screenWidth,
    );
    final pageVerticalPadding = AppLayoutTokens.pageVerticalPaddingForWidth(
      screenWidth,
    );

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _loadNotes,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                pageHorizontalPadding,
                pageVerticalPadding,
                pageHorizontalPadding,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppLayoutTokens.pageContentMaxWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const InlineBannerAdSlot(
                          placement: BannerAdPlacement.notesTop,
                        ),
                        AppSectionHeader(
                          eyebrow: 'Notes',
                          title: 'Capture and revise quickly',
                          description:
                              'Keep lecture notes and review drafts together.',
                          icon: Icons.menu_book_rounded,
                          accentColor: theme.colorScheme.primary,
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _searchController,
                          decoration: InputDecoration(
                            hintText: 'Search notes by title or content',
                            prefixIcon: const Icon(Icons.search_rounded),
                            suffixIcon: _searchController.text.isEmpty
                                ? null
                                : IconButton(
                                    onPressed: _searchController.clear,
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_cardRadius),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('All'),
                              selected: _sourceFilter == 'all',
                              onSelected: (_) => setState(() {
                                _sourceFilter = 'all';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                            ChoiceChip(
                              label: const Text('Pinned'),
                              selected: _sourceFilter == 'pinned',
                              onSelected: (_) => setState(() {
                                _sourceFilter = 'pinned';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                            ChoiceChip(
                              label: const Text('Manual'),
                              selected: _sourceFilter == 'manual',
                              onSelected: (_) => setState(() {
                                _sourceFilter = 'manual';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                            ChoiceChip(
                              label: const Text('Imported'),
                              selected: _sourceFilter == 'imported',
                              onSelected: (_) => setState(() {
                                _sourceFilter = 'imported';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('Recent'),
                              selected: _sortMode == 'recent',
                              onSelected: (_) => setState(() {
                                _sortMode = 'recent';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                            ChoiceChip(
                              label: const Text('Title A-Z'),
                              selected: _sortMode == 'title',
                              onSelected: (_) => setState(() {
                                _sortMode = 'title';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                            ChoiceChip(
                              label: const Text('Longest'),
                              selected: _sortMode == 'longest',
                              onSelected: (_) => setState(() {
                                _sortMode = 'longest';
                                _recomputeVisibleNotes();
                              }),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppSectionCard(
                          accentColor: theme.colorScheme.primary,
                          backgroundColor: Color.alphaBlend(
                            theme.colorScheme.primary.withValues(alpha: 0.025),
                            theme.colorScheme.surface,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(
                              AppLayoutTokens.panelPadding,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      _editingNoteId == null
                                          ? 'Create Note'
                                          : 'Edit Note',
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary
                                            .withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        '$_wordCount words',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: theme.colorScheme.primary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Save lecture notes, review cues, and quick summaries.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                TextField(
                                  controller: _titleController,
                                  decoration: const InputDecoration(
                                    labelText: 'Title',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                SizedBox(
                                  height: 160,
                                  child: TextField(
                                    controller: _contentController,
                                    maxLines: null,
                                    expands: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Write your study note',
                                      alignLabelWithHint: true,
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Quick templates',
                                  style: theme.textTheme.labelLarge,
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    ActionChip(
                                      label: const Text('Lecture Summary'),
                                      onPressed: () => _applyTemplate(
                                        'Lecture Summary',
                                        'Topic:\nKey ideas:\nDefinitions:\nExamples:\nQuestions to review:',
                                      ),
                                    ),
                                    ActionChip(
                                      label: const Text('Exam Revision'),
                                      onPressed: () => _applyTemplate(
                                        'Exam Revision',
                                        'Chapter:\nMust-remember formulas:\nCommon mistakes:\nPractice prompts:',
                                      ),
                                    ),
                                    ActionChip(
                                      label: const Text('Flashcards Seed'),
                                      onPressed: () => _applyTemplate(
                                        'Flashcards Seed',
                                        'Term 1: Definition\nTerm 2: Definition\nTerm 3: Definition',
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                if (_saveErrorMessage != null) ...[
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.errorContainer,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _saveErrorMessage!,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onErrorContainer,
                                              ),
                                        ),
                                        const SizedBox(height: 8),
                                        TextButton.icon(
                                          onPressed: _isSaving
                                              ? null
                                              : _saveNote,
                                          icon: const Icon(
                                            Icons.refresh_rounded,
                                          ),
                                          label: const Text('Retry save'),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    final compact = constraints.maxWidth < 360;
                                    final saveButton = FilledButton.icon(
                                      onPressed: _isSaving ? null : _saveNote,
                                      icon: const Icon(Icons.save_rounded),
                                      label: Text(
                                        _isSaving
                                            ? 'Saving...'
                                            : (_editingNoteId == null
                                                  ? 'Save note'
                                                  : 'Update note'),
                                      ),
                                      style: FilledButton.styleFrom(
                                        minimumSize: const Size(
                                          0,
                                          _buttonHeight,
                                        ),
                                      ),
                                    );
                                    final clearButton = OutlinedButton.icon(
                                      onPressed: _cancelEditing,
                                      icon: const Icon(Icons.clear_rounded),
                                      label: Text(
                                        _editingNoteId == null
                                            ? 'Clear'
                                            : 'Cancel edit',
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(
                                          0,
                                          _buttonHeight,
                                        ),
                                      ),
                                    );

                                    if (compact) {
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          saveButton,
                                          const SizedBox(height: 10),
                                          clearButton,
                                        ],
                                      );
                                    }

                                    return Row(
                                      children: [
                                        Expanded(child: saveButton),
                                        const SizedBox(width: 10),
                                        Expanded(child: clearButton),
                                      ],
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Your Notes',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  if (_isSelectionMode)
                                    Text(
                                      'Selection mode active',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme.colorScheme.primary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${visible.length}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOut,
                          switchOutCurve: Curves.easeIn,
                          child: !_isSelectionMode
                              ? const SizedBox.shrink()
                              : Card(
                                  key: const ValueKey<String>(
                                    'notes-selection-toolbar',
                                  ),
                                  elevation: 0,
                                  color: theme.colorScheme.secondaryContainer
                                      .withValues(alpha: 0.7),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(
                                      _cardRadius,
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 12,
                                    ),
                                    child: LayoutBuilder(
                                      builder: (context, constraints) {
                                        final compact =
                                            constraints.maxWidth < 430;
                                        final info = Row(
                                          children: [
                                            Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                color: theme.colorScheme.primary
                                                    .withValues(alpha: 0.12),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              alignment: Alignment.center,
                                              child: Icon(
                                                Icons.checklist_rounded,
                                                color:
                                                    theme.colorScheme.primary,
                                              ),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    '${_selectedNoteIds.length} selected',
                                                    style: theme
                                                        .textTheme
                                                        .titleSmall
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                  ),
                                                  Text(
                                                    'Delete notes or clear the current selection.',
                                                    style: theme
                                                        .textTheme
                                                        .bodySmall,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );
                                        final actions = Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          alignment: WrapAlignment.end,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            FilledButton.tonalIcon(
                                              onPressed:
                                                  _confirmDeleteSelectedNotes,
                                              icon: const Icon(
                                                Icons.delete_rounded,
                                              ),
                                              label: const Text('Delete'),
                                            ),
                                            IconButton(
                                              tooltip: 'Cancel selection',
                                              onPressed: _clearSelectionMode,
                                              icon: const Icon(
                                                Icons.close_rounded,
                                              ),
                                            ),
                                          ],
                                        );

                                        if (compact) {
                                          return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              info,
                                              const SizedBox(height: 10),
                                              Align(
                                                alignment:
                                                    Alignment.centerRight,
                                                child: actions,
                                              ),
                                            ],
                                          );
                                        }

                                        return Row(
                                          children: [
                                            Expanded(child: info),
                                            const SizedBox(width: 8),
                                            actions,
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                ),
                        ),
                        if (_isSelectionMode) const SizedBox(height: 10),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (_isLoading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                ),
              )
            else if (visible.isEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  pageHorizontalPadding,
                  0,
                  pageHorizontalPadding,
                  0,
                ),
                sliver: SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: AppLayoutTokens.pageContentMaxWidth,
                      ),
                      child: const AppEmptyStateCard(
                        icon: Icons.sticky_note_2_outlined,
                        title: 'No notes found',
                        message: 'Create a note or change the active filters.',
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  pageHorizontalPadding,
                  0,
                  pageHorizontalPadding,
                  0,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: AppLayoutTokens.pageContentMaxWidth,
                        ),
                        child: _buildNoteCard(theme, visible[index]),
                      ),
                    ),
                    childCount: visible.length,
                    addAutomaticKeepAlives: false,
                    addRepaintBoundaries: true,
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}

class _NoteMetaChip extends StatelessWidget {
  const _NoteMetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.8),
        ),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.primary),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.52,
            ),
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              softWrap: true,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
