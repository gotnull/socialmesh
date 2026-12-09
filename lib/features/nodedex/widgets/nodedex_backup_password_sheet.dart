// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

import 'package:flutter/material.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../services/nodedex_backup.dart';

/// Asks for the password of a NodeDex export. For a new export it asks twice
/// and says a forgotten password cannot be recovered. Returns the password,
/// or null if the user cancels.
class NodeDexBackupPasswordSheet extends StatefulWidget {
  const NodeDexBackupPasswordSheet({
    super.key,
    required this.forExport,
    this.errorText,
  });

  final bool forExport;

  /// Shown under the field, for example after a wrong password.
  final String? errorText;

  static Future<String?> show(
    BuildContext context, {
    required bool forExport,
    String? errorText,
  }) => AppBottomSheet.show<String>(
    context: context,
    child: NodeDexBackupPasswordSheet(
      forExport: forExport,
      errorText: errorText,
    ),
  );

  @override
  State<NodeDexBackupPasswordSheet> createState() =>
      _NodeDexBackupPasswordSheetState();
}

class _NodeDexBackupPasswordSheetState
    extends State<NodeDexBackupPasswordSheet> {
  static const int _maxLength = 128;

  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _passwordError;
  String? _confirmError;

  @override
  void initState() {
    super.initState();
    _passwordError = widget.errorText;
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = context.l10n;
    final password = _password.text;
    if (widget.forExport) {
      if (password.length < NodeDexBackupCodec.minPasswordLength) {
        setState(() {
          _passwordError = l10n.nodedexBackupPasswordTooShort(
            NodeDexBackupCodec.minPasswordLength,
          );
          _confirmError = null;
        });
        return;
      }
      if (_confirm.text != password) {
        setState(() {
          _passwordError = null;
          _confirmError = l10n.nodedexBackupPasswordMismatch;
        });
        return;
      }
    } else if (password.isEmpty) {
      return;
    }
    Navigator.pop(context, password);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final body = Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: context.textSecondary);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        BottomSheetHeader(
          icon: Icons.lock_outline,
          title: widget.forExport
              ? l10n.nodedexBackupPasswordTitleExport
              : l10n.nodedexBackupPasswordTitleImport,
          subtitle: widget.forExport
              ? l10n.nodedexBackupPasswordIntroExport
              : l10n.nodedexBackupPasswordIntroImport,
          enableMarquee: false,
        ),
        const SizedBox(height: AppTheme.spacing24),
        BottomSheetTextField(
          controller: _password,
          label: l10n.nodedexBackupPasswordLabel,
          maxLength: _maxLength,
          autofocus: true,
          obscureText: true,
          errorText: _passwordError,
          textCapitalization: TextCapitalization.none,
          onSubmitted: widget.forExport ? null : (_) => _submit(),
        ),
        if (widget.forExport) ...[
          const SizedBox(height: AppTheme.spacing12),
          BottomSheetTextField(
            controller: _confirm,
            label: l10n.nodedexBackupPasswordConfirmLabel,
            maxLength: _maxLength,
            obscureText: true,
            errorText: _confirmError,
            textCapitalization: TextCapitalization.none,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: AppTheme.spacing12),
          Text(l10n.nodedexBackupPasswordWarning, style: body),
        ],
        const SizedBox(height: AppTheme.spacing24),
        BottomSheetButtons(
          cancelLabel: l10n.commonCancel,
          confirmLabel: widget.forExport
              ? l10n.nodedexBackupExportButton
              : l10n.nodedexBackupOpenButton,
          onConfirm: _submit,
        ),
      ],
    );
  }
}
