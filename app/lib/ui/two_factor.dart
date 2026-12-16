import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../api.dart';
import 'dialogs.dart';
import 'theme.dart';

class TwoFactorTile extends StatefulWidget {
  const TwoFactorTile({super.key, required this.api, required this.account});
  final Api api;
  final String account;

  @override
  State<TwoFactorTile> createState() => _TwoFactorTileState();
}

class _TwoFactorTileState extends State<TwoFactorTile> {
  bool? enabled;
  bool busy = false;
  bool requesting = false;

  int _load = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(TwoFactorTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.api != oldWidget.api || widget.account != oldWidget.account) {
      enabled = null;
      busy = requesting = false;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final load = ++_load;
    final session = widget.api.token;
    try {
      final on = await widget.api.twoFactorEnabled();
      if (mounted && _load == load && widget.api.token == session) setState(() => enabled = on);
    } catch (_) {
      // The tile stays available and will retry when tapped.
    }
  }

  Future<void> change() async {
    if (busy) return;
    final load = ++_load;
    final api = widget.api;
    final session = api.token;
    bool changed() => load != _load || api.token != session;
    setState(() => busy = requesting = true);
    try {
      final on = await api.twoFactorEnabled();
      if (!mounted || changed()) return;
      setState(() {
        enabled = on;
        requesting = false;
      });
      final password = await askText(
        context,
        title: on ? 'Turn off two-factor sign-in?' : 'Set up two-factor sign-in',
        label: 'Current password',
        obscure: true,
        action: 'Continue',
      );
      if (password == null || !mounted || changed()) return;
      if (on) {
        final factor = await askText(
          context,
          title: 'Confirm and sign out other devices',
          label: 'Authenticator or recovery code',
          action: 'Turn off',
          obscure: true,
          autofillHints: const [AutofillHints.oneTimeCode],
        );
        if (factor == null || !mounted || changed()) return;
        setState(() => requesting = true);
        await api.disableTwoFactor(password, factor.trim());
      } else {
        setState(() => requesting = true);
        final setup = await api.startTwoFactor(password);
        if (!mounted || changed()) return;
        setState(() => requesting = false);
        final done = await showAppDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _Setup(
            api: api,
            session: session,
            account: widget.account,
            secret: setup.secret,
            recovery: setup.recovery,
          ),
        );
        if (done != true) return;
      }
      if (!mounted || changed()) return;
      setState(() => enabled = !on);
      showMessage(context, 'Two-factor sign-in is ${on ? "off" : "on"}. Other devices were signed out.');
    } catch (e) {
      if (mounted && !changed()) showError(context, e);
    } finally {
      if (mounted && load == _load) setState(() => busy = requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.security_outlined),
    title: const Text('Two-factor authentication (2FA)'),
    subtitle: Text(switch (enabled) {
      true => 'On · Tap to turn off',
      false => 'Off · Set up an authenticator app',
      null => 'Manage your authenticator app',
    }),
    trailing: requesting
        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.chevron_right),
    onTap: busy ? null : change,
  );
}

class _Setup extends StatefulWidget {
  const _Setup({
    required this.api,
    required this.session,
    required this.account,
    required this.secret,
    required this.recovery,
  });
  final String account;
  final Api api;
  final String? session;
  final String secret;
  final String recovery;

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  final code = TextEditingController();
  // Generate the QR entirely on-device. Never send the key to an image server
  // or put the recovery code in the authenticator.
  late final qr = QrImage(
    QrCode(
      payload: QrPayload.fromString(
        'otpauth://totp/Destinova:${Uri.encodeComponent(widget.account)}'
        '?secret=${Uri.encodeComponent(widget.secret)}&issuer=Destinova',
      ),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    ),
  );
  bool saved = false;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || !saved || code.text.length != 6 || widget.api.token != widget.session) return;
    setState(() => busy = true);
    try {
      await widget.api.confirmTwoFactor(code.text.trim());
      if (mounted && widget.api.token == widget.session) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = e is ApiException ? e.message : 'Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('Connect an authenticator'),
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Scan this QR code with your authenticator app or enter the setup key manually.'),
            const SizedBox(height: 12),
            Center(
              child: Semantics(
                label: 'Destinova authenticator QR code',
                image: true,
                child: SizedBox.square(dimension: 188, child: CustomPaint(painter: _CodePainter(qr))),
              ),
            ),
            const SizedBox(height: 12),
            const Text('Setup key', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            SelectableText(widget.secret, style: const TextStyle(fontFamily: 'monospace')),
            const SizedBox(height: 16),
            const Text('Recovery code', style: TextStyle(fontWeight: FontWeight.w600)),
            const Text('Save this code separately. You can use it once if you lose your authenticator.'),
            const SizedBox(height: 8),
            SelectableText(widget.recovery, style: const TextStyle(fontFamily: 'monospace')),
            CheckboxListTile(
              value: saved,
              title: const Text('I saved my recovery code'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              onChanged: busy ? null : (value) => setState(() => saved = value == true),
            ),
            TextField(
              controller: code,
              readOnly: busy,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              autocorrect: false,
              enableSuggestions: false,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              decoration: InputDecoration(labelText: '6-digit code', errorText: error, errorMaxLines: 5),
              onChanged: (_) => setState(() => error = null),
              onSubmitted: (_) => submit(),
            ),
            const Text('Turning on 2FA signs you out on other devices.'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: saved && !busy && code.text.length == 6 ? submit : null,
          child: busy
              ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Turn on'),
        ),
      ],
    ),
  );
}

class _CodePainter extends CustomPainter {
  _CodePainter(this.qr);
  final QrImage qr;

  @override
  void paint(Canvas canvas, Size size) {
    // A four-module quiet zone keeps the code readable on dark themes.
    final step = size.shortestSide / (qr.moduleCount + 8);
    final paint = Paint()..isAntiAlias = false;
    canvas.drawRect(Offset.zero & size, paint..color = Colors.white);
    paint.color = Colors.black;
    for (var y = 0; y < qr.moduleCount; y++) {
      for (var x = 0; x < qr.moduleCount; x++) {
        if (qr.isDark(y, x)) {
          canvas.drawRect(Rect.fromLTWH((x + 4) * step, (y + 4) * step, step, step), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_CodePainter oldDelegate) => oldDelegate.qr != qr;
}
