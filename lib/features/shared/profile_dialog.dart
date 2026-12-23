import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/settings_service.dart';
import '../../core/theme/dotify_theme.dart';

/// Displays the user's local profile avatar (custom image file or the
/// ChePuh Music winter purple panelka frog).
class LocalProfileAvatar extends StatelessWidget {
  final double size;
  final String? avatarPath;
  final VoidCallback? onTap;
  final bool showBorder;

  const LocalProfileAvatar({
    super.key,
    this.size = 34,
    this.avatarPath,
    this.onTap,
    this.showBorder = true,
  });

  @override
  Widget build(BuildContext context) {
    final path = avatarPath ?? context.select<SettingsService, String?>((s) => s.profileAvatarPath);
    final hasFile = !kIsWeb && path != null && path.isNotEmpty && File(path).existsSync();

    final avatar = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: showBorder
            ? Border.all(
                color: DotifyTheme.purpleGlow.withValues(alpha: 0.45),
                width: 1.4,
              )
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: hasFile
          ? Image.file(
              File(path),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _fallback(),
            )
          : _fallback(),
    );

    if (onTap == null) return avatar;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: avatar),
    );
  }

  Widget _fallback() => Image.asset(
        'assets/icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      );
}

/// Dialog for editing the local ChePuh Music profile (nickname & avatar)
/// used across the Dotify left rail and Shared Listening rooms.
class ProfileEditDialog extends StatefulWidget {
  const ProfileEditDialog({super.key});

  static Future<void> show(BuildContext context) => showDialog<void>(
        context: context,
        builder: (_) => const ProfileEditDialog(),
      );

  @override
  State<ProfileEditDialog> createState() => _ProfileEditDialogState();
}

class _ProfileEditDialogState extends State<ProfileEditDialog> {
  late final TextEditingController _nickCtrl;
  String? _avatarPath;

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsService>();
    _nickCtrl = TextEditingController(text: settings.profileNickname);
    _avatarPath = settings.profileAvatarPath;
  }

  @override
  void dispose() {
    _nickCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.image);
      final path = result?.files.single.path;
      if (path != null && path.isNotEmpty && mounted) {
        setState(() => _avatarPath = path);
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    final settings = context.read<SettingsService>();
    await settings.setProfileNickname(_nickCtrl.text);
    await settings.setProfileAvatarPath(_avatarPath);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF101016),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: const BorderSide(color: DotifyTheme.borderHairline),
      ),
      title: const Text(
        'Профиль',
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LocalProfileAvatar(
              size: 76,
              avatarPath: _avatarPath,
              onTap: _pickAvatar,
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: _pickAvatar,
                  icon: const Icon(Icons.photo_outlined, size: 16),
                  label: const Text('Выбрать аватар'),
                ),
                if (_avatarPath != null)
                  TextButton(
                    onPressed: () => setState(() => _avatarPath = null),
                    child: const Text('Сбросить'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nickCtrl,
              maxLength: 24,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Никнейм в комнатах',
                filled: true,
                fillColor: DotifyTheme.bgSurface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: DotifyTheme.borderHairline),
                ),
              ),
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            shape: const StadiumBorder(),
          ),
          onPressed: _save,
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
