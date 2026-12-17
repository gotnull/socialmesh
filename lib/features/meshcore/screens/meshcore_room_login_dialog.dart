// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2025-2026 gotnull (developer@socialmesh.app)

// Room server login sheet. `CMD_SEND_LOGIN 0x1A` is the same request
// the repeater admin login sends; the room answers with the access it
// grants. An empty password is valid: a room with no guest password
// accepts it, and so does a room that still lists this client.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/l10n_extension.dart';
import '../../../core/safety/lifecycle_mixin.dart';
import '../../../core/theme.dart';
import '../../../core/widgets/animations.dart';
import '../../../core/widgets/app_bottom_sheet.dart';
import '../../../core/widgets/primary_gradient_button.dart';
import '../../../models/meshcore_contact.dart';
import '../../../providers/app_providers.dart';
import '../../../providers/meshcore_providers.dart';
import '../../../services/meshcore/protocol/meshcore_messages.dart';
import '../../../utils/snackbar.dart';
import '../providers/meshcore_room_access_provider.dart';

const int _kMeshCoreRoomPasswordMaxLength = 64;

/// Opens the room login sheet. Returns `true` when the room accepted the
/// login, at any access level, and `false` on cancel, refusal or timeout.
Future<bool> showMeshCoreRoomLoginDialog(
  BuildContext context, {
  required MeshCoreContact contact,
}) async {
  final result = await AppBottomSheet.show<MeshCoreLoginResult>(
    context: context,
    child: _MeshCoreRoomLoginSheet(contact: contact),
  );
  if (!context.mounted) return false;
  final l10n = context.l10n;
  if (result == null) return false;
  if (!result.delivered) {
    showErrorSnackBar(context, l10n.meshcoreRepeaterAdminLoginFailed);
    return false;
  }
  showSuccessSnackBar(
    context,
    result.canPost
        ? l10n.meshcoreRoomLoginSuccess(contact.name)
        : l10n.meshcoreRoomLoginReadOnly(contact.name),
  );
  return true;
}

class _MeshCoreRoomLoginSheet extends ConsumerStatefulWidget {
  final MeshCoreContact contact;
  const _MeshCoreRoomLoginSheet({required this.contact});

  @override
  ConsumerState<_MeshCoreRoomLoginSheet> createState() =>
      _MeshCoreRoomLoginSheetState();
}

class _MeshCoreRoomLoginSheetState
    extends ConsumerState<_MeshCoreRoomLoginSheet>
    with LifecycleSafeMixin<_MeshCoreRoomLoginSheet> {
  final TextEditingController _passwordController = TextEditingController();
  bool _busy = false;
  bool _remember = false;

  @override
  void initState() {
    super.initState();
    _loadRememberedPassword();
  }

  Future<void> _loadRememberedPassword() async {
    final saved = await ref
        .read(secureStorageProvider)
        .getMeshCoreRoomPassword(widget.contact.publicKeyHex);
    if (!mounted || saved == null) return;
    // A password typed while the keychain read was in flight wins.
    if (_passwordController.text.isNotEmpty) return;
    setState(() {
      _passwordController.text = saved;
      _remember = true;
    });
  }

  void _setRemember(bool value) {
    HapticFeedback.selectionClick();
    setState(() => _remember = value);
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _onSubmit() async {
    final l10n = context.l10n;
    if (ref.read(meshCoreSessionProvider) == null) {
      showErrorSnackBar(context, l10n.meshcoreNotConnectedToDevice);
      return;
    }
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final result = await ref
        .read(meshCoreRoomAccessProvider.notifier)
        .login(widget.contact, _passwordController.text, remember: _remember);
    if (!mounted) return;
    if (result == null) {
      setState(() => _busy = false);
      showErrorSnackBar(context, l10n.meshcoreNotConnectedToDevice);
      return;
    }
    navigator.pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.meshcoreRoomLoginTitle,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: AppTheme.spacing4),
        Text(
          l10n.meshcoreRoomLoginSubtitle(widget.contact.name),
          style: TextStyle(color: context.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: AppTheme.spacing16),
        TextField(
          key: const ValueKey('meshcore-room-login-password'),
          controller: _passwordController,
          autofocus: true,
          obscureText: true,
          maxLength: _kMeshCoreRoomPasswordMaxLength,
          enabled: !_busy,
          inputFormatters: [FilteringTextInputFormatter.deny(RegExp(r'[ ]'))],
          onSubmitted: (_) => _busy ? null : _onSubmit(),
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
          style: TextStyle(color: context.textPrimary),
          decoration: InputDecoration(
            labelText: l10n.meshcoreRoomLoginPasswordLabel,
            labelStyle: TextStyle(color: context.textSecondary),
            filled: true,
            fillColor: context.background,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.radius8),
              borderSide: BorderSide(color: context.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.radius8),
              borderSide: BorderSide(color: context.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppTheme.radius8),
              borderSide: BorderSide(color: context.accentColor),
            ),
            prefixIcon: Icon(
              Icons.lock_outline_rounded,
              color: context.textSecondary,
            ),
            counterText: '',
          ),
        ),
        const SizedBox(height: AppTheme.spacing8),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : () => _setRemember(!_remember),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.meshcoreRoomLoginRememberPassword,
                  style: TextStyle(color: context.textPrimary),
                ),
              ),
              ThemedSwitch(
                key: const ValueKey('meshcore-room-login-remember'),
                value: _remember,
                onChanged: _busy ? null : _setRemember,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppTheme.spacing16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _busy ? null : () => safeNavigatorPop(null),
                child: Text(l10n.meshcoreCancel),
              ),
            ),
            const SizedBox(width: AppTheme.spacing12),
            Expanded(
              child: PrimaryGradientButton(
                key: const ValueKey('meshcore-room-login-submit'),
                label: l10n.meshcoreRoomLoginAction,
                icon: Icons.login_rounded,
                onPressed: _busy ? null : _onSubmit,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
