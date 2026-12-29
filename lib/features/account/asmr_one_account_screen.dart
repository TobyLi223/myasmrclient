import 'package:material_ui/material_ui.dart';

import 'asmr_one_account_controller.dart';

class AsmrOneAccountScreen extends StatefulWidget {
  const AsmrOneAccountScreen({super.key, required this.controller});
  final AsmrOneAccountController controller;

  @override
  State<AsmrOneAccountScreen> createState() => _AsmrOneAccountScreenState();
}

class _AsmrOneAccountScreenState extends State<AsmrOneAccountScreen> {
  final _name = TextEditingController();
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSession();
  }

  Future<void> _loadSession() async {
    await widget.controller.loadSession();
    if (widget.controller.token != null) {
      await widget.controller.validateSession();
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) => Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Text('ASMR.ONE 账户', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            if (widget.controller.token == null) ...[
              AutofillGroup(
                child: Column(
                  children: [
                    TextField(
                      key: const ValueKey('asmr-one-name'),
                      controller: _name,
                      decoration: const InputDecoration(labelText: '用户名'),
                      autofillHints: const [AutofillHints.username],
                      textInputAction: TextInputAction.next,
                    ),
                    TextField(
                      key: const ValueKey('asmr-one-password'),
                      controller: _password,
                      decoration: const InputDecoration(labelText: '密码'),
                      autofillHints: const [AutofillHints.password],
                      obscureText: true,
                      onSubmitted: (_) => _login(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('asmr-one-login'),
                onPressed: widget.controller.isLoading ? null : _login,
                child: Text(widget.controller.isLoading ? '正在登录…' : '登录'),
              ),
            ] else ...[
              Text('已登录：${widget.controller.userName ?? 'ASMR.ONE 用户'}'),
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const ValueKey('asmr-one-sync'),
                onPressed: widget.controller.isSyncing
                    ? null
                    : widget.controller.syncCatalog,
                icon: const Icon(Icons.sync),
                label: Text(
                  widget.controller.isSyncing
                      ? '正在同步… ${widget.controller.importedWorks} 部'
                      : '同步作品目录',
                ),
              ),
              TextButton(
                key: const ValueKey('asmr-one-logout'),
                onPressed: widget.controller.logout,
                child: const Text('退出登录'),
              ),
            ],
            if (widget.controller.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  widget.controller.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
    ),
  );

  Future<void> _login() =>
      widget.controller.login(_name.text.trim(), _password.text);
}
