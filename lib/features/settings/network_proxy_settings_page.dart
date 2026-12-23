import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/services/proxy_service.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/app_theme.dart';

class NetworkProxySettingsPage extends StatefulWidget {
  const NetworkProxySettingsPage({super.key});

  @override
  State<NetworkProxySettingsPage> createState() =>
      _NetworkProxySettingsPageState();
}

class _NetworkProxySettingsPageState extends State<NetworkProxySettingsPage> {
  late ProxyType _type;
  late TextEditingController _hostCtrl;
  late TextEditingController _portCtrl;
  late TextEditingController _userCtrl;
  late TextEditingController _passCtrl;
  bool _useAuth = false;
  bool _obscurePassword = true;
  bool _saving = false;
  bool _testing = false;
  List<ProxyProbeResult>? _results;

  @override
  void initState() {
    super.initState();
    final cfg = context.read<ProxyService>().config;
    _type = cfg.type;
    _hostCtrl = TextEditingController(text: cfg.host);
    _portCtrl = TextEditingController(
      text: cfg.port > 0 ? cfg.port.toString() : '1080',
    );
    _userCtrl = TextEditingController(text: cfg.username);
    _passCtrl = TextEditingController(text: cfg.password);
    _useAuth = cfg.hasAuth || cfg.password.isNotEmpty;
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  ProxyConfig? _buildConfigOrWarn(AppStrings strings) {
    if (_type == ProxyType.none) {
      return const ProxyConfig(type: ProxyType.none);
    }
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 0;
    if (host.isEmpty || port < 1 || port > 65535) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.proxyInvalidHostPort)),
      );
      return null;
    }
    return ProxyConfig(
      type: _type,
      host: host,
      port: port,
      username: _useAuth ? _userCtrl.text.trim() : '',
      password: _useAuth ? _passCtrl.text : '',
    );
  }

  Future<void> _save() async {
    final strings = AppStrings.of(context);
    final cfg = _buildConfigOrWarn(strings);
    if (cfg == null) return;
    setState(() => _saving = true);
    try {
      await context.read<ProxyService>().updateConfig(cfg);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.proxySavedToast)),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    final strings = AppStrings.of(context);
    final cfg = _buildConfigOrWarn(strings);
    if (cfg == null) return;
    setState(() {
      _testing = true;
      _results = null;
    });
    try {
      final res =
          await context.read<ProxyService>().testConnectivity(overrideConfig: cfg);
      if (!mounted) return;
      setState(() => _results = res);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _onTypeChanged(ProxyType next) {
    setState(() {
      final prev = _type;
      _type = next;
      final portText = _portCtrl.text.trim();
      if (next == ProxyType.socks5 && (portText.isEmpty || (prev == ProxyType.http && portText == '7890'))) {
        _portCtrl.text = '1080';
      } else if (next == ProxyType.http && (portText.isEmpty || (prev == ProxyType.socks5 && portText == '1080'))) {
        _portCtrl.text = '7890';
      }
      _results = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<SettingsService>().isDarkMode;
    final strings = AppStrings.of(context);
    final cardColor = isDark
        ? Colors.white.withValues(alpha: 0.06)
        : Colors.black.withValues(alpha: 0.04);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.08);
    final subColor = isDark ? Colors.white60 : Colors.black54;

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.networkAndProxy),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              // Info Banner
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.primaryGreen.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppTheme.primaryGreen.withValues(alpha: 0.25),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      color: AppTheme.primaryGreen,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        strings.proxyLoopbackInfo,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: isDark ? Colors.white70 : Colors.black87,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Mode & Host/Port Card
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.proxyMode,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: subColor,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ProxyType>(
                        segments: [
                          ButtonSegment(
                            value: ProxyType.none,
                            label: Text(strings.proxyOff),
                          ),
                          const ButtonSegment(
                            value: ProxyType.http,
                            label: Text('HTTP'),
                          ),
                          const ButtonSegment(
                            value: ProxyType.socks5,
                            label: Text('SOCKS5'),
                          ),
                        ],
                        selected: {_type},
                        onSelectionChanged: (s) => _onTypeChanged(s.first),
                      ),
                    ),
                    if (_type != ProxyType.none) ...[
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _hostCtrl,
                              decoration: InputDecoration(
                                labelText: strings.proxyHost,
                                hintText: '127.0.0.1',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 1,
                            child: TextField(
                              controller: _portCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                labelText: strings.proxyPort,
                                hintText:
                                    _type == ProxyType.socks5 ? '1080' : '7890',
                                border: const OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          strings.proxyAuth,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        value: _useAuth,
                        activeThumbColor: AppTheme.primaryGreen,
                        onChanged: (v) => setState(() => _useAuth = v),
                      ),
                      if (_useAuth) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: _userCtrl,
                          decoration: InputDecoration(
                            labelText: strings.proxyUsername,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passCtrl,
                          obscureText: _obscurePassword,
                          decoration: InputDecoration(
                            labelText: strings.proxyPassword,
                            border: const OutlineInputBorder(),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Actions
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded, size: 18),
                      label: Text(strings.proxySaveApply),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _testing ? null : _test,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check_rounded, size: 18),
                      label: Text(
                        _testing
                            ? strings.proxyTesting
                            : strings.proxyTestConnection,
                      ),
                    ),
                  ),
                ],
              ),

              if (_results != null) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < _results!.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: borderColor,
                          ),
                        _ProbeRow(result: _results![i], isDark: isDark),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ProbeRow extends StatelessWidget {
  final ProxyProbeResult result;
  final bool isDark;

  const _ProbeRow({required this.result, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final color = result.ok ? const Color(0xFF34C759) : const Color(0xFFFF453A);
    final trailingText = result.ok
        ? '${result.statusCode ?? 200} · ${result.latencyMs} ms'
        : '${result.latencyMs} ms';
    return ListTile(
      dense: true,
      leading: Icon(
        result.ok ? Icons.check_circle_rounded : Icons.error_rounded,
        color: color,
        size: 20,
      ),
      title: Text(
        result.serviceName,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: result.error == null
          ? null
          : Text(
              result.error!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: color),
            ),
      trailing: Text(
        trailingText,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white70 : Colors.black54,
        ),
      ),
    );
  }
}
