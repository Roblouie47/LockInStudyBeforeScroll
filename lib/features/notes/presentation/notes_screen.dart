import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/models/models.dart';
import '../../../../core/repositories/local_first_repository.dart';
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
  static const _cardRadius = 16.0;
  static const _buttonHeight = 44.0;
  static const _pinnedNotesKey = 'notes_pinned_ids';
  static const _draftTitleKey = 'notes_draft_title';
  static const _draftContentKey = 'notes_draft_content';

  final _titleController = TextEditingController();
  final _contentController = TextEditingController();
  final _searchController = TextEditingController();
  final _repository = LocalFirstRepository();

  final List<NoteModel> _notes = <NoteModel>[];
  final Set<int> _pinnedIds = <int>{};
  final Set<int> _selectedNoteIds = <int>{};

  Timer? _draftTimer;
  String _sourceFilter = 'all';
  String _sortMode = 'recent';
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
    _loadInitialState();
    _titleController.addListener(_scheduleDraftSave);
    _contentController.addListener(_scheduleDraftSave);
    _searchController.addListener(() {
      if (!mounted) {
        return;
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _titleController.dispose();
    _contentController.dispose();
    _searchController.dispose();
    super.dispose();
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

      notes.sort((a, b) => b.createdAt.compareTo(a.createdAt));

      setState(() {
        _notes
          ..clear()
          ..addAll(notes);
        _pinnedIds.removeWhere((id) => !_notes.any((n) => n.id == id));
        _selectedNoteIds.removeWhere((id) => !_notes.any((n) => n.id == id));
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
      if (error.message == 'NOTE_UPDATE_FAILED') {
        return 'Could not update the note. Refresh and try again.';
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
    _draftTimer = Timer(const Duration(milliseconds: 400), () {
      _saveDraft();
    });
  }

  Future<void> _saveDraft() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_draftTitleKey, _titleController.text);
    await prefs.setString(_draftContentKey, _contentController.text);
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
  }

  Future<void> _clearDraft() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_draftTitleKey);
    await prefs.remove(_draftContentKey);
  }

  Future<void> _saveNote() async {
    final title = _titleController.text.trim();
    final content = _contentController.text.trim();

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
    setState(() {
      _isSaving = true;
      _saveErrorMessage = null;
    });

    try {
      late final int createdOrUpdatedId;
      if (_editingNoteId != null) {
        createdOrUpdatedId = await _repository.replaceNote(
          existingId: _editingNoteId!,
          title: title,
          content: content,
        );
      } else {
        createdOrUpdatedId = await _repository.saveManualNote(
          title: title,
          content: content,
        );
      }

      if (_editingNoteId != null) {
        _pinnedIds.remove(_editingNoteId);
      }
      _pinnedIds.add(createdOrUpdatedId);
      await _persistPinnedIds();

      _titleController.clear();
      _contentController.clear();
      _editingNoteId = null;
      await _clearDraft();
      await _loadNotes();

      if (!mounted) {
        return;
      }
      ModernToast.show(
        context,
        message: wasEditing
            ? 'Note saved successfully.'
            : 'Note saved successfully.',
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
    await _repository.deleteNote(id);
    _pinnedIds.remove(id);
    await _persistPinnedIds();
    if (_editingNoteId == id) {
      _cancelEditing();
    }
    await _loadNotes();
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
    _clearDraft();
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
    });
    _persistPinnedIds();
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

  List<NoteModel> get _visibleNotes {
    final query = _searchController.text.trim().toLowerCase();

    var items = _notes.where((note) {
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
      return note.title.toLowerCase().contains(query) ||
          note.content.toLowerCase().contains(query);
    }).toList();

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

    return items;
  }

  int get _wordCount {
    final text = _contentController.text.trim();
    if (text.isEmpty) {
      return 0;
    }
    return text
        .split(RegExp(r'\s+'))
        .where((word) => word.trim().isNotEmpty)
        .length;
  }

  Future<void> _openPreview(NoteModel note, {bool startInEdit = false}) async {
    final id = note.id;
    final titleController = TextEditingController(text: note.title);
    final contentController = TextEditingController(text: note.content);
    var isEditing = startInEdit;
    var isUpdating = false;
    String? inlineSaveError;

    try {
      await showModalBottomSheet<void>(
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
                if (id == null || isUpdating) {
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
                    context,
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
                  final updatedId = await _repository.replaceNote(
                    existingId: id,
                    title: nextTitle,
                    content: nextContent,
                  );

                  _pinnedIds.remove(id);
                  _pinnedIds.add(updatedId);
                  await _persistPinnedIds();
                  await _loadNotes();
                  if (!mounted) {
                    return;
                  }
                  ModernToast.show(
                    this.context,
                    message: 'Updated note.',
                    type: ToastType.success,
                  );
                  if (context.mounted) {
                    Navigator.of(context).pop();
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
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    16 + MediaQuery.of(context).viewInsets.bottom,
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
                        Flexible(
                          child: SingleChildScrollView(
                            child: Text(
                              note.content,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: isEditing
                                  ? () => setSheetState(() => isEditing = false)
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
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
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
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      titleController.dispose();
      contentController.dispose();
    }
  }

  String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    final hh = date.hour.toString().padLeft(2, '0');
    final mm = date.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = _visibleNotes;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _loadNotes,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            Text('Notes', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Capture, pin, search, and revise study notes quickly.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search notes by title or content',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        },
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
                  onSelected: (_) => setState(() => _sourceFilter = 'all'),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Pinned'),
                  selected: _sourceFilter == 'pinned',
                  onSelected: (_) => setState(() => _sourceFilter = 'pinned'),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Manual'),
                  selected: _sourceFilter == 'manual',
                  onSelected: (_) => setState(() => _sourceFilter = 'manual'),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Imported'),
                  selected: _sourceFilter == 'imported',
                  onSelected: (_) => setState(() => _sourceFilter = 'imported'),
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
                  onSelected: (_) => setState(() => _sortMode = 'recent'),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Title A-Z'),
                  selected: _sortMode == 'title',
                  onSelected: (_) => setState(() => _sortMode = 'title'),
                  visualDensity: VisualDensity.compact,
                ),
                ChoiceChip(
                  label: const Text('Longest'),
                  selected: _sortMode == 'longest',
                  onSelected: (_) => setState(() => _sortMode = 'longest'),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(_cardRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _editingNoteId == null
                                ? 'Create Note'
                                : 'Edit Note',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        Text(
                          '$_wordCount words',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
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
                    Text('Quick templates', style: theme.textTheme.labelLarge),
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _saveErrorMessage!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onErrorContainer,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextButton.icon(
                              onPressed: _isSaving ? null : _saveNote,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Retry save'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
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
                              minimumSize: const Size(0, _buttonHeight),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _cancelEditing,
                            icon: const Icon(Icons.clear_rounded),
                            label: Text(
                              _editingNoteId == null ? 'Clear' : 'Cancel edit',
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, _buttonHeight),
                            ),
                          ),
                        ),
                      ],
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
                      Text('Your Notes', style: theme.textTheme.titleMedium),
                      if (_isSelectionMode)
                        Text(
                          'Selection mode active',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text('${visible.length}', style: theme.textTheme.bodySmall),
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
                      key: const ValueKey<String>('notes-selection-toolbar'),
                      elevation: 0,
                      color: theme.colorScheme.secondaryContainer.withValues(
                        alpha: 0.7,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(_cardRadius),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary.withValues(
                                  alpha: 0.12,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.checklist_rounded,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${_selectedNoteIds.length} selected',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    'Delete notes or clear the current selection.',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: _confirmDeleteSelectedNotes,
                              icon: const Icon(Icons.delete_rounded),
                              label: const Text('Delete'),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              tooltip: 'Cancel selection',
                              onPressed: _clearSelectionMode,
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            if (_isSelectionMode) const SizedBox(height: 10),
            if (_isLoading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (visible.isEmpty)
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_cardRadius),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: Text(
                    'No notes found. Create a note or change filters.',
                  ),
                ),
              )
            else
              ...visible.map((note) {
                final noteId = note.id;
                final pinned = noteId != null && _pinnedIds.contains(noteId);
                final selected =
                    noteId != null && _selectedNoteIds.contains(noteId);
                return Card(
                  elevation: 0,
                  margin: const EdgeInsets.only(bottom: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_cardRadius),
                    side: selected
                        ? BorderSide(
                            color: theme.colorScheme.primary,
                            width: 1.4,
                          )
                        : BorderSide.none,
                  ),
                  color: selected
                      ? theme.colorScheme.primaryContainer.withValues(
                          alpha: 0.5,
                        )
                      : null,
                  child: ListTile(
                    selected: selected,
                    selectedTileColor: theme.colorScheme.primaryContainer
                        .withValues(alpha: 0.45),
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
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            note.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (pinned)
                          Icon(
                            Icons.push_pin_rounded,
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          note.content,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_formatDate(note.createdAt)} • ${note.sourceType}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                    trailing: _isSelectionMode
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
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
