import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_windows/webview_windows.dart' as win_wv;

import '../../core/services/yandex_music_import_service.dart';

/// In-app Yandex OAuth login dialog with automatic `#access_token=` capture
/// AND a manual token/URL paste fallback tab.
class YandexAuthDialog {
  static Future<String?> show(BuildContext context) {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _YandexAuthDialogBody(),
    );
  }
}

class _YandexAuthDialogBody extends StatefulWidget {
  const _YandexAuthDialogBody();

  @override
  State<_YandexAuthDialogBody> createState() => _YandexAuthDialogBodyState();
}

class _YandexAuthDialogBodyState extends State<_YandexAuthDialogBody> {
  win_wv.WebviewController? _winCtrl;
  StreamSubscription<String>? _winUrlSub;
  WebViewController? _mobileCtrl;
  bool _ready = false;
  bool _completed = false;
  bool _showPasteTab = false;
  String? _error;
  final TextEditingController _tokenCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _initWindows();
    } else if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      _initMobile();
    } else {
      _showPasteTab = true;
    }
  }

  void _checkUrlForToken(String url) {
    if (_completed) return;
    final token = YandexMusicImportService.extractAccessTokenFromUrl(url);
    if (token != null && token.isNotEmpty) {
      _completed = true;
      if (mounted) Navigator.of(context).pop(token);
    }
  }

  Future<void> _initWindows() async {
    final ctrl = win_wv.WebviewController();
    _winCtrl = ctrl;
    try {
      await ctrl.initialize();
      await ctrl.setBackgroundColor(const Color(0xFF0B0B0F));
      _winUrlSub = ctrl.url.listen(_checkUrlForToken);
      await ctrl.loadUrl(YandexMusicImportService.oauthAuthorizeUrl);
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'WebView2 недоступен: $e';
          _showPasteTab = true;
        });
      }
    }
  }

  void _initMobile() {
    final ctrl = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            _checkUrlForToken(req.url);
            return NavigationDecision.navigate;
          },
          onPageStarted: _checkUrlForToken,
          onPageFinished: _checkUrlForToken,
        ),
      )
      ..loadRequest(Uri.parse(YandexMusicImportService.oauthAuthorizeUrl));
    _mobileCtrl = ctrl;
    _ready = true;
  }

  @override
  void dispose() {
    _winUrlSub?.cancel();
    _winCtrl?.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.music_note_rounded, color: Color(0xFFFFCC00)),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Вход в Яндекс Музыку',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _showPasteTab = !_showPasteTab),
            child: Text(_showPasteTab ? 'Окно входа' : 'Вставить токен'),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: 440,
        child: _showPasteTab
            ? _buildPasteFallback()
            : _buildWebView(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        if (_showPasteTab)
          FilledButton(
            onPressed: () {
              final raw = _tokenCtrl.text.trim();
              final token =
                  YandexMusicImportService.extractAccessTokenFromUrl(raw) ??
                      raw;
              Navigator.of(context).pop(token.isEmpty ? null : token);
            },
            child: const Text('Продолжить'),
          ),
      ],
    );
  }

  Widget _buildWebView() {
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    if (Platform.isWindows && _winCtrl != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: win_wv.Webview(_winCtrl!),
      );
    }
    if (_mobileCtrl != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: WebViewWidget(controller: _mobileCtrl!),
      );
    }
    return _buildPasteFallback();
  }

  Widget _buildPasteFallback() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (_error != null) ...[
          Text(_error!, style: const TextStyle(color: Colors.amber, fontSize: 12)),
          const SizedBox(height: 12),
        ],
        const Text(
          'Откройте официальную страницу входа Яндекса в браузере, подтвердите доступ и скопируйте ссылку из адресной строки (или значение access_token). Токен хранится только локально.',
          style: TextStyle(fontSize: 13.5, height: 1.45),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () {
            launchUrl(
              Uri.parse(YandexMusicImportService.oauthAuthorizeUrl),
              mode: LaunchMode.externalApplication,
            );
          },
          icon: const Icon(Icons.open_in_new_rounded, size: 18),
          label: const Text('Открыть страницу авторизации Яндекса'),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _tokenCtrl,
          decoration: const InputDecoration(
            labelText: 'OAuth-токен или ссылка redirect',
            hintText: 'y0_... или https://music.yandex.ru/#access_token=...',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}
