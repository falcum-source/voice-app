// The website's download bar (top of every page, can be closed) and the download page it opens.
import 'dart:convert';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../page_title.dart';
import 'app_logo.dart';
import 'theme.dart';

/// Public TestFlight link for the iPhone beta.
const testFlightUrl = 'https://testflight.apple.com/join/WqpY9mzN';

/// Destinova on the App Store: the live site's iOS button opens it outside the EU (the test site keeps the beta).
const appStoreUrl = 'https://apps.apple.com/app/destinova/id6844237112';

/// The live website (destinovacall.com), not the test site or a self-hosted one.
bool get onLiveSite => const {'destinovacall.com', 'www.destinovacall.com'}.contains(Uri.base.host);

/// Time zones of the EU's 27 countries. Apple is still checking Destinova's EU trader details (Digital Services Act),
/// so the App Store doesn't have it there yet: visitors in these zones get the TestFlight beta. Once the EU has it,
/// drop this and send everyone to the App Store.
const _euTimeZones = {
  'Europe/Amsterdam', 'Europe/Athens', 'Europe/Berlin', 'Europe/Bratislava', 'Europe/Brussels', 'Europe/Bucharest',
  'Europe/Budapest', 'Europe/Busingen', 'Europe/Copenhagen', 'Europe/Dublin', 'Europe/Helsinki', 'Europe/Lisbon',
  'Europe/Ljubljana', 'Europe/Luxembourg', 'Europe/Madrid', 'Europe/Malta', 'Europe/Mariehamn', 'Europe/Nicosia',
  'Europe/Paris', 'Europe/Prague', 'Europe/Riga', 'Europe/Rome', 'Europe/Sofia', 'Europe/Stockholm',
  'Europe/Tallinn', 'Europe/Vienna', 'Europe/Vilnius', 'Europe/Warsaw', 'Europe/Zagreb', 'Atlantic/Azores',
  'Atlantic/Canary', 'Atlantic/Madeira', 'Africa/Ceuta', 'Asia/Nicosia', 'Asia/Famagusta', 'CET', 'EET', 'MET', 'WET',
};

/// Whether the visitor seems to be in the EU (by the browser's time zone).
bool inEu([String? zone]) => _euTimeZones.contains(zone ?? browserTimeZone());

/// Destinova's Microsoft Store page. The Store copy gets new versions later than the download (each one goes
/// through Microsoft's review first).
const microsoftStoreUrl = 'https://apps.microsoft.com/detail/9MZLQPJ8DD1Z';

/// The Google Play closed test: join the group first (it's the tester list), then opt in on the test page.
const playTestGroupUrl = 'https://groups.google.com/g/destinova-testers';
const playTestOptInUrl = 'https://play.google.com/apps/testing/com.destinovacall.app';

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
                          narrow ? context.l10n.getApp : context.l10n.getPlatforms,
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
                        child: Text(context.l10n.download),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: context.l10n.close,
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

/// One card per device, with the download button and how to install. Opened on Windows, Android or an iPhone/iPad, only
/// that device's card shows, with "Other platforms" for the rest; anywhere else (a Mac, Linux…), all of them.
class DownloadScreen extends StatefulWidget {
  const DownloadScreen({super.key});
  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  String? version;
  // Where the apps are downloaded from: GitHub for releases (it works where our server's big downloads stall, as
  // in Russia), else this site.
  String windowsUrl = '/downloads/DestinovaSetup.exe';
  String androidUrl = '/downloads/Destinova.apk';

  /// "Other platforms" was pressed: every card shows.
  bool showAll = false;

  @override
  void initState() {
    super.initState();
    http
        .get(Uri.base.resolve('/downloads/latest.json'))
        .then((r) {
          final json = jsonDecode(r.body) as Map<String, dynamic>;
          final v = (json['name'] ?? json['version']) as String?;
          if (!mounted) return;
          setState(() {
            version = v ?? version;
            windowsUrl = (json['windows']?['url'] as String?) ?? windowsUrl;
            androidUrl = (json['android']?['url'] as String?) ?? androidUrl;
          });
        })
        .catchError((Object _) {});
  }

  // Relative ones ("downloads/…") are from the site's root.
  void open(String path) => launchUrl(Uri.base.resolve(path.startsWith('downloads/') ? '/$path' : path));

  @override
  Widget build(BuildContext context) {
    final windows = _PlatformCard(
      icon: Icons.desktop_windows_outlined,
      name: 'Windows',
      detail: 'Windows 10 and 11. Updates itself.',
      button: 'Download for Windows',
      onDownload: () => open(windowsUrl),
      secondButton: 'Get it from the Microsoft Store',
      onSecond: () => launchUrl(Uri.parse(microsoftStoreUrl)),
      secondNote: 'The Microsoft Store version gets updates later than the download above.',
      steps: const [
        'Open DestinovaSetup.exe from your downloads.',
        'If Windows says “Windows protected your PC”, click More info, then Run anyway.',
        'Destinova opens and keeps itself up to date from then on.',
      ],
    );
    final android = _PlatformCard(
      icon: Icons.android,
      name: 'Android',
      detail: 'Android 7 and newer. Keeps your game sound on.',
      button: 'Download for Android',
      onDownload: () => open(androidUrl),
      secondButton: 'Join the Google Play test',
      onSecond: () => launchUrl(Uri.parse(playTestGroupUrl)),
      secondNote: 'Testers on Google Play help us get Destinova into the Play Store for everyone.',
      steps: const [
        'Open this page on your phone and tap the button.',
        'Open Destinova.apk. If asked, allow your browser to install apps.',
        'Tap Install, then Open.',
      ],
      moreTitle: 'Google Play test',
      moreSteps: const [
        'Tap Join the Google Play test and join the group with the Google account on your phone.',
        'Open the Google Play test page and tap Become a tester.',
        'Install Destinova from Google Play and keep it for 14 days.',
      ],
      moreButton: 'Open the Google Play test page',
      onMore: () => launchUrl(Uri.parse(playTestOptInUrl)),
    );
    final ios = onLiveSite && !inEu()
        ? _PlatformCard(
            icon: Icons.phone_iphone,
            name: 'iOS',
            detail: 'iPhone and iPad, from the App Store.',
            button: 'Get it on the App Store',
            onDownload: () => launchUrl(Uri.parse(appStoreUrl)),
            steps: const [
              'Open this page on your iPhone or iPad and tap Get it on the App Store.',
              'Tap Get, then open Destinova from your home screen and sign in.',
            ],
          )
        : _PlatformCard(
            icon: Icons.phone_iphone,
            name: 'iOS',
            detail: onLiveSite
                ? 'In the EU through Apple’s TestFlight app for now. The App Store follows soon.'
                : 'Beta, through Apple’s TestFlight app.',
            button: onLiveSite ? 'Get it on TestFlight' : 'Join the iOS beta',
            onDownload: () => launchUrl(Uri.parse(testFlightUrl)),
            steps: [
              'On your iPhone, install TestFlight from the App Store (it’s Apple’s free app for beta apps).',
              'Open this page on your iPhone and tap ${onLiveSite ? 'Get it on TestFlight' : 'Join the iOS beta'}.',
              'In TestFlight, tap Accept, then Install.',
              'Open Destinova from your home screen and sign in.',
              'Had the beta before? In TestFlight, open Destinova, tap Stop Testing, then join again with the button.',
            ],
          );
    final mine = switch (defaultTargetPlatform) {
      TargetPlatform.windows => windows,
      TargetPlatform.android => android,
      TargetPlatform.iOS => ios,
      _ => null,
    };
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
                const AppLogo(size: 76),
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
                  children: mine == null || showAll ? [windows, android, ios] : [mine],
                ),
                if (mine != null && !showAll) ...[
                  const SizedBox(height: 16),
                  TextButton(onPressed: () => setState(() => showAll = true), child: const Text('Other platforms')),
                ],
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
    this.secondButton,
    this.onSecond,
    this.secondNote,
    this.moreTitle,
    this.moreSteps = const [],
    this.moreButton,
    this.onMore,
  });
  final IconData icon;
  final String name;
  final String detail;
  final String button;
  final List<String> steps;
  final VoidCallback? onDownload;
  // Another way to get it (the Microsoft Store), with a short note under it.
  final String? secondButton;
  final VoidCallback? onSecond;
  final String? secondNote;
  // A second set of steps under its own title (the Google Play test), with a link button after them.
  final String? moreTitle;
  final List<String> moreSteps;
  final String? moreButton;
  final VoidCallback? onMore;

  Widget _steps(List<String> steps) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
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
  );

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
          if (secondButton != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(onPressed: onSecond, child: Text(secondButton!)),
            if (secondNote != null) ...[
              const SizedBox(height: 6),
              Text(secondNote!, style: const TextStyle(color: mutedText, fontSize: 12, height: 1.35)),
            ],
          ],
          const SizedBox(height: 18),
          _steps(steps),
          if (moreTitle != null) ...[
            const SizedBox(height: 12),
            Text(moreTitle!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            _steps(moreSteps),
            if (moreButton != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: onMore, child: Text(moreButton!)),
              ),
          ],
        ],
      ),
    );
  }
}
