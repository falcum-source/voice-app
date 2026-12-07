// The website's download bar (top of every page, can be closed) and the download page it opens.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'theme.dart';

/// The thin bar along the top of the website: "Get Destinova …  [Download]  ✕".
class DownloadBar extends StatefulWidget {
  const DownloadBar({super.key, required this.onOpen, required this.onClose});
  final VoidCallback onOpen;
  final VoidCallback onClose;
  @override
  State<DownloadBar> createState() => _DownloadBarState();
}

class _DownloadBarState extends State<DownloadBar> {
  // Its buttons can't take keyboard focus until the bar has been laid out once. The bar sits outside the pages'
  // navigator, so when the page gets focus on load (before the first frame is laid out) Flutter would measure these
  // buttons to pick the first one to focus, and log "RenderBox was not laid out".
  bool laidOut = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => laidOut = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 520;
    return ExcludeFocus(
      excluding: !laidOut,
      child: Material(
        color: cardColor,
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 44,
            child: Row(
              children: [
                const SizedBox(width: 48), // balances the ✕ so the middle stays centred
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          narrow ? 'Get the Destinova app' : 'Get Destinova for Windows and Android',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          minimumSize: const Size(0, 30),
                        ),
                        onPressed: widget.onOpen,
                        child: const Text('Download'),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close, size: 20, color: mutedText),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Along the top of the Windows app when a newer version has been downloaded: "Destinova 0.1.90 is ready [Restart]".
class UpdateBar extends StatelessWidget {
  const UpdateBar({super.key, required this.version, required this.onRestart});
  final String version;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) => Material(
    color: cardColor,
    child: SizedBox(
      height: 40,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.system_update_alt_rounded, size: 18, color: accent),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              'A new version ($version) is ready',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(0, 28),
            ),
            onPressed: onRestart,
            child: const Text('Restart'),
          ),
        ],
      ),
    ),
  );
}

/// One card per device, with the download button and how to install.
class DownloadScreen extends StatefulWidget {
  const DownloadScreen({super.key});
  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  String? version;

  @override
  void initState() {
    super.initState();
    http
        .get(Uri.base.resolve('/downloads/latest.json'))
        .then((r) {
          final v = (jsonDecode(r.body) as Map<String, dynamic>)['version'] as String?;
          if (mounted && v != null) setState(() => version = v);
        })
        .catchError((Object _) {});
  }

  void open(String path) => launchUrl(Uri.base.resolve(path));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: railColor,
      appBar: AppBar(backgroundColor: railColor, title: const Text('Download $appName')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              children: [
                Image.asset('assets/icon/icon_rounded.png', width: 76, height: 76),
                const SizedBox(height: 16),
                Text(
                  'Get $appName',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  'Voice chat that doesn’t silence your game.${version == null ? '' : '  ·  Version $version'}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: mutedText),
                ),
                const SizedBox(height: 28),
                Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  alignment: WrapAlignment.center,
                  children: [
                    _PlatformCard(
                      icon: Icons.desktop_windows_outlined,
                      name: 'Windows',
                      detail: 'Windows 10 and 11. Updates itself.',
                      button: 'Download for Windows',
                      onDownload: () => open('/downloads/DestinovaSetup.exe'),
                      steps: const [
                        'Open DestinovaSetup.exe from your downloads.',
                        'If Windows says “Windows protected your PC”, click More info, then Run anyway.',
                        'Destinova opens and keeps itself up to date from then on.',
                      ],
                    ),
                    _PlatformCard(
                      icon: Icons.android,
                      name: 'Android',
                      detail: 'Android 7 and newer. Keeps your game sound on.',
                      button: 'Download for Android',
                      onDownload: () => open('/downloads/Destinova.apk'),
                      steps: const [
                        'Open this page on your phone and tap the button.',
                        'Open Destinova.apk. If asked, allow your browser to install apps.',
                        'Tap Install, then Open.',
                      ],
                    ),
                    const _PlatformCard(
                      icon: Icons.phone_iphone,
                      name: 'iPhone',
                      detail: 'Coming to the App Store.',
                      button: 'Coming soon',
                      steps: [
                        'Until then, open destinovacall.com in Safari and sign in.',
                        'Tap Share, then Add to Home Screen, to keep it one tap away.',
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlatformCard extends StatelessWidget {
  const _PlatformCard({
    required this.icon,
    required this.name,
    required this.detail,
    required this.button,
    required this.steps,
    this.onDownload,
  });
  final IconData icon;
  final String name;
  final String detail;
  final String button;
  final List<String> steps;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 300,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: panelColor, borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(icon, size: 40, color: accent),
          const SizedBox(height: 12),
          Text(name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(detail, style: const TextStyle(color: mutedText, fontSize: 13)),
          const SizedBox(height: 18),
          FilledButton(onPressed: onDownload, child: Text(button)),
          const SizedBox(height: 18),
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: cardColor, shape: BoxShape.circle),
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(step, style: const TextStyle(fontSize: 13, height: 1.4))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
