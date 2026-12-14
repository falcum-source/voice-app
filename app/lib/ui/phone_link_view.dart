// Settings → Connect to PC (the iPhone app) and Settings → Your phone (the Windows app): see phone_link.dart.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../main.dart' show AppScope;
import '../phone_link.dart';
import 'settings_screen.dart' show SettingsPage, SettingsSection;
import 'theme.dart';

class PhoneLinkScreen extends StatefulWidget {
  const PhoneLinkScreen({super.key});

  @override
  State<PhoneLinkScreen> createState() => _PhoneLinkScreenState();
}

class _PhoneLinkScreenState extends State<PhoneLinkScreen> {
  final link = PhoneLink.instance;
  bool started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started) {
      started = true;
      link.open(AppScope.of(context).api);
      link.addListener(_changed);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    link.removeListener(_changed);
    link.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PhoneLink.canShow ? _pc(context) : _phone(context);

  static String _routeName(String? route) => route == 'cable' ? 'by cable' : 'over Wi-Fi';

  // ---- The phone ----

  Widget _phone(BuildContext context) {
    final pcs = link.devices.where((d) => d.kind == 'pc').toList();
    final on = link.state != 'off';
    return SettingsPage(
      title: 'Connect to PC',
      children: [
        SettingsSection('What to send', [
          for (final mode in PhoneLinkMode.values)
            ListTile(
              leading: Icon(link.mode == mode ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              title: Text(mode.label),
              selected: link.mode == mode,
              enabled: !on,
              onTap: on ? null : () => setState(() => link.mode = mode),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              on
                  ? 'Disconnect to change what you send.'
                  : switch (link.mode) {
                      PhoneLinkMode.audioOnly =>
                        'Tap Start Broadcast when prompted. Only app audio goes to your PC. Your screen and microphone stay private.',
                      PhoneLinkMode.screenOnly => 'Your PC receives the screen without sound.',
                      PhoneLinkMode.both => 'Your PC receives the screen and app audio. Your microphone stays private.',
                    },
              style: const TextStyle(color: mutedText, fontSize: 13),
            ),
          ),
        ]),
        if (on)
          SettingsSection('Connection', [
            ListTile(
              leading: Icon(link.state == 'connected' ? Icons.link_rounded : Icons.hourglass_top_rounded),
              title: Text(switch (link.state) {
                'connected' => 'Connected to ${link.other?.name ?? 'your PC'} ${_routeName(link.route)}',
                'waiting' => 'Waiting for ${link.other?.name ?? 'your PC'}…',
                _ => 'Tap Start Broadcast',
              }),
              subtitle: link.state == 'connected'
                  ? const Text('You can leave the app: it keeps going until you stop it here or in Control Center.')
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: FilledButton.tonal(onPressed: () => unawaited(link.disconnect()), child: const Text('Disconnect')),
            ),
          ])
        else
          SettingsSection('Your PCs', [
            if (pcs.isEmpty)
              const ListTile(
                leading: Icon(Icons.desktop_windows_outlined),
                title: Text('Open Destinova on your PC'),
                subtitle: Text('Then Settings → Your phone. Your PC shows up here.'),
              ),
            for (final pc in pcs)
              ListTile(
                leading: const Icon(Icons.desktop_windows_outlined),
                title: Text(pc.name),
                trailing: FilledButton(onPressed: () => unawaited(link.connect(pc)), child: const Text('Connect')),
              ),
          ]),
        if (link.error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(error, style: const TextStyle(color: danger)),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Text(
            'Over Wi-Fi: the phone and the PC need to be on the same network. By cable: plug the phone into the PC, '
            'which needs Apple’s Apple Devices app (or iTunes), and tap Trust on the phone if it asks. It goes straight '
            'from the phone to the PC, not through the internet.',
            style: TextStyle(color: mutedText, fontSize: 13),
          ),
        ),
      ],
    );
  }

  // ---- The PC ----

  Widget _pc(BuildContext context) {
    if (link.state == 'connected') return _PhoneView(link: link);
    final outputs = linkSoundOutputs();
    return SettingsPage(
      title: 'Your phone',
      children: [
        SettingsSection('Connect your phone', [
          ListTile(
            leading: Icon(link.state == 'connecting' ? Icons.hourglass_top_rounded : Icons.smartphone_rounded),
            title: Text(link.state == 'connecting'
                ? 'Connecting to ${link.other?.name ?? 'your phone'}…'
                : 'Waiting for your phone'),
            subtitle: const Text(
              'Keep this page open. On your iPhone or iPad, open Destinova → Settings → Connect to PC. '
              'Choose what to send, then connect to this PC and tap Start Broadcast. '
              'For audio only, select Audio only or turn off Screen and leave Sound on.',
            ),
          ),
          if (link.state == 'connecting')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: FilledButton.tonal(onPressed: () => unawaited(link.disconnect()), child: const Text('Cancel')),
            ),
        ]),
        if (outputs.isNotEmpty)
          SettingsSection('Phone sound plays on', [
            _OutputPicker(link: link, outputs: outputs),
          ]),
        if (link.error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(error, style: const TextStyle(color: danger)),
          ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Text(
            'Over Wi-Fi: both on the same network. By cable: install Apple Devices from the Microsoft Store (or '
            'iTunes), plug in the iPhone and tap Trust on it. The cable is used when it’s plugged in, else the Wi-Fi.',
            style: TextStyle(color: mutedText, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

class _OutputPicker extends StatelessWidget {
  const _OutputPicker({required this.link, required this.outputs});
  final PhoneLink link;
  final List<String> outputs;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: DropdownButton<int?>(
      isExpanded: true,
      value: link.soundOutput,
      items: [
        const DropdownMenuItem<int?>(value: null, child: Text('Windows default')),
        for (var i = 0; i < outputs.length; i++) DropdownMenuItem<int?>(value: i, child: Text(outputs[i])),
      ],
      onChanged: link.setSoundOutput,
    ),
  );
}

/// The phone's screen, filling the page (so OBS can capture the window), with a bar that shows while the mouse
/// moves over it.
class _PhoneView extends StatefulWidget {
  const _PhoneView({required this.link});
  final PhoneLink link;

  @override
  State<_PhoneView> createState() => _PhoneViewState();
}

class _PhoneViewState extends State<_PhoneView> {
  bool bar = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _shown();
  }

  void _shown() {
    _hide?.cancel();
    if (!bar) setState(() => bar = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => bar = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final outputs = linkSoundOutputs();
    return Scaffold(
      backgroundColor: Colors.black,
      body: MouseRegion(
        onHover: (_) => _shown(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (link.phoneScreen)
              ValueListenableBuilder(
                valueListenable: link.frame,
                builder: (context, image, _) => image == null
                    ? const Center(child: CircularProgressIndicator())
                    : RawImage(image: image, fit: BoxFit.contain, filterQuality: FilterQuality.medium),
              )
            else
              const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.volume_up_rounded, size: 48, color: mutedText),
                    SizedBox(height: 12),
                    Text('Audio only · Playing app audio', style: TextStyle(color: mutedText)),
                  ],
                ),
              ),
            AnimatedOpacity(
              opacity: bar ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Align(
                alignment: Alignment.topCenter,
                child: Container(
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: const Color(0xCC1B1D22), borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                      Text(
                        '${link.other?.name ?? 'Your phone'} · ${link.route == 'cable' ? 'cable' : 'Wi-Fi'}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (link.phoneSound && outputs.isNotEmpty) ...[
                        const SizedBox(width: 12),
                        SizedBox(width: 220, child: _OutputPicker(link: link, outputs: outputs)),
                      ],
                      const SizedBox(width: 8),
                      TextButton(onPressed: () => unawaited(link.disconnect()), child: const Text('Disconnect')),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
