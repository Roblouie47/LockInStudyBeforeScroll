import 'package:flutter/material.dart';

import '../../../core/db/database_helper.dart';
import '../../../core/models/models.dart';
import '../../../core/models/quiz_type.dart';

enum _QuestionSortMode {
  quizType,
  questionAZ,
}

class QuizSetEditorScreen extends StatefulWidget {
  const QuizSetEditorScreen({
    super.key,
    required this.initialFile,
  });

  final StudyFileModel initialFile;

  @override
  State<QuizSetEditorScreen> createState() => _QuizSetEditorScreenState();
}

class _QuizSetEditorScreenState extends State<QuizSetEditorScreen> {
  final _db = DatabaseHelper.instance;
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _fileNameController;
  late final TextEditingController _fileTypeController;
  late final TextEditingController _extractedTextController;
  final TextEditingController _searchController = TextEditingController();

  bool _loading = true;
  bool _savingSet = false;
  bool _savingQuestion = false;

  late StudyFileModel _currentFile;
  List<QuestionModel> _questions = const [];
  QuizType? _selectedType;
  _QuestionSortMode _sortMode = _QuestionSortMode.quizType;

  @override
  void initState() {
    super.initState();
    _currentFile = widget.initialFile;
    _fileNameController = TextEditingController(text: _currentFile.fileName);
    _fileTypeController = TextEditingController(text: _currentFile.fileType);
    _extractedTextController =
        TextEditingController(text: _currentFile.extractedText);
    _loadQuestions();
  }

  @override
  void dispose() {
    _fileNameController.dispose();
    _fileTypeController.dispose();
    _extractedTextController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadQuestions() async {
    setState(() => _loading = true);
    final rows = await _db.getQuestionsBySourceFile(_currentFile.fileName);
    if (!mounted) {
      return;
    }
    setState(() {
      _questions = rows;
      _loading = false;
    });
  }

  Future<void> _saveQuizSetInfo() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    if (_currentFile.id == null) {
      return;
    }

    setState(() => _savingSet = true);
    final nextFileName = _fileNameController.text.trim();
    final nextFileType = _fileTypeController.text.trim().isEmpty
        ? 'text'
        : _fileTypeController.text.trim();
    final nextExtractedText = _extractedTextController.text.trim();

    final updated = await _db.updateStudyFileQuizSet(
      id: _currentFile.id!,
      oldFileName: _currentFile.fileName,
      fileName: nextFileName,
      fileType: nextFileType,
      extractedText: nextExtractedText,
    );

    if (!mounted) {
      return;
    }

    setState(() => _savingSet = false);

    if (!updated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to save quiz set changes.')),
      );
      return;
    }

    _currentFile = StudyFileModel(
      id: _currentFile.id,
      fileName: nextFileName,
      fileType: nextFileType,
      extractedText: nextExtractedText,
      createdAt: _currentFile.createdAt,
    );

    await _loadQuestions();

    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Quiz set information updated.')),
    );
  }

  List<QuestionModel> get _visibleQuestions {
    final query = _searchController.text.trim().toLowerCase();
    final filtered = _selectedType == null
        ? List<QuestionModel>.from(_questions)
        : _questions
              .where((q) => matchesQuizType(q, _selectedType!))
              .toList(growable: false);

    final searched = query.isEmpty
        ? filtered
        : filtered.where((q) {
            final haystack =
                '${q.question} ${q.options.join(' ')} ${inferQuizType(q).label}'
                    .toLowerCase();
            return haystack.contains(query);
          }).toList(growable: false);

    searched.sort((a, b) {
      switch (_sortMode) {
        case _QuestionSortMode.quizType:
          final typeCompare = inferQuizType(a).label.compareTo(inferQuizType(b).label);
          if (typeCompare != 0) {
            return typeCompare;
          }
          return a.question.toLowerCase().compareTo(b.question.toLowerCase());
        case _QuestionSortMode.questionAZ:
          return a.question.toLowerCase().compareTo(b.question.toLowerCase());
      }
    });

    return searched;
  }

  Map<QuizType, int> get _questionTypeCounts {
    final counts = <QuizType, int>{};
    for (final q in _questions) {
      final type = inferQuizType(q);
      counts[type] = (counts[type] ?? 0) + 1;
    }
    return counts;
  }

  Future<void> _openEditQuestionDialog(QuestionModel question) async {
    final questionController = TextEditingController(text: question.question);
    final optionAController = TextEditingController(text: question.options[0]);
    final optionBController = TextEditingController(text: question.options[1]);
    final optionCController = TextEditingController(text: question.options[2]);
    final optionDController = TextEditingController(text: question.options[3]);

    var correctIndex = question.correctIndex.clamp(0, 3);
    var difficulty = question.difficulty;

    Future<void> save() async {
      if (_savingQuestion) {
        return;
      }

      final nextQuestion = questionController.text.trim();
      final nextA = optionAController.text.trim();
      final nextB = optionBController.text.trim();
      final nextC = optionCController.text.trim();
      final nextD = optionDController.text.trim();

      if (nextQuestion.isEmpty ||
          nextA.isEmpty ||
          nextB.isEmpty ||
          nextC.isEmpty ||
          nextD.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Fill all question and option fields.')),
        );
        return;
      }

      setState(() => _savingQuestion = true);

      final updated = await _db.updateQuestion(
        QuestionModel(
          id: question.id,
          noteId: question.noteId,
          question: nextQuestion,
          options: [nextA, nextB, nextC, nextD],
          correctIndex: correctIndex,
          difficulty: difficulty,
          sourceFile: _currentFile.fileName,
        ),
      );

      if (!mounted) {
        return;
      }

      setState(() => _savingQuestion = false);

      if (!updated) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Question update failed.')),
        );
        return;
      }

      Navigator.of(context).pop(true);
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Edit question'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: questionController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Question text',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: optionAController,
                      decoration: const InputDecoration(
                        labelText: 'Option A',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: optionBController,
                      decoration: const InputDecoration(
                        labelText: 'Option B',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: optionCController,
                      decoration: const InputDecoration(
                        labelText: 'Option C',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: optionDController,
                      decoration: const InputDecoration(
                        labelText: 'Option D',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      initialValue: correctIndex,
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('Correct: A')),
                        DropdownMenuItem(value: 1, child: Text('Correct: B')),
                        DropdownMenuItem(value: 2, child: Text('Correct: C')),
                        DropdownMenuItem(value: 3, child: Text('Correct: D')),
                      ],
                      onChanged: (value) {
                        if (value == null) {
                          return;
                        }
                        setDialogState(() => correctIndex = value);
                      },
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: difficulty,
                      items: const [
                        DropdownMenuItem(value: 'easy', child: Text('Difficulty: Easy')),
                        DropdownMenuItem(value: 'medium', child: Text('Difficulty: Medium')),
                        DropdownMenuItem(value: 'hard', child: Text('Difficulty: Hard')),
                        DropdownMenuItem(value: 'exact', child: Text('Difficulty: Exact')),
                      ],
                      onChanged: (value) {
                        if (value == null) {
                          return;
                        }
                        setDialogState(() => difficulty = value);
                      },
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: save,
                  child: Text(_savingQuestion ? 'Saving...' : 'Save'),
                ),
              ],
            );
          },
        );
      },
    );

    questionController.dispose();
    optionAController.dispose();
    optionBController.dispose();
    optionCController.dispose();
    optionDController.dispose();

    if (saved == true) {
      await _loadQuestions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final visibleQuestions = _visibleQuestions;
    final typeCounts = _questionTypeCounts;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Quiz Set Manager'),
        actions: [
          TextButton(
            onPressed: _savingSet ? null : _saveQuizSetInfo,
            child: Text(
              _savingSet ? 'Saving...' : 'Save Set',
              style: TextStyle(color: Theme.of(context).colorScheme.onPrimary),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final horizontal = constraints.maxWidth >= 980 ? 28.0 : 16.0;
                  return RefreshIndicator(
                    onRefresh: _loadQuestions,
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(horizontal, 16, horizontal, 16),
                  children: [
                    Form(
                      key: _formKey,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Quiz set information',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _fileNameController,
                                decoration: const InputDecoration(
                                  labelText: 'Quiz set name',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Enter a quiz set name.';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _fileTypeController,
                                decoration: const InputDecoration(
                                  labelText: 'File type',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextFormField(
                                controller: _extractedTextController,
                                maxLines: 6,
                                decoration: const InputDecoration(
                                  labelText: 'Extracted source text',
                                  border: OutlineInputBorder(),
                                  alignLabelWithHint: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Questions in this quiz set (${_questions.length})',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Track all generated questions with answers and sort by type.',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _searchController,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Search questions, options, or type',
                                prefixIcon: Icon(Icons.search_rounded),
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilterChip(
                                  label: const Text('All'),
                                  selected: _selectedType == null,
                                  onSelected: (_) {
                                    setState(() => _selectedType = null);
                                  },
                                ),
                                ...studyQuizTypes().map(
                                  (type) => FilterChip(
                                    label: Text(type.label),
                                    selected: _selectedType == type,
                                    onSelected: (_) {
                                      setState(() => _selectedType = type);
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: studyQuizTypes().map((type) {
                                final count = typeCounts[type] ?? 0;
                                return Chip(
                                  label: Text('${type.label}: $count'),
                                );
                              }).toList(growable: false),
                            ),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<_QuestionSortMode>(
                              initialValue: _sortMode,
                              decoration: const InputDecoration(
                                labelText: 'Sort questions by',
                                border: OutlineInputBorder(),
                              ),
                              items: const [
                                DropdownMenuItem(
                                  value: _QuestionSortMode.quizType,
                                  child: Text('Quiz type (A-Z)'),
                                ),
                                DropdownMenuItem(
                                  value: _QuestionSortMode.questionAZ,
                                  child: Text('Question text (A-Z)'),
                                ),
                              ],
                              onChanged: (value) {
                                if (value == null) {
                                  return;
                                }
                                setState(() => _sortMode = value);
                              },
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'Showing ${visibleQuestions.length} question(s)',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (visibleQuestions.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No questions found for the selected type.'),
                        ),
                      )
                    else
                      ...visibleQuestions.map((q) {
                        final type = inferQuizType(q);
                        final labels = ['A', 'B', 'C', 'D'];
                        final safeCorrectIndex =
                            q.correctIndex >= 0 && q.correctIndex < q.options.length
                                ? q.correctIndex
                                : 0;
                        final correctAnswer = q.options[safeCorrectIndex];
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        type.label,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge,
                                      ),
                                    ),
                                    Semantics(
                                      button: true,
                                      label: 'Edit question',
                                      child: TextButton.icon(
                                        onPressed: () => _openEditQuestionDialog(q),
                                        icon: const Icon(Icons.edit_outlined),
                                        label: const Text('Edit'),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(q.question),
                                const SizedBox(height: 8),
                                ...List.generate(q.options.length, (index) {
                                  final correct = index == safeCorrectIndex;
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      '${labels[index]}. ${q.options[index]}${correct ? '  ✓' : ''}',
                                      style: TextStyle(
                                        fontWeight:
                                            correct ? FontWeight.w600 : FontWeight.w400,
                                      ),
                                    ),
                                  );
                                }),
                                const SizedBox(height: 8),
                                Text(
                                  'Correct answer: ${labels[safeCorrectIndex]}. $correctAnswer',
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                );
              },
            ),
      ),
    );
  }
}
