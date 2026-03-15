import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/services/billing_service.dart';
import '../../../core/services/file_text_extraction_service.dart';
import '../../../core/services/note_to_quiz_service.dart';
import '../../../core/services/onboarding_service.dart';
import '../../../core/services/quiz_personalization_service.dart';
import '../../../core/services/sync_queue_service.dart';
import '../../quiz/presentation/quiz_unlock_screen.dart';

class StudyUploadScreen extends StatefulWidget {
  const StudyUploadScreen({
    super.key,
    this.guidedMode = false,
    this.onGuidedGenerateComplete,
  });

  final bool guidedMode;
  final Future<void> Function()? onGuidedGenerateComplete;

  @override
  State<StudyUploadScreen> createState() => _StudyUploadScreenState();
}

class _StudyUploadScreenState extends State<StudyUploadScreen> {
  static const _cardRadius = AppLayoutTokens.cardRadius;
  static const _buttonHeight = AppLayoutTokens.buttonHeight;

  final _db = DatabaseHelper.instance;
  final _service = NoteToQuizService();
  final _sync = SyncQueueService.instance;
  final _titleController = TextEditingController();
  final _textController = TextEditingController();

  String _difficulty = 'medium';
  bool _exactMode = false;
  Set<QuizType> _selectedQuizTypes = allQuizTypes();
  String? _selectedFilePath;
  List<StudyFileModel> _files = const [];
  bool _isExtracting = false;
  bool _isGenerating = false;
  bool _isWeakRegenerating = false;
  String _setupStatus = 'Ready to upload and generate quiz questions.';
  BillingSnapshot? _billingSnapshot;
  List<WeakTopicPerformance> _weakTopics = const [];

  @override
  void initState() {
    super.initState();
    _loadFiles();
    _loadBilling();
    _loadWeakTopics();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _loadFiles() async {
    final files = await _db.getStudyFiles();
    if (!mounted) {
      return;
    }
    setState(() => _files = files);
  }

  Future<void> _loadBilling() async {
    final hasAccess = await BillingService.hasEntitlementAccess();
    final snapshot =
        await BillingService.getSnapshot(refreshIfStale: !hasAccess);
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
  }

  Future<void> _loadWeakTopics() async {
    final weakTopics = await QuizPersonalizationService.getWeakTopics();
    if (!mounted) {
      return;
    }
    setState(() => _weakTopics = weakTopics);
  }

  bool get _canUsePremium =>
      _billingSnapshot != null &&
      _billingSnapshot!.verifiedPurchase &&
      (_billingSnapshot!.storeAvailable ||
          _billingSnapshot!.offlineGraceActive);

  String _buildExtractionHintMessage(String fileNameOrPath) {
    final fileName = _extractFileName(fileNameOrPath) ?? fileNameOrPath;
    return 'Selected $fileName. Automatic text extraction found limited readable text; paste notes to improve quiz quality if needed.';
  }

  Future<bool> _ensurePremiumAccess() async {
    final hasAccess = await BillingService.hasEntitlementAccess();
    if (!mounted) {
      return hasAccess;
    }
    final snapshot =
        await BillingService.getSnapshot(refreshIfStale: !hasAccess);
    if (mounted) {
      setState(() => _billingSnapshot = snapshot);
    }
    return hasAccess;
  }

  Future<void> _pickFile() async {
    setState(() {
      _isExtracting = true;
      _setupStatus = 'Selecting file...';
    });

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: false,
      );

      final file = result?.files.single;
      if (file == null || file.path == null) {
        if (mounted) {
          setState(() {
            _isExtracting = false;
            _setupStatus = 'Upload skipped. Select a study file to continue.';
          });
        }
        return;
      }

      if (mounted) {
        setState(() => _setupStatus = 'Extracting readable text from file...');
      }

      final extracted =
          await FileTextExtractionService.extractTextFromFile(file.path!);
      if (!mounted) {
        return;
      }

      if (extracted.trim().isEmpty) {
        final hintMessage = _buildExtractionHintMessage(file.name);
        setState(() {
          _selectedFilePath = file.path;
          _titleController.text = file.name;
          _textController.clear();
          _isExtracting = false;
          _setupStatus = hintMessage;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(hintMessage)),
        );
        await OnboardingService.markUploaded();
        return;
      }

      setState(() {
        _selectedFilePath = file.path;
        _titleController.text = file.name;
        _textController.text = extracted;
        _isExtracting = false;
        _setupStatus = 'File ready. Generate quiz questions to continue setup.';
      });
      await OnboardingService.markUploaded();
    } on PlatformException catch (e) {
      if (!mounted) {
        return;
      }
      final message = (e.message != null && e.message!.trim().isNotEmpty)
          ? e.message!
          : 'Could not read that file. Try a different file format.';
      setState(() {
        _isExtracting = false;
        _setupStatus = 'Upload failed. Try a different file or paste notes.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isExtracting = false;
        _setupStatus = 'Upload failed. Try a different file or paste notes.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Upload failed unexpectedly. Please try again.')),
      );
    }
  }

  Future<void> _generate({bool guidedStep = false}) async {
    final premiumOk = await _ensurePremiumAccess();
    if (!premiumOk) {
      if (mounted) {
        setState(() =>
            _setupStatus = 'Unable to verify access right now. Please retry.');
      }
      return;
    }

    final title = _titleController.text.trim();
    final text = _textController.text;
    if (title.isEmpty && text.trim().isEmpty && _selectedFilePath == null) {
      return;
    }
    if (_selectedQuizTypes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select at least one quiz type.')),
        );
      }
      return;
    }

    try {
      setState(() {
        _isGenerating = true;
        _setupStatus = 'Generating quiz questions...';
      });
      final result = await _service.createQuestionsAndSave(
        title: title,
        rawNoteText: text,
        filePath: _selectedFilePath,
        difficulty: _difficulty,
        exactMode: _exactMode,
        quizTypes: _selectedQuizTypes,
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Generated ${result.questionCount} questions.')),
      );
      await OnboardingService.markGenerated();
      await _sync.enqueueChange(
        entityType: 'quiz_generation',
        action: 'create',
        payload: {
          'id': '${result.noteId}_${DateTime.now().millisecondsSinceEpoch}',
          'note_id': result.noteId,
          'question_count': result.questionCount,
          'difficulty': _difficulty,
          'quiz_types': _selectedQuizTypes.map((e) => e.id).toList(),
          'source_file': _extractFileName(_selectedFilePath),
          'created_at': DateTime.now().toIso8601String(),
        },
      );
      setState(() {
        _setupStatus = 'Quiz generated. Start any quiz set to complete setup.';
      });
      _selectedFilePath = null;
      _titleController.clear();
      _textController.clear();
      await _loadFiles();
      await _loadWeakTopics();

      if (guidedStep && widget.onGuidedGenerateComplete != null) {
        await widget.onGuidedGenerateComplete!();
      }
    } on StateError catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _setupStatus = e.message);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() =>
          _setupStatus = 'Generation failed. Review content and try again.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content:
                Text('Generation failed. Check file content and try again.')),
      );
    } finally {
      if (mounted) {
        setState(() => _isGenerating = false);
      }
    }
  }

  Future<void> _regenerateWeakTopicsOnly() async {
    final premiumOk = await _ensurePremiumAccess();
    if (!premiumOk) {
      if (mounted) {
        setState(() =>
            _setupStatus = 'Unable to verify access right now. Please retry.');
      }
      return;
    }

    if (_weakTopics.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'No weak topics yet. Complete more quiz attempts first.')),
        );
      }
      return;
    }

    var content = _textController.text.trim();
    if (content.isEmpty && _selectedFilePath != null) {
      content = (await FileTextExtractionService.extractTextFromFile(
              _selectedFilePath!))
          .trim();
    }
    if (content.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Add source notes or select a file first.')),
        );
      }
      return;
    }

    setState(() {
      _isWeakRegenerating = true;
      _setupStatus = 'Regenerating weak-topic-only questions...';
    });

    try {
      final difficulty =
          await QuizPersonalizationService.suggestDifficultyForWeakAreas(
        _exactMode ? 'exact' : _difficulty,
      );
      final noteId = await _db.insertNote(
        NoteModel(
          title: (_titleController.text.trim().isEmpty
              ? 'Weak Topic Regeneration'
              : _titleController.text.trim()),
          content: content,
          sourceType: _selectedFilePath == null ? 'manual' : 'file',
          createdAt: DateTime.now(),
        ),
      );

      final regenerated =
          await QuizPersonalizationService.generateWeakTopicQuestions(
        noteId: noteId,
        noteText: content,
        difficulty: difficulty,
        quizTypes: _selectedQuizTypes,
        targetCount: 10,
        sourceFile: _extractFileName(_selectedFilePath),
      );

      if (regenerated.isEmpty) {
        if (mounted) {
          setState(() => _setupStatus =
              'No weak-topic questions could be generated from current notes.');
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text(
                    'No weak-topic questions generated. Try richer notes.')),
          );
        }
        return;
      }

      await _db.insertQuestions(regenerated);
      await _sync.enqueueChange(
        entityType: 'quiz_generation',
        action: 'create',
        payload: {
          'id': '${noteId}_${DateTime.now().millisecondsSinceEpoch}',
          'note_id': noteId,
          'question_count': regenerated.length,
          'difficulty': difficulty,
          'mode': 'weak_topic_regeneration',
          'quiz_types': _selectedQuizTypes.map((e) => e.id).toList(),
          'source_file': _extractFileName(_selectedFilePath),
          'created_at': DateTime.now().toIso8601String(),
        },
      );

      if (mounted) {
        setState(() => _setupStatus =
            'Weak-topic-only questions regenerated successfully.');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Generated ${regenerated.length} weak-topic questions.')),
        );
      }
      await _loadFiles();
      await _loadWeakTopics();
    } catch (_) {
      if (mounted) {
        setState(() => _setupStatus = 'Weak-topic regeneration failed.');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content:
                  Text('Weak-topic regeneration failed. Please try again.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isWeakRegenerating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (widget.guidedMode) ...[
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(_cardRadius),
                ),
                color: theme.colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('2-minute setup: Step 1/2',
                          style: theme.textTheme.titleMedium),
                      const SizedBox(height: 8),
                      Text(
                        'Auto-fill sample notes and generate your first quiz set.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: _isGenerating
                            ? null
                            : () async {
                                _titleController.text = 'Guided Setup Sample';
                                _textController.text =
                                    'Focus habits improve when distraction triggers are blocked and replaced with short recall practice. Study in small sessions, summarize key concepts, and verify understanding with quick multiple-choice checks.';
                                await OnboardingService.markUploaded();
                                await _generate(guidedStep: true);
                              },
                        icon: const Icon(Icons.play_circle_rounded),
                        label: const Text('Run guided step'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(_buttonHeight),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compactHeight = constraints.maxHeight < 760;
                  final editorHeight = compactHeight ? 180.0 : 240.0;
                  final listHeight = compactHeight ? 180.0 : 240.0;

                  return SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _titleController,
                          decoration: const InputDecoration(
                            labelText: 'Study file title',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Difficulty',
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _DifficultyChip(
                              label: 'Easy',
                              selected: _difficulty == 'easy' && !_exactMode,
                              onTap: () => setState(() {
                                _difficulty = 'easy';
                                _exactMode = false;
                              }),
                            ),
                            _DifficultyChip(
                              label: 'Medium',
                              selected: _difficulty == 'medium' && !_exactMode,
                              onTap: () => setState(() {
                                _difficulty = 'medium';
                                _exactMode = false;
                              }),
                            ),
                            _DifficultyChip(
                              label: 'Hard',
                              selected: _difficulty == 'hard' && !_exactMode,
                              onTap: () => setState(() {
                                _difficulty = 'hard';
                                _exactMode = false;
                              }),
                            ),
                            _DifficultyChip(
                              label: 'Exact',
                              selected: _exactMode,
                              onTap: () => setState(() {
                                _difficulty = 'exact';
                                _exactMode = true;
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Quiz types (single or mixed)',
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: QuizType.values.map((type) {
                            final selected = _selectedQuizTypes.contains(type);
                            return FilterChip(
                              label: Text(type.label),
                              selected: selected,
                              visualDensity: VisualDensity.compact,
                              onSelected: (value) {
                                setState(() {
                                  if (value) {
                                    _selectedQuizTypes = {
                                      ..._selectedQuizTypes,
                                      type
                                    };
                                  } else {
                                    final next = {..._selectedQuizTypes}
                                      ..remove(type);
                                    _selectedQuizTypes = next;
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 10),
                        Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(_cardRadius),
                          ),
                          color: theme.colorScheme.surfaceContainerHighest,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                if (_isExtracting || _isGenerating)
                                  const SizedBox(
                                    height: 16,
                                    width: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2.2),
                                  )
                                else
                                  const Icon(
                                      Icons.check_circle_outline_rounded),
                                const SizedBox(width: 10),
                                Expanded(child: Text(_setupStatus)),
                              ],
                            ),
                          ),
                        ),
                        if (_weakTopics.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Current weak topics: ${_weakTopics.map((e) => e.topic).join(', ')}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: editorHeight,
                          child: TextField(
                            controller: _textController,
                            maxLines: null,
                            expands: true,
                            decoration: const InputDecoration(
                              labelText: 'Extracted text or plain notes',
                              border: OutlineInputBorder(),
                              alignLabelWithHint: true,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _isExtracting || _isGenerating
                                    ? null
                                    : _pickFile,
                                icon: const Icon(Icons.upload_file_rounded),
                                label: const Text('Upload file'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _isExtracting ||
                                        _isGenerating ||
                                        _isWeakRegenerating
                                    ? null
                                    : () => _generate(),
                                icon: const Icon(Icons.auto_awesome_rounded),
                                label: Text(_isGenerating
                                    ? 'Generating...'
                                    : 'Generate quiz'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, _buttonHeight),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _isExtracting ||
                                    _isGenerating ||
                                    _isWeakRegenerating
                                ? null
                                : _regenerateWeakTopicsOnly,
                            icon: const Icon(Icons.refresh_rounded),
                            label: Text(
                              _isWeakRegenerating
                                  ? 'Regenerating weak topics...'
                                  : 'Regenerate weak-topic questions',
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, _buttonHeight),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (!_canUsePremium)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Card(
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(_cardRadius),
                              ),
                              color: theme.colorScheme.errorContainer,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Text(
                                  _billingSnapshot?.statusMessage ??
                                      'Premium verification is required to generate quizzes from uploads.',
                                ),
                              ),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Source file quiz sets',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: listHeight,
                          child: _files.isEmpty
                              ? const Center(
                                  child: Text('No uploaded files yet.'))
                              : ListView.builder(
                                  itemCount: _files.length,
                                  itemBuilder: (context, index) {
                                    final file = _files[index];
                                    return Card(
                                      shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(_cardRadius),
                                      ),
                                      child: ListTile(
                                        title: Text(file.fileName),
                                        subtitle:
                                            Text('Type: ${file.fileType}'),
                                        trailing: FilledButton.tonal(
                                          onPressed: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    QuizUnlockScreen(
                                                  packageName:
                                                      'manual.practice.session',
                                                  requiredCorrectAnswers: 3,
                                                  initialDifficulty:
                                                      _difficulty,
                                                  initialSourceFile:
                                                      file.fileName,
                                                  initialQuizTypeIds:
                                                      _selectedQuizTypes
                                                          .map((e) => e.id)
                                                          .toList(),
                                                ),
                                              ),
                                            );
                                          },
                                          child: const Text('Start Quiz'),
                                          style: FilledButton.styleFrom(
                                            minimumSize:
                                                const Size(0, _buttonHeight),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _extractFileName(String? path) {
    if (path == null || path.trim().isEmpty) {
      return null;
    }
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/');
    return parts.isEmpty ? null : parts.last;
  }
}

class _DifficultyChip extends StatelessWidget {
  const _DifficultyChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }
}
