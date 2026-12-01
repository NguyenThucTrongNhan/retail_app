import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../services/auth_service.dart';

class LoginScreen extends StatefulWidget {
  final VoidCallback onLoginSuccess;
  const LoginScreen({super.key, required this.onLoginSuccess});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _storeCodeCtrl = TextEditingController();
  final _usernameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isLoading = false;
  String? _error;

  @override
  void dispose() {
    _storeCodeCtrl.dispose();
    _usernameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final storeCode = _storeCodeCtrl.text.trim();
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;

    if (storeCode.isEmpty || username.isEmpty || password.isEmpty) {
      setState(() => _error = 'All fields are required.');
      return;
    }

    setState(() {
      _isLoading = true;
      _error = null;
    });

    final authUrl = await AppConfig.authBaseUrl();
    final ok = await AuthService.instance
        .login(authUrl, storeCode, username, password);

    if (!mounted) return;
    if (ok) {
      widget.onLoginSuccess();
    } else {
      setState(() {
        _isLoading = false;
        _error = 'Invalid store code, username, or password.';
      });
    }
  }

  Future<void> _configureServer() async {
    final current = await AppConfig.getServerUrl();
    if (!mounted) return;
    final controller = TextEditingController(text: current);
    String? error;
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) => AlertDialog(
          title: const Text('Server connection'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: 'Server URL',
              hintText: 'http://10.0.2.2:18088',
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = controller.text.trim();
                final url = Uri.tryParse(value);
                if (url == null ||
                    !url.hasAuthority ||
                    url.host.isEmpty ||
                    !['http', 'https'].contains(url.scheme) ||
                    url.userInfo.isNotEmpty ||
                    url.hasQuery ||
                    url.hasFragment ||
                    (url.path.isNotEmpty && url.path != '/')) {
                  updateDialog(() => error =
                      'Enter a server URL such as http://10.0.2.2:18088');
                  return;
                }
                Navigator.pop(dialogContext, value);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (selected == null) return;
    try {
      await AppConfig.setServerUrl(selected);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Server connection saved.')),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save the server connection.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.storefront, size: 72, color: Colors.indigo),
                const SizedBox(height: 8),
                const Text(
                  'Store Retail POS',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'Sign in to continue',
                  style: TextStyle(color: Colors.grey.shade600),
                ),
                const SizedBox(height: 36),
                TextField(
                  controller: _storeCodeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Store Code',
                    hintText: 'e.g. store-hanoi',
                    prefixIcon: Icon(Icons.store_outlined),
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _usernameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _passwordCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    prefixIcon: Icon(Icons.lock_outline),
                    border: OutlineInputBorder(),
                  ),
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _isLoading ? null : _login(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: const TextStyle(color: Colors.red),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: 24),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: Colors.indigo,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _isLoading ? null : _login,
                  child: _isLoading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2.5),
                        )
                      : const Text('Sign In', style: TextStyle(fontSize: 16)),
                ),
                TextButton.icon(
                  onPressed: _isLoading ? null : _configureServer,
                  icon: const Icon(Icons.settings_ethernet),
                  label: const Text('Server connection'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
