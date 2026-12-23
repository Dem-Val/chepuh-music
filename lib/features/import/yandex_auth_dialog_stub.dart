import 'package:flutter/material.dart';

import '../../core/services/yandex_music_import_service.dart';

class YandexAuthDialog {
  static Future<String?> show(BuildContext context) {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Яндекс Музыка · OAuth Token'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            hintText: 'Вставьте OAuth-токен (y0_...)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              final raw = ctrl.text.trim();
              final extracted =
                  YandexMusicImportService.extractAccessTokenFromUrl(raw) ??
                      raw;
              Navigator.pop(ctx, extracted.isEmpty ? null : extracted);
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }
}
