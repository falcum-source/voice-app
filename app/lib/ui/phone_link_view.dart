// Settings → Connect to PC (the iPhone app) and Settings → Your phone (the Windows app): see phone_link.dart.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../phone_link_stub.dart' if (dart.library.io) '../phone_link_io.dart' show cableSetup;
import '../phone_usb.dart';
import '../features.dart';
import 'airplay_stub.dart' if (dart.library.io) 'airplay_section.dart';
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
            if (link.discoveryFailed)
              const ListTile(
                leading: Icon(Icons.cloud_off_rounded),
                title: Text('Can’t reach Destinova. Retrying…'),
                subtitle: Text('Both devices need internet to set up sharing, even over USB.'),
              )
            else if (pcs.isEmpty)
              const ListTile(
                leading: Icon(Icons.desktop_windows_outlined),
                title: Text('Open Destinova on your PC'),
                subtitle: Text('Sign in with the same account and open Settings → Your phone. Your PC shows up here.'),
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
      // Keep AirPlay alive when its controls scroll out of the ListView.
      children: [Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PhoneConnectionPanel(link: link, setup: cableSetup),
        if (outputs.isNotEmpty)
          SettingsSection('Phone sound plays on', [
            _OutputPicker(link: link, outputs: outputs),
          ]),
        if (link.error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(error, style: const TextStyle(color: danger)),
          ),
        ValueListenableBuilder(
          valueListenable: Features.keys,
          builder: (_, _, _) => Features.on('mirror-recorder')
              ? const ListTile(
                  leading: Icon(Icons.videocam_outlined),
                  title: Text('Record in the mirror window'),
                  subtitle: Text('Move the mouse over the mirror to record, save up to the last 30 seconds or adjust playback volume. Clips go to Videos / Destinova.'),
                )
              : const SizedBox.shrink(),
        ),
        const AirPlaySection(key: ValueKey('airplay')),
      ])],
    );
  }
}

class PhoneConnectionPanel extends StatefulWidget {
  const PhoneConnectionPanel({super.key, required this.link, required this.setup});
  final PhoneLink link;
  final CableSetup setup;

  @override
  State<PhoneConnectionPanel> createState() => _PhoneConnectionPanelState();
}

class _PhoneConnectionPanelState extends State<PhoneConnectionPanel> {
  late final Timer _poll;
  bool checking = false;
  CableStatus? status;
  String? busy;
  bool failedToOpen = false;
  static final store = Uri.parse('https://apps.microsoft.com/detail/9np83lwlpz9k');

  @override
  void initState() {
    super.initState();
    unawaited(_check());
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      if (status == CableStatus.ready || status == CableStatus.detected || status == CableStatus.unavailable) {
        unawaited(_check(background: true));
      }
    });
  }

  @override
  void dispose() {
    _poll.cancel();
    super.dispose();
  }

  Future<void> _check({bool install = false, bool background = false}) async {
    if (checking) return;
    checking = true;
    if (!background) {
      setState(() {
        failedToOpen = false;
        busy = install ? 'Installing Apple Devices…' : 'Checking USB support…';
      });
    }
    try {
      status = await widget.setup.run(requested: install);
    } catch (_) {
      status = CableStatus.unavailable;
    } finally {
      checking = false;
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> _openStore() async {
    try {
      if (await launchUrl(store, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) setState(() => failedToOpen = true);
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final connecting = link.state == 'connecting';
    final usb = status == CableStatus.detected;
    final pc = link.localName;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SettingsSection('Destinova · Wi-Fi or USB', [
        if (connecting)
          ListTile(
            leading: const Icon(Icons.hourglass_top_rounded),
            title: Text('Connecting to ${link.other?.name ?? 'your phone'}…'),
            subtitle: const Text('Tap Start Broadcast on your iPhone or iPad if prompted.'),
            trailing: TextButton(onPressed: () => unawaited(link.disconnect()), child: const Text('Cancel')),
          )
        else ...[
          if (link.devices.isEmpty)
            ListTile(
              leading: Icon(usb ? Icons.usb_rounded : Icons.smartphone_rounded),
              title: Text(usb ? 'iPhone or iPad detected over USB' : 'Waiting for your phone'),
              subtitle: Text(
                '${usb ? 'Unlock your device and tap Trust if asked. ' : ''}'
                'Open Destinova on your device with the same account and go to Settings → Connect to PC. '
                'Choose Screen and audio or Screen only, connect to $pc and tap Start Broadcast.',
              ),
            ),
          for (final phone in link.devices)
            ListTile(
              leading: const Icon(Icons.smartphone_rounded),
              title: Text('${phone.name} · Ready to share'),
              subtitle: Text('On your iPhone or iPad, choose Screen and audio or Screen only, '
                  'tap Connect next to $pc, then tap Start Broadcast.'),
            ),
        ],
        if (link.discoveryFailed)
          const ListTile(
            leading: Icon(Icons.cloud_off_rounded),
            title: Text('Can’t reach Destinova. Retrying…'),
            subtitle: Text('Both devices need internet to set up sharing, even over USB.'),
          ),
      ]),
      _cableSection(),
    ]);
  }

  Widget _cableSection() {
    final missing = status == CableStatus.missing;
    final fallback = status == CableStatus.store || status == CableStatus.restart;
    return SettingsSection('USB cable', [
      ListTile(
        leading: const Icon(Icons.usb_rounded),
        title: Text(busy ?? switch (status) {
          CableStatus.missing => 'Set up USB on this PC',
          CableStatus.detected => 'USB cable connected',
          CableStatus.ready => 'USB support is ready',
          CableStatus.store => 'Couldn’t confirm automatic installation',
          CableStatus.restart => 'Waiting for Apple Devices',
          _ => 'Apple’s USB service isn’t responding',
        }),
        subtitle: Text(failedToOpen
            ? 'Search for Apple Devices in Microsoft Store, then check again.'
            : switch (status) {
                CableStatus.missing => 'Install Apple Devices from Microsoft Store for cable connections. '
                    'Choosing Install accepts the Store source and Apple Devices agreements. Wi-Fi works without it.',
                CableStatus.detected => 'Destinova tries USB first when you start a broadcast.',
                CableStatus.ready => 'Connect your unlocked iPhone or iPad with a data cable and tap Trust if asked.',
                CableStatus.store => 'Check Microsoft Store for Apple Devices. Once installed, open it and check again.',
                CableStatus.restart => 'Open Apple Devices and reconnect your phone. Restart Windows if needed, then check again.',
                CableStatus.unavailable => 'Reopen Apple Devices or iTunes and check again. You can still use Wi-Fi.',
                null => 'Wi-Fi works without USB setup.',
              }),
      ),
      if (busy == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Wrap(spacing: 8, children: [
            if (missing)
              FilledButton(onPressed: () => unawaited(_check(install: true)), child: const Text('Install Apple Devices')),
            if (fallback)
              FilledButton(onPressed: () => unawaited(_openStore()), child: const Text('Open Microsoft Store')),
            TextButton(onPressed: () => unawaited(_check()), child: const Text('Check again')),
          ]),
        ),
    ]);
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
  bool bar = false;
  Timer? _hide;

  void _away() {
    _hide?.cancel();
    if (mounted && bar) setState(() => bar = false);
  }

  void _shown() {
    _hide?.cancel();
    if (!bar) setState(() => bar = true);
    _hide = Timer(const Duration(milliseconds: 1500), _away);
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
        onEnter: (_) => _shown(),
        onHover: (_) => _shown(),
        onExit: (_) => _away(),
        child: Listener(
          onPointerMove: (_) => _shown(),
          onPointerDown: (_) => _shown(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (link.phoneScreen && link.texture != null)
                Center(
                  child: link.videoHeight == 0
                      ? const CircularProgressIndicator()
                      : AspectRatio(
                          aspectRatio: link.videoWidth / link.videoHeight,
                          child: Texture(textureId: link.texture!, filterQuality: FilterQuality.low),
                        ),
                )
              else if (link.phoneScreen)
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
              if (link.phoneScreen)
                ValueListenableBuilder(
                  valueListenable: Features.keys,
                  builder: (_, _, _) => Features.on('mirror-recorder')
                      ? _MirrorControls(link: link, visible: bar)
                      : const SizedBox.shrink(),
                ),
              IgnorePointer(
                ignoring: !bar,
                child: AnimatedOpacity(
                  opacity: bar ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      margin: const EdgeInsets.all(12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xCC1B1D22),
                        borderRadius: BorderRadius.circular(12),
                      ),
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
                          if (link.phoneScreen && link.videoHeight > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Text(
                                '${link.texture == null ? 'JPEG' : 'H.264'} · ${link.videoWidth}×${link.videoHeight} · '
                                '${link.decodedFps} fps decoded',
                                style: const TextStyle(color: mutedText),
                              ),
                            ),
                          if (link.phoneSound && outputs.isNotEmpty) ...[
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 220,
                              child: _OutputPicker(link: link, outputs: outputs),
                            ),
                          ],
                          const SizedBox(width: 8),
                          TextButton(onPressed: () => unawaited(link.disconnect()), child: const Text('Disconnect')),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MirrorControls extends StatefulWidget {
  const _MirrorControls({required this.link, required this.visible});
  final PhoneLink link;
  final bool visible;

  @override
  State<_MirrorControls> createState() => _MirrorControlsState();
}

class _MirrorControlsState extends State<_MirrorControls> {
  Timer? _timer;
  bool recording = false, expanded = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    unawaited(_command('open'));
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_command('status')));
  }

  Future<void> _command(String action) async {
    final status = await widget.link.mirrorControls(action);
    if (!mounted || status.isEmpty) return;
    if (recording != status.startsWith('1') || message != status.substring(1)) {
      setState(() {
        recording = status.startsWith('1');
        message = status.substring(1);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    unawaited(widget.link.mirrorControls('close'));
    super.dispose();
  }

  @override
  void didUpdateWidget(_MirrorControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) expanded = false;
  }

  Widget _button(String name, IconData icon, VoidCallback? action, {bool record = false}) {
    return IconButton(
      key: ValueKey(name),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(58),
        shape: const CircleBorder(),
        backgroundColor: record && recording ? const Color(0xFFF14154) : const Color(0xFF211F20),
        foregroundColor: record && !recording ? const Color(0xFFFF4658) : Colors.white,
        disabledBackgroundColor: const Color(0xFF211F20),
        disabledForegroundColor: Colors.white54,
        hoverColor: Colors.white12,
      ),
      icon: Icon(icon, size: 26, semanticLabel: name),
      onPressed: action,
    );
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    const duration = Duration(milliseconds: 180);
    final decoration = BoxDecoration(
      color: const Color(0xD1111215),
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: Colors.white.withValues(alpha: .08)),
    );
    return Align(
      alignment: Alignment.bottomCenter,
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: AnimatedSlide(
          offset: widget.visible ? Offset.zero : const Offset(0, .13),
          duration: duration,
          curve: Curves.easeInOut,
          child: AnimatedOpacity(
            key: const ValueKey('mirror-dock'),
            opacity: widget.visible ? 1 : 0,
            duration: duration,
            curve: Curves.easeInOut,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (expanded && link.phoneSound)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        decoration: decoration,
                        padding: const EdgeInsets.only(right: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 180,
                              child: Slider(
                                value: link.playbackVolume,
                                onChanged: (v) => setState(() => link.playbackVolume = v),
                              ),
                            ),
                            SizedBox(
                              width: 42,
                              child: Text(
                                '${(link.playbackVolume * 100).round()}%',
                                style: const TextStyle(color: Colors.white, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (message.isNotEmpty)
                      Container(
                        decoration: decoration,
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        child: Text(message, style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    Container(
                      decoration: decoration,
                      padding: const EdgeInsets.all(13),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 64,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                recording ? 'Recording' : 'Your stream',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 40,
                            margin: const EdgeInsets.symmetric(horizontal: 14),
                            color: Colors.white10,
                          ),
                          _button(
                            recording ? 'Stop and save recording' : 'Start recording',
                            recording ? Icons.stop_rounded : Icons.fiber_manual_record,
                            () => _command('record'),
                            record: true,
                          ),
                          const SizedBox(width: 16),
                          _button('Save replay (last 30 seconds)', Icons.replay_30_rounded, () => _command('save')),
                          const SizedBox(width: 16),
                          _button(
                            link.phoneSound ? 'Playback volume' : 'No phone audio',
                            !link.phoneSound || link.playbackVolume == 0
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            link.phoneSound ? () => setState(() => expanded = !expanded) : null,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
