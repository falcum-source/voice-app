import 'package:material_ui/material_ui.dart';

import '../api.dart';
import 'dialogs.dart';
import 'theme.dart';

class TwoFactorTile extends StatefulWidget {
  const TwoFactorTile({super.key, required this.api});
  final Api api;

  @override
  State<TwoFactorTile> createState() => _TwoFactorTileState();
}

class _TwoFactorTileState extends State<TwoFactorTile> {
  bool? enabled;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    widget.api
        .twoFactorEnabled()
        .then((on) {
          if (mounted) setState(() => enabled = on);
        })
        .catchError((Object _) {});
  }

  Future<void> change() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final on = await widget.api.twoFactorEnabled();
      if (!mounted) return;
      setState(() => enabled = on);
      final password = await askText(
        context,
        title: on
            ? 'Turn off two-factor sign-in?'
            : 'Set up two-factor sign-in',
        label: 'Current password',
        obscure: true,
        action: 'Continue',
      );
      if (password == null || !mounted) return;
      if (on) {
        final factor = await askText(
          context,
          title: 'Confirm and sign out other devices',
          label: 'Authenticator or recovery code',
          action: 'Turn off',
          obscure: true,
        );
        if (factor == null) return;
        await widget.api.disableTwoFactor(password, factor.trim());
      } else {
        final setup = await widget.api.startTwoFactor(password);
        if (!mounted) return;
        final done = await showAppDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _Setup(
            api: widget.api,
            secret: setup.secret,
            recovery: setup.recovery,
          ),
        );
        if (done != true) return;
      }
      if (!mounted) return;
      setState(() => enabled = !on);
      showMessage(
        context,
        'Two-factor sign-in is ${on ? "off" : "on"}. Other devices were signed out.',
      );
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.security_outlined),
    title: const Text('Two-factor sign-in'),
    subtitle: Text(switch (enabled) {
      true => 'On · Authenticator app',
      false => 'Off · Add an authenticator app',
      null => 'Manage your authenticator app',
    }),
    onTap: busy ? null : change,
  );
}

class _Setup extends StatefulWidget {
  const _Setup({
    required this.api,
    required this.secret,
    required this.recovery,
  });
  final Api api;
  final String secret;
  final String recovery;

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  final code = TextEditingController();
  bool saved = false;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !saved) return;
    setState(() => busy = true);
    try {
      await widget.api.confirmTwoFactor(code.text.trim());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = e is ApiException
            ? e.message
            : 'Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('Connect an authenticator'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Add a time-based account for Destinova in your authenticator app. Enter this setup key manually.',
              ),
              const SizedBox(height: 8),
              SelectableText(
                widget.secret,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 16),
              const Text(
                'Save this one-use recovery code separately. You’ll need it if you lose your authenticator.',
              ),
              const SizedBox(height: 8),
              SelectableText(
                widget.recovery,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              CheckboxListTile(
                value: saved,
                title: const Text('I saved my recovery code'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: busy
                    ? null
                    : (value) => setState(() => saved = value == true),
              ),
              TextField(
                controller: code,
                keyboardType: TextInputType.number,
                autocorrect: false,
                maxLength: 6,
                decoration: const InputDecoration(
                  labelText: '6-digit authenticator code',
                ),
                onSubmitted: (_) => submit(),
              ),
              if (error != null)
                Text(error!, style: const TextStyle(color: danger)),
              const Text(
                'Turning this on signs you out on other devices. Update them before signing in again.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saved && !busy ? submit : null,
          child: const Text('Turn on'),
        ),
      ],
    ),
  );
}
