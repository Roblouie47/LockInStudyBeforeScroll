import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/services/billing_service.dart';
import '../../../core/services/native_channel_service.dart';
import '../../../core/services/note_to_quiz_service.dart';
import '../../../core/services/onboarding_service.dart';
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
  final _db = DatabaseHelper.instance;
  final _service = NoteToQuizService();
  final _sync = SyncQueueService.instance;
  final _titleController = TextEditingController();
  final _textController = TextEditingController();

  String _difficulty = 'medium';
  bool _exactMode = false;
  String? _selectedFilePath;
  List<StudyFileModel> _files = const [];
  bool _isExtracting = false;
  bool _isGenerating = false;
  String _setupStatus = 'Ready to upload and generate quiz questions.';
  BillingSnapshot? _billingSnapshot;

  @override
  void initState() {
    super.initState();
    _loadFiles();
    _loadBilling();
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
    final snapshot = await BillingService.getSnapshot();
    if (!mounted) {
      return;
    }
    setState(() => _billingSnapshot = snapshot);
  }

  bool get _canUsePremium => _billingSnapshot?.verifiedPurchase == true;

  Future<bool> _ensurePremiumAccess() async {
    await _loadBilling();
    if (_canUsePremium) {
      return true;
    }

    if (!mounted) {
      return false;
    }

    final action = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Premium required'),
          content: const Text(
            'Upload-to-quiz generation is available after verified purchase. Buy now or restore an existing purchase.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop('cancel'),
              child: const Text('Cancel'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop('restore'),
              child: const Text('Restore'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop('buy'),
              child: const Text('Buy premium'),
            ),
          ],
        );
      },
    );

    if (action == 'buy') {
      await BillingService.purchasePremium();
    } else if (action == 'restore') {
      await BillingService.restorePurchase();
    }

    await Future<void>.delayed(const Duration(milliseconds: 350));
    await _loadBilling();
    return _canUsePremium;
  }

  Future<void> _pickFile() async {
    setState(() {
      _isExtracting = true;
      _setupStatus = 'Selecting file...';
    });

    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'docx', 'pptx', 'txt'],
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
    final extracted = await NativeChannelService.extractTextFromFile(file.path!);
    if (extracted.trim().isEmpty) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isExtracting = false;
        _setupStatus = 'Could not extract content. Try another file or paste notes.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No readable content found in file.')),
      );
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
  }

  Future<void> _generate({bool guidedStep = false}) async {
    final premiumOk = await _ensurePremiumAccess();
    if (!premiumOk) {
      if (mounted) {
        setState(() => _setupStatus = 'Premium verification required for generation.');
      }
      return;
    }

    final title = _titleController.text.trim();
    final text = _textController.text;
    if (title.isEmpty && text.trim().isEmpty && _selectedFilePath == null) {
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

      if (guidedStep && widget.onGuidedGenerateComplete != null) {
        await widget.onGuidedGenerateComplete!();
      }
    } on StateError catch (e) {
      if (!mounted) {
        return;
      }
      setState(() => _setupStatus = e.message ?? 'Generation failed. Review content and try again.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message ?? 'Generation failed.')),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() => _setupStatus = 'Generation failed. Review content and try again.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Generation failed. Check file content and try again.')),
      );
    } finally {
      if (mounted) {
        setState(() => _isGenerating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (widget.guidedMode) ...[
              Card(
                color: Theme.of(context).colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('2-minute setup: Step 1/2', style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 6),
                      const Text('Tap to auto-fill sample notes and generate your first quiz set.'),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _isGenerating
                            ? null
                            : () async {
                                _titleController.text = 'Guided Setup Sample';
                                _textController.text = 'Focus habits improve when distraction triggers are blocked and replaced with short recall practice. Study in small sessions, summarize key concepts, and verify understanding with quick multiple-choice checks.';
                                await OnboardingService.markUploaded();
                                await _generate(guidedStep: true);
                              },
                        icon: const Icon(Icons.directions_run),
                        label: const Text('Run guided step'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Study file title',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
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
            const SizedBox(height: 8),
            Card(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    if (_isExtracting || _isGenerating)
                      const SizedBox(
                        height: 16,
                        width: 16,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    else
                      const Icon(Icons.check_circle_outline),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_setupStatus)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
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
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isExtracting || _isGenerating ? null : _pickFile,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Upload File'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _isExtracting || _isGenerating ? null : () => _generate(),
                    icon: const Icon(Icons.auto_awesome),
                    label: Text(_isGenerating ? 'Generating...' : 'Generate Quiz'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (!_canUsePremium)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Text('Premium verification is required to generate quizzes from uploads.'),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Source-file quiz sets',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _files.isEmpty
                  ? const Center(child: Text('No uploaded files yet.'))
                  : ListView.builder(
                      itemCount: _files.length,
                      itemBuilder: (context, index) {
                        final file = _files[index];
                        return Card(
                          child: ListTile(
                            title: Text(file.fileName),
                            subtitle: Text('Type: ${file.fileType}'),
                            trailing: FilledButton.tonal(
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => QuizUnlockScreen(
                                      packageName: 'manual.practice.session',
                                      requiredCorrectAnswers: 3,
                                      initialDifficulty: _difficulty,
                                      initialSourceFile: file.fileName,
                                    ),
                                  ),
                                );
                              },
                              child: const Text('Start Quiz'),
                            ),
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
      onSelected: (_) => onTap(),
    );
  }
}
