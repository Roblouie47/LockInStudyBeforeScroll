import 'package:flutter/material.dart';

import '../../../core/services/referral_coupon_service.dart';

class DisplayNameSetupGate extends StatefulWidget {
  const DisplayNameSetupGate({
    super.key,
    required this.onSave,
    required this.onCompleted,
    this.initialDisplayName,
  });

  final Future<DisplayNameSetResult> Function(String displayName) onSave;
  final VoidCallback onCompleted;
  final String? initialDisplayName;

  @override
  State<DisplayNameSetupGate> createState() => _DisplayNameSetupGateState();
}

class _DisplayNameSetupGateState extends State<DisplayNameSetupGate> {
  late final TextEditingController _displayNameController;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _displayNameController = TextEditingController(
      text: widget.initialDisplayName?.trim() ?? '',
    );
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) {
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final result = await widget.onSave(_displayNameController.text);
    if (!mounted) {
      return;
    }

    if (result.ok) {
      widget.onCompleted();
      return;
    }

    setState(() {
      _saving = false;
      _error = (result.error == null || result.error!.trim().isEmpty)
          ? 'Please enter a valid display name to continue.'
          : result.error!.trim();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.scrim.withValues(alpha: 0.66),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Material(
                color: theme.colorScheme.surface,
                elevation: 14,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Set your display name',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Pick a public name for referrals and leaderboard ranking. You can continue only after saving a valid name.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _displayNameController,
                        enabled: !_saving,
                        autofocus: true,
                        maxLength: 24,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          labelText: 'Display name',
                          hintText: 'e.g. Alex_21',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _saving ? null : _submit,
                        icon: Icon(
                          _saving
                              ? Icons.sync_rounded
                              : Icons.verified_user_rounded,
                        ),
                        label: Text(
                          _saving ? 'Saving...' : 'Save and Continue',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
