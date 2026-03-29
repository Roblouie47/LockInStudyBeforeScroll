import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/i18n/app_strings.dart';
import '../../../core/services/data_portability_service.dart';
import '../../../core/services/native_channel_service.dart';
import '../../../core/services/quiz_action_ad_service.dart';
import '../../../core/services/theme_mode_service.dart';
import '../../../core/theme/layout_tokens.dart';
import '../../../core/widgets/app_surfaces.dart';

class DataTrustCenterScreen extends StatefulWidget {
  const DataTrustCenterScreen({super.key});

  @override
  State<DataTrustCenterScreen> createState() => _DataTrustCenterScreenState();
}

class _DataTrustCenterScreenState extends State<DataTrustCenterScreen> {
  static const Map<String, String> _permissionTitles = {
    'usageStats': 'Usage Access',
    'overlay': 'Display Over Other Apps',
    'accessibility': 'Accessibility Service',
  };

  static const Map<String, String> _permissionReasons = {
    'usageStats': 'Needed to detect which app is currently in foreground.',
    'overlay':
        'Needed to show the lock quiz immediately over distracting apps.',
    'accessibility':
        'Optional fallback for device brands where usage events can be delayed. LockIn uses it only to detect the active app window for lock protection and does not read typed text.',
  };

  static const Map<String, String> _permissionIfDenied = {
    'usageStats': 'Without this, app detection can miss launches.',
    'overlay': 'Without this, lock screen cannot appear on top of target apps.',
    'accessibility':
        'Without this, lock still works using Usage Access and Overlay on most devices.',
  };

  bool _busy = false;
  Map<String, dynamic> _permissions = const {};
  double _previewTextScale = 1.0;
  bool _highContrastPreview = false;

  @override
  void initState() {
    super.initState();
    _loadPermissions();
  }

  Future<void> _loadPermissions() async {
    final result = await NativeChannelService.checkPermissions();
    if (!mounted) {
      return;
    }
    setState(() => _permissions = result);
  }

  Future<void> _runBusy(Future<void> Function() action) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Action failed: $e')));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _saveTextToPath({
    required String suggestedName,
    required String content,
  }) async {
    final outputPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save export file',
      fileName: suggestedName,
      allowedExtensions: ['json'],
      type: FileType.custom,
    );

    if (outputPath == null) {
      return;
    }

    final file = File(outputPath);
    await file.writeAsString(content);
  }

  Future<void> _savePdfToPath({
    required String suggestedName,
    required List<int> bytes,
  }) async {
    final outputPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save PDF report',
      fileName: suggestedName,
      allowedExtensions: ['pdf'],
      type: FileType.custom,
    );

    if (outputPath == null) {
      return;
    }

    final file = File(outputPath);
    await file.writeAsBytes(bytes, flush: true);
  }

  Future<void> _exportStatsAndNotes() async {
    await _runBusy(() async {
      final bundle = await DataPortabilityService.exportStatsAndNotes();
      await _saveTextToPath(
        suggestedName: 'lockin_stats_notes_export.json',
        content: bundle.json,
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Exported ${bundle.notesCount} notes, ${bundle.questionCount} questions, ${bundle.statsDays} day stats.',
          ),
        ),
      );
    });
  }

  Future<void> _importStatsAndNotes() async {
    await _runBusy(() async {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final path = picked?.files.single.path;
      if (path == null) {
        return;
      }
      final jsonSource = await File(path).readAsString();
      final notesImported = await DataPortabilityService.importStatsAndNotes(
        jsonSource,
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported $notesImported notes and linked quiz questions from backup.',
          ),
        ),
      );
    });
  }

  Future<void> _exportQuizPack() async {
    await _runBusy(() async {
      final bundle = await DataPortabilityService.exportQuizPack();
      await _saveTextToPath(
        suggestedName: 'lockin_quiz_pack.json',
        content: bundle.json,
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Exported ${bundle.questionCount} quiz questions.'),
        ),
      );
    });
  }

  Future<void> _importQuizPack() async {
    await _runBusy(() async {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      final path = picked?.files.single.path;
      if (path == null) {
        return;
      }
      final jsonSource = await File(path).readAsString();
      final imported = await DataPortabilityService.importQuizPack(jsonSource);
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Imported $imported quiz questions.')),
      );
    });
  }

  Future<void> _exportPdfSummary() async {
    await _runBusy(() async {
      final pdfBytes = await DataPortabilityService.buildPdfSummaryReport();
      await _savePdfToPath(
        suggestedName: 'lockin_weekly_summary.pdf',
        bytes: pdfBytes,
      );
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF summary report generated.')),
      );
    });
  }

  Future<void> _openPermissionSettings(String key) async {
    final title = _permissionTitles[key] ?? key;
    final reason =
        _permissionReasons[key] ?? 'Required for LockIn core protection.';
    final consequence =
        _permissionIfDenied[key] ?? 'Core lock behavior will be limited.';

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(title),
          content: Text('$reason\n\nIf denied: $consequence'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Open settings'),
            ),
          ],
        );
      },
    );

    if (proceed != true || !mounted) {
      return;
    }

    switch (key) {
      case 'usageStats':
        await NativeChannelService.openUsageAccessSettings();
        break;
      case 'overlay':
        await NativeChannelService.openOverlaySettings();
        break;
      case 'accessibility':
        await NativeChannelService.openAccessibilitySettings();
        break;
      default:
        return;
    }
    await _loadPermissions();
  }

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    final theme = Theme.of(context);
    final themeModeService = ThemeModeService.instance;
    final screenWidth = MediaQuery.sizeOf(context).width;

    return SafeArea(
      child: Scaffold(
        appBar: AppBar(title: Text(t.tr('trustCenter'))),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              AppPageFrame(
                padding: EdgeInsets.fromLTRB(
                  AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                  AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth),
                  AppLayoutTokens.pageHorizontalPaddingForWidth(screenWidth),
                  AppLayoutTokens.pageVerticalPaddingForWidth(screenWidth) + 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: LinearProgressIndicator(),
                      ),
                    _buildSectionCard(
                      context,
                      title: 'Appearance',
                      subtitle: 'Choose the look you want across the app.',
                      child: SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: themeModeService.isDarkMode,
                        onChanged: (value) {
                          themeModeService.setDarkMode(value);
                        },
                        title: const Text('Dark mode'),
                        subtitle: const Text(
                          'Use a darker theme across the app.',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSectionCard(
                      context,
                      title: 'Export & Portability',
                      subtitle: 'Export backups, quiz packs, and PDF reports.',
                      child: Column(
                        children: [
                          _actionButton(
                            icon: Icons.upload_file_rounded,
                            label: 'Export stats and notes (JSON)',
                            onPressed: _exportStatsAndNotes,
                          ),
                          _actionButton(
                            icon: Icons.download_rounded,
                            label: 'Import notes backup (JSON)',
                            onPressed: _importStatsAndNotes,
                          ),
                          _actionButton(
                            icon: Icons.library_books_rounded,
                            label: 'Export quiz pack (JSON)',
                            onPressed: _exportQuizPack,
                          ),
                          _actionButton(
                            icon: Icons.playlist_add_check_circle_rounded,
                            label: 'Import quiz pack (JSON)',
                            onPressed: _importQuizPack,
                          ),
                          _actionButton(
                            icon: Icons.picture_as_pdf_rounded,
                            label: 'Export optional PDF summary',
                            onPressed: _exportPdfSummary,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSectionCard(
                      context,
                      title: 'Privacy, Legal, and Support',
                      subtitle: 'Clear disclosures with no hidden policies.',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Privacy policy and data disclosure',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'LockIn stores notes, quizzes, locked apps, and stats on your device. Study content is not uploaded.',
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Terms and monetization',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Create Quiz and Generate Quiz use 30-second rewarded ads when available. If one fails, LockIn shows a fallback.',
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Ad behavior and fallback',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Ads only appear when you start Create Quiz or Generate Quiz. Closing a 30-second ad early stops the action. If an ad fails, you can retry or use the fallback.',
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Support channel',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text('Email: ${QuizActionAdService.supportEmail}'),
                          Text(QuizActionAdService.supportResponseSla),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSectionCard(
                      context,
                      title: 'Why this permission?',
                      subtitle:
                          'What each permission does and what happens if it is off.',
                      child: Column(
                        children: [
                          _permissionRow(
                            title: 'Usage Access',
                            keyName: 'usageStats',
                            status: _permissions['usageStats'] == true,
                            why:
                                'Detects the foreground app so lock rules trigger at the right time.',
                            ifDenied: 'Lock triggers may miss launches.',
                          ),
                          _permissionRow(
                            title: 'Display over other apps',
                            keyName: 'overlay',
                            status: _permissions['overlay'] == true,
                            why:
                                'Shows the quiz gate on top of distracting apps.',
                            ifDenied:
                                'The lock screen cannot be shown immediately.',
                          ),
                          _permissionRow(
                            title: 'Accessibility Service',
                            keyName: 'accessibility',
                            status: _permissions['accessibility'] == true,
                            why:
                                'Backup detection for devices where usage events are delayed.',
                            ifDenied: 'Reliability drops on some devices.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _buildSectionCard(
                      context,
                      title: 'Accessibility and Localization',
                      subtitle:
                          'Preview text size, contrast, labels, and tap targets.',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Text size preview (${_previewTextScale.toStringAsFixed(1)}x)',
                            style: theme.textTheme.titleSmall,
                          ),
                          Slider(
                            value: _previewTextScale,
                            min: 1.0,
                            max: 1.8,
                            divisions: 8,
                            label: '${(_previewTextScale * 100).round()}%',
                            onChanged: (value) =>
                                setState(() => _previewTextScale = value),
                          ),
                          SwitchListTile(
                            value: _highContrastPreview,
                            onChanged: (value) =>
                                setState(() => _highContrastPreview = value),
                            title: const Text('High contrast preview'),
                          ),
                          const SizedBox(height: 8),
                          MediaQuery(
                            data: MediaQuery.of(context).copyWith(
                              textScaler: TextScaler.linear(_previewTextScale),
                            ),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _highContrastPreview
                                    ? Colors.black
                                    : theme.colorScheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'Accessibility preview text for labels, contrast, and readability.',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: _highContrastPreview
                                      ? Colors.white
                                      : null,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Localization: key surfaces are provided in English.',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(subtitle, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _actionButton({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        label: label,
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: onPressed,
            child: Row(
              children: [
                Icon(icon),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _permissionRow({
    required String title,
    required String keyName,
    required bool status,
    required String why,
    required String ifDenied,
  }) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.72),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            const SizedBox(height: 6),
            Text('Why: $why\nIf denied: $ifDenied'),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: () => _openPermissionSettings(keyName),
                icon: Icon(
                  status ? Icons.verified_rounded : Icons.build_rounded,
                ),
                label: Text(status ? 'Enabled' : 'Fix'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
