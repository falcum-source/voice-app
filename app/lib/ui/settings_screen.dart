// Settings, split up like the dashboard's: a short list of sections, each opening its own page.
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' as files;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:livekit_client/livekit_client.dart' show MediaDevice;
import 'package:flutter/services.dart' show FilteringTextInputFormatter, MaxLengthEnforcement, TextInputFormatter;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/language.dart';
import '../activity.dart';
import '../api.dart';
import '../audio_mode.dart';
import '../desktop.dart';
import '../font_file.dart' show maxOwnFontBytes;
import '../voice.dart' show MicProcessing, ScreenQuality, VoiceController;
import '../avatars.dart';
import 'com_emblem.dart' show ComBannerChoice;
import 'dms_view.dart' show openDm;
import '../crash_reports.dart';
import '../banners.dart';
import '../sounds.dart';
import '../start_with_windows.dart';
import '../main.dart';
import '../state.dart';
import '../phone_link.dart' show PhoneLink;
import '../stream_out.dart';
import '../updater.dart';
import '../webrtc_library.dart';
import 'beta_cards_view.dart' show BetaCardsBanner;
import 'card_customiser.dart';
import 'cursors.dart';
import 'shop_view.dart';
import 'card_styles.dart';
import 'admins_view.dart';
import 'crash_reports_view.dart';
import 'card_catalog_view.dart';
import 'feature_switches_view.dart';
import 'releases_view.dart';
import 'moderation_view.dart';
import 'my_emojis.dart';
import 'picture_framer.dart';
import 'mic_sound_settings.dart';
import 'notification_settings.dart';
import 'performance_view.dart';
import 'phone_audio_sheet.dart';
import 'profile_banner.dart';
import 'profile_card.dart' show adminBadgeColor, developerBadgeColor, supporterBadgeColor, testerBadgeColor;
import 'server_settings.dart' show GradientEnd, GradientSwatch;
import 'stats_view.dart';
import 'phone_link_view.dart';
import 'stream_out_view.dart';
import 'dialogs.dart';
import 'two_factor.dart';
import 'game_overlay.dart';
import 'font_choices.dart';
import 'glass_window.dart';
import 'message_search.dart' show SearchResults;
import 'small_picture.dart';
import 'language_picker.dart';
import 'theme.dart';
import 'tutorial.dart';
import 'voice_input_settings.dart';
import 'window_frame.dart' show CloseToTray;

Color get _pageColor => railColor;
Color get _cardColor => Appearance.instance.glassy ? panelColor : const Color(0xFF1B1C21);

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final strings = context.l10n;
    void open(Widget page) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
    return SettingsPage(
      title: strings.settings,
      children: [
        SettingsSection(strings.accountSettings, [
          SettingsNavRow(icon: Icons.person_outline, title: strings.yourAccount, onTap: () => open(const AccountSettings())),
          SettingsNavRow(icon: Icons.mic_none_outlined, title: strings.voiceAudio, onTap: () {
            unawaited(state.refreshScreenAdmin());
            open(const VoiceSettings());
          }),
          SettingsNavRow(icon: Icons.keyboard_outlined, title: strings.shortcuts, onTap: () => open(const ShortcutSettings())),
          SettingsNavRow(icon: Icons.shield_outlined, title: strings.privacySecurity, onTap: () => open(const SafetySettings())),
          // Only shows for those the server shows the shop to (Destinova's admins, for now).
          if (state.shop != null)
            SettingsNavRow(icon: Icons.storefront_outlined, title: strings.shop, onTap: () => open(const ShopScreen())),
        ]),
        if (state.admin)
          SettingsSection(strings.admin, [
            SettingsNavRow(icon: Icons.insights_rounded, title: strings.statistics, onTap: () => open(const StatsScreen())),
            SettingsNavRow(icon: Icons.gavel_rounded, title: strings.moderation, onTap: () => open(const ModerationScreen())),
            SettingsNavRow(icon: Icons.bug_report_outlined, title: strings.crashReports, onTap: () => open(const CrashReportsScreen())),
            SettingsNavRow(icon: Icons.admin_panel_settings_outlined, title: strings.admins, onTap: () => open(const AdminsScreen())),
            // Held live releases: every admin sees them, only the owners release them to everyone (releases_view.dart).
            SettingsNavRow(icon: Icons.new_releases_outlined, title: strings.releases, onTap: () => open(const ReleasesScreen())),
            // Only the owners (ADMIN_EMAILS on the server) switch features on (see feature_switches_view.dart).
            if (state.api.owner)
              SettingsNavRow(
                icon: Icons.toggle_on_outlined,
                title: strings.featureSwitches,
                onTap: () => open(const FeatureSwitchesScreen()),
              ),
            // Every card style, hidden ones too: the owners manage them (free, paid, seasonal, hidden, bundles), admins
            // look (card_catalog_view.dart).
            SettingsNavRow(icon: Icons.style_outlined, title: strings.cards, onTap: () => open(const CardCatalogScreen())),
          ]),
        SettingsSection(strings.appSettings, [
          SettingsNavRow(icon: Icons.palette_outlined, title: strings.appearance, onTap: () => open(const AppearanceSettings())),
          SettingsNavRow(
            icon: Icons.accessibility_new_rounded,
            title: strings.accessibility,
            onTap: () => open(const AccessibilitySettings()),
          ),
          SettingsNavRow(
            icon: Icons.notifications_none_rounded,
            title: strings.notifications,
            onTap: () => open(const NotificationSettings()),
          ),
          SettingsNavRow(icon: Icons.speed_rounded, title: strings.performance, onTap: () => open(const PerformanceScreen())),
          if (StreamOut.available)
            SettingsNavRow(
              icon: Icons.sensors_rounded,
              title: strings.streamsReplays,
              onTap: () => open(const StreamOutScreen()),
            ),
          // On Windows, Your phone includes AirPlay alongside direct Wi-Fi and USB connections.
          if (PhoneLink.canSend || PhoneLink.canShow)
            SettingsNavRow(
              icon: PhoneLink.canShow ? Icons.smartphone_rounded : Icons.desktop_windows_outlined,
              title: PhoneLink.canShow ? strings.yourPhone : strings.connectPc,
              onTap: () => open(const PhoneLinkScreen()),
            ),
        ]),
        const SizedBox(height: 8),
        // Which build this is, to tell us when something's wrong (selectable, to copy).
        Center(
          child: SelectableText(
            '$appName ${appVersion.isEmpty ? 'dev' : appVersion} · ${kIsWeb ? strings.website : isAndroid ? 'Android' : isIOS ? 'iOS' : defaultTargetPlatform.name}',
            style: const TextStyle(color: mutedText, fontSize: 12),
          ),
        ),
        // Android and Windows: the report of the last time the app closed unexpectedly, to copy and send to us.
        if (state.prefs.getString(CrashReports.savedKey) case final report?)
          Center(
            child: TextButton(
              onPressed: () => showCrashReport(context, report, justHappened: false),
              child: Text(strings.lastCrash, style: const TextStyle(fontSize: 12)),
            ),
          ),
      ],
    );
  }
}

/// Opens the app when you sign in to Windows (start_with_windows.dart). Off until turned on.
class _StartWithWindowsTile extends StatefulWidget {
  const _StartWithWindowsTile();
  @override
  State<_StartWithWindowsTile> createState() => _StartWithWindowsTileState();
}

class _StartWithWindowsTileState extends State<_StartWithWindowsTile> {
  bool on = startsWithWindows();

  @override
  Widget build(BuildContext context) => AppSwitchTile(
    secondary: const Icon(Icons.power_settings_new_rounded),
    title: Text(context.l10n.openOnStartup(appName)),
    subtitle: Text(context.l10n.startupHint),
    value: on,
    onChanged: (value) {
      if (setStartWithWindows(value)) {
        setState(() => on = value);
      } else {
        showError(context, context.l10n.deniedStartup);
      }
    },
  );
}

/// Opens the Windows app as administrator every time (windows/runner/admin.h), so push to talk and the shortcuts are
/// heard in games that run as administrator. Off until turned on; not shown where this Windows account can't.
class _RunAsAdminTile extends StatefulWidget {
  const _RunAsAdminTile();
  @override
  State<_RunAsAdminTile> createState() => _RunAsAdminTileState();
}

class _RunAsAdminTileState extends State<_RunAsAdminTile> {
  ({bool on, bool now, bool possible})? _state;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final state = await Desktop.runAsAdmin();
    if (mounted) setState(() => _state = state);
  }

  Future<void> _set(bool on) async {
    if (await Desktop.setRunAsAdmin(on)) {
      await _load();
    } else if (mounted) {
      showError(context, context.l10n.deniedWindows);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state == null || !state.possible) return const SizedBox.shrink();
    // An update or a restart keeps what the app had (Windows passes it on); only opening it fresh changes it.
    final pending = state.on == state.now
        ? ''
        : state.on
        ? ' ${context.l10n.adminNotYet}'
        : ' ${context.l10n.adminUntilRestart(appName)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSwitchTile(
          secondary: const Icon(Icons.admin_panel_settings_outlined),
          title: Text(context.l10n.asAdmin(appName)),
          subtitle: Text(
            '${context.l10n.adminHint(appName)}$pending',
          ),
          isThreeLine: true,
          value: state.on,
          onChanged: _set,
        ),
        if (state.on && !state.now)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: FilledButton.icon(
              onPressed: () async {
                await AppScope.of(context).prepareForExit();
                await WebRtcLibrary.restart();
              },
              icon: const Icon(Icons.restart_alt_rounded),
              label: Text(context.l10n.restartAdmin),
            ),
          ),
      ],
    );
  }
}

/// The in-game overlay's settings (Windows app; game_overlay.dart).
class _GameOverlaySection extends StatelessWidget {
  const _GameOverlaySection();

  @override
  Widget build(BuildContext context) {
    final overlay = GameOverlay.instance;
    return ListenableBuilder(
      listenable: overlay,
      builder: (context, _) => SettingsSection(context.l10n.overlay, [
        gameChatKeyTile(context, AppScope.of(context).voice),
        AppSwitchTile(
          value: overlay.on,
          onChanged: overlay.setOn,
          secondary: const Icon(Icons.layers_outlined),
          title: Text(context.l10n.overlayPeople),
          subtitle: Text(
            context.l10n.overlayPeopleHint,
          ),
          isThreeLine: true,
        ),
        if (overlay.on) ...[
          ListTile(
            leading: const Icon(Icons.picture_in_picture_alt_outlined),
            title: Text(context.l10n.corner),
            trailing: DropdownButton<OverlayCorner>(
              borderRadius: BorderRadius.circular(10),
              dropdownColor: dialogColor.withValues(alpha: 1),
              // As a window, it's in a corner of its own window (which you move yourself).
              value: overlay.asWindow && overlay.corner == OverlayCorner.custom ? OverlayCorner.topLeft : overlay.corner,
              underline: const SizedBox.shrink(),
              items: [
                for (final c in OverlayCorner.values)
                  if (!overlay.asWindow || c != OverlayCorner.custom) DropdownMenuItem(value: c, child: Text(c.label(context.l10n))),
              ],
              onChanged: (c) {
                if (c == null) return;
                unawaited(overlay.setCorner(c));
                if (c == OverlayCorner.custom) overlay.startMoving();
              },
            ),
          ),
          if (!overlay.asWindow) const _OverlayPlaceTile(),
          ListTile(
            leading: const Icon(Icons.format_size_rounded),
            title: Text(context.l10n.size),
            trailing: SegmentedButton<OverlaySize>(
              showSelectedIcon: false,
              segments: [for (final z in OverlaySize.values) ButtonSegment(value: z, label: Text(z.label(context.l10n)))],
              selected: {overlay.size},
              onSelectionChanged: (picked) => overlay.setSize(picked.first),
            ),
          ),
          if (!overlay.asWindow)
            ListTile(
              leading: const Icon(Icons.opacity_rounded),
              title: Text(context.l10n.opacity),
              subtitle: Slider(
                value: overlay.opacity.clamp(.3, 1),
                min: .3,
                label: '${(overlay.opacity * 100).round()}%',
                divisions: 7,
                onChanged: overlay.setOpacity,
              ),
            ),
          AppSwitchTile(
            value: overlay.onlyTalking,
            onChanged: overlay.setOnlyTalking,
            secondary: const Icon(Icons.record_voice_over_outlined),
            title: Text(context.l10n.speakingOnly),
          ),
          if (!overlay.asWindow)
            AppSwitchTile(
              value: overlay.onlyFullScreen,
              onChanged: overlay.setOnlyFullScreen,
              secondary: const Icon(Icons.fullscreen_rounded),
              title: Text(context.l10n.onlyGames),
              subtitle: Text(context.l10n.allApps),
            ),
          AppSwitchTile(
            value: overlay.asWindow,
            onChanged: overlay.setAsWindow,
            secondary: const Icon(Icons.videocam_outlined),
            title: Text(context.l10n.asWindow),
            subtitle: Text(
              context.l10n.windowHint,
            ),
            isThreeLine: true,
          ),
          if (overlay.asWindow)
            AppSwitchTile(
              value: overlay.greenBackground,
              onChanged: overlay.setGreenBackground,
              secondary: const Icon(Icons.format_color_fill_rounded),
              title: Text(context.l10n.greenBg),
              subtitle: Text(context.l10n.greenHint),
            ),
        ],
      ]),
    );
  }
}

/// Places the in-game overlay exactly where you want it: shows it on screen, over everything, to drag anywhere
/// (GameOverlay.startMoving); Done, or leaving Settings, ends it.
class _OverlayPlaceTile extends StatefulWidget {
  const _OverlayPlaceTile();

  @override
  State<_OverlayPlaceTile> createState() => _OverlayPlaceTileState();
}

class _OverlayPlaceTileState extends State<_OverlayPlaceTile> {
  @override
  void dispose() {
    GameOverlay.instance.stopMoving();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overlay = GameOverlay.instance;
    return ListenableBuilder(
      listenable: overlay,
      builder: (context, _) => ListTile(
        leading: const Icon(Icons.open_with_rounded),
        title: Text(context.l10n.placeOverlay),
        subtitle: Text(
          overlay.moving
              ? context.l10n.dragOverlay
              : context.l10n.dragAnywhere,
        ),
        trailing: overlay.moving
            ? FilledButton(onPressed: overlay.stopMoving, child: Text(context.l10n.done))
            : OutlinedButton(onPressed: overlay.startMoving, child: Text(context.l10n.move)),
      ),
    );
  }
}

/// Turns the in-game overlay on or off, in Accessibility (the rest of its settings are under Voice & audio).
class _GameOverlayTile extends StatelessWidget {
  const _GameOverlayTile();

  @override
  Widget build(BuildContext context) {
    final overlay = GameOverlay.instance;
    return ListenableBuilder(
      listenable: overlay,
      builder: (context, _) => AppSwitchTile(
        value: overlay.on,
        onChanged: overlay.setOn,
        secondary: const Icon(Icons.layers_outlined),
        title: Text(context.l10n.overlay),
        subtitle: Text(context.l10n.overlayHint),
      ),
    );
  }
}

/// The close button hides the app in the system tray instead of quitting (window_frame.dart). On unless turned off.
class _CloseToTrayTile extends StatefulWidget {
  const _CloseToTrayTile();
  @override
  State<_CloseToTrayTile> createState() => _CloseToTrayTileState();
}

class _CloseToTrayTileState extends State<_CloseToTrayTile> {
  bool on = CloseToTray.on;

  @override
  Widget build(BuildContext context) => AppSwitchTile(
    secondary: const Icon(Icons.move_to_inbox_outlined),
    title: Text(context.l10n.closeTray),
    subtitle: Text(context.l10n.trayHint(appName)),
    value: on,
    onChanged: (value) {
      setState(() => on = value);
      unawaited(CloseToTray.set(value));
    },
  );
}

/// Your profile picture, email, server, signing out and deleting the account.
class AccountSettings extends StatelessWidget {
  const AccountSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: context.l10n.yourAccount,
      children: [
        SettingsSection(context.l10n.profile, [_Profile()]),
        SettingsSection(context.l10n.yourEmojis, [MyEmojisList()]),
        SettingsSection(context.l10n.signInSection, [
          ListTile(leading: const Icon(Icons.mail_outline), title: Text(context.l10n.email), subtitle: Text(state.user?.email ?? '')),
          if (state.canChangeServer)
            ListTile(leading: const Icon(Icons.dns_outlined), title: Text(context.l10n.server), subtitle: Text(state.server)),
          ListTile(
            leading: const Icon(Icons.devices),
            title: Text(context.l10n.everywhere),
            subtitle: Text(context.l10n.signOutHint),
            onTap: () => _signOutEverywhere(context),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(context.l10n.signOut),
            onTap: () async {
              Navigator.popUntil(context, (route) => route.isFirst);
              await state.signOut();
            },
          ),
        ]),
        SettingsSection(context.l10n.dangerZone, [
          ListTile(
            leading: const Icon(Icons.delete_forever_outlined, color: danger),
            title: Text(context.l10n.deleteAccount, style: const TextStyle(color: danger)),
            subtitle: Text(context.l10n.deleteHint),
            onTap: () => _deleteAccount(context),
          ),
        ]),
      ],
    );
  }

  Future<void> _signOutEverywhere(BuildContext context) async {
    final state = AppScope.of(context);
    final password = await askText(
      context,
      title: context.l10n.everywhere,
      label: context.l10n.password,
      action: context.l10n.everywhere,
      obscure: true,
    );
    if (password == null || password.isEmpty) return;
    try {
      await state.signOutEverywhere(password);
      if (context.mounted) Navigator.popUntil(context, (route) => route.isFirst);
    } on ApiException catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _deleteAccount(BuildContext context) async {
    final state = AppScope.of(context);
    if (!await confirm(
      context,
      title: context.l10n.deleteQuestion,
      message: context.l10n.deleteWarning,
      action: context.l10n.continueAction,
    )) {
      return;
    }
    if (!context.mounted) return;
    final password = await askText(
      context,
      title: context.l10n.enterPassword,
      label: context.l10n.password,
      action: context.l10n.deleteAccount,
      obscure: true,
    );
    if (password == null) return;
    try {
      try {
        await state.deleteAccount(password);
      } on ApiException catch (e) {
        if (e.status != 428 || !context.mounted) rethrow;
        final factor = await askText(
          context,
          title: context.l10n.twoFactor,
          label: context.l10n.factorLabel,
          action: context.l10n.deleteAccount,
          obscure: true,
          autofillHints: const [AutofillHints.oneTimeCode],
        );
        if (factor == null) return;
        await state.deleteAccount(password, factor: factor.trim());
      }
      if (context.mounted) Navigator.popUntil(context, (route) => route.isFirst);
    } on ApiException catch (e) {
      if (context.mounted) showError(context, e);
    } catch (_) {
      if (context.mounted) showError(context, context.l10n.connectionError);
    }
  }
}

/// Mute, deafen and search shortcuts (not on phones), and double tap to reply.
class ShortcutSettings extends StatelessWidget {
  const ShortcutSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: context.l10n.shortcuts,
      builder: () => [
        if (!onPhone) toggleKeysSection(context, state.voice),
        if (GameOverlay.available) SettingsSection(context.l10n.inGameSettings, [gameChatKeyTile(context, state.voice)]),
        if (!onPhone) searchKeySection(context, state.voice),
        doubleTapReplySection(context),
      ],
    );
  }
}

class AccessibilitySettings extends StatelessWidget {
  const AccessibilitySettings({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: context.l10n.accessibility,
      builder: () => [
        SettingsSection(context.l10n.appSettings, [
          const LanguagePicker(),
          AppSwitchTile(
            secondary: const Icon(Icons.sports_esports_outlined),
            title: Text(context.l10n.criticalOpsAccount),
            value: state.copsEnabled,
            onChanged: state.setCopsEnabled,
          ),
          if (canStartWithWindows) const _StartWithWindowsTile(),
          // Not the Microsoft Store's copy: Windows starts that one itself, its own way.
          if (Desktop.available && !storeApp) const _RunAsAdminTile(),
          if (CloseToTray.available) const _CloseToTrayTile(),
          if (GameOverlay.available) const _GameOverlayTile(),
        ]),
      ],
    );
  }
}

/// Game audio mode and how the microphone is cleaned up.
class VoiceSettings extends StatelessWidget {
  const VoiceSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // Built again on every change (a list made once would keep showing the settings as they were when it opened).
    return SettingsPage(
      title: context.l10n.voiceAudio,
      builder: () => _items(context, state),
    );
  }

  List<Widget> _items(BuildContext context, AppState state) {
    final processing = state.voice.processing;
    return [
        SettingsSection(context.l10n.joining, [
          AppSwitchTile(
            value: state.askBeforeJoining,
            onChanged: state.setAskBeforeJoining,
            secondary: const Icon(Icons.help_outline_rounded),
            title: Text(context.l10n.askToJoin),
            subtitle: Text(context.l10n.askToJoinHint),
          ),
        ]),
        // Game audio mode only does anything in the phone apps, so the PC app and website don't show it.
        if (isPhone)
          SettingsSection(context.l10n.yourGame, [
            AppSwitchTile(
              value: state.gameAudio,
              onChanged: (on) async {
                await state.setGameAudio(on);
                if (context.mounted && isAndroid) showMessage(context, context.l10n.reopenApp);
                if (context.mounted && isIOS && state.voice.connected) {
                  showMessage(context, context.l10n.nextRoom);
                }
              },
              secondary: const Icon(Icons.sports_esports_outlined),
              title: Text(context.l10n.gameAudio),
              subtitle: Text(
                isIOS
                    ? context.l10n.iosGameAudio
                    : context.l10n.androidGameAudio,
              ),
              isThreeLine: true,
            ),
          ]),
        // Fixes to try one at a time for iPhone sound (hiss, clicks and notification sounds friends hear). All off by
        // default; see audio_mode.dart.
        // Hidden for now (showIphoneFixes).
        if (isIOS && showIphoneFixes)
          SettingsSection('iOS sound fixes (testing)', [
            const ListTile(
              dense: true,
              title: Text('Try these one at a time. Ones marked “rejoin” take effect the next time you join a room.'),
            ),
            for (final fix in iphoneFixes)
              AppSwitchTile(
                value: iphoneFixesOn.contains(fix.id),
                onChanged: (on) => state.setIphoneFix(fix.id, on),
                title: Text(fix.rejoin ? '${fix.title} (rejoin)' : fix.title),
                subtitle: Text(fix.subtitle),
              ),
          ]),
        // Windows turns other apps' sound down in calls; the PC app can stop it (WindowsDuckingTile).
        if (Desktop.available) SettingsSection(context.l10n.otherSounds, [WindowsDuckingTile()]),
        // Who's in the call, over the game (game_overlay.dart).
        if (GameOverlay.available) const _GameOverlaySection(),
        // The phone apps choose the speaker, earpiece, headset and microphone their own way (phone_audio.dart).
        if (isPhone) SettingsSection(context.l10n.devices, [PhoneAudioTiles()]),
        // PCs and PC browsers choose devices by name. (A phone's browser lists none to choose from.)
        if (!onPhone)
          SettingsSection(context.l10n.devices, [
            _DeviceTile(input: true, state: state),
            _DeviceTile(input: false, state: state),
            // Phones use the front camera, with a switch button on your picture in the call.
            _DeviceTile(input: false, camera: true, state: state),
          ]),
        // A browser can't play voices louder than they come, so only the apps have this.
        if (!kIsWeb)
          SettingsSection(context.l10n.voices, [
            ListTile(
              leading: const Icon(Icons.volume_up_outlined),
              title: Text(context.l10n.voiceVolume((state.voice.voiceVolume * 100).round().toString())),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isPhone
                        ? context.l10n.voicePhoneHint
                        : context.l10n.voiceDesktopHint,
                  ),
                  Slider(
                    value: state.voice.voiceVolume,
                    max: VoiceController.maxVoiceVolume,
                    divisions: 30,
                    label: '${(state.voice.voiceVolume * 100).round()}%',
                    onChanged: state.voice.setVoiceVolume,
                  ),
                ],
              ),
            ),
          ]),
        // The phone apps have no input mode for now (phoneInputMode).
        if (phoneInputMode || !isPhone) pushToTalkSection(context, state.voice),
        if (VoiceController.canShareScreen)
          ListenableBuilder(
            listenable: state.voice,
            builder: (context, _) => SettingsSection(context.l10n.screenSharing, [
              AppSwitchTile(
                secondary: const Icon(Icons.volume_up_outlined),
                title: Text(context.l10n.shareSound),
                subtitle: Text(
                  isPhone
                      ? context.l10n.sharePhone
                      : context.l10n.shareDesktop,
                ),
                value: state.voice.shareScreenSound,
                onChanged: state.voice.setShareScreenSound,
              ),
              if (Desktop.available && isTestApp)
                AppSwitchTile(
                  secondary: const Icon(Icons.tune_rounded),
                  title: Text(context.l10n.sharpen),
                  subtitle: Text(context.l10n.sharpenHint),
                  value: state.voice.sharpenScreen,
                  onChanged: state.voice.setSharpenScreen,
                ),
              if (Desktop.available && isTestApp && state.voice.sharpenScreen)
                AppSwitchTile(
                  secondary: const Icon(Icons.blur_on_rounded),
                  title: Text(context.l10n.gentleSharpen),
                  subtitle: Text(context.l10n.gentleHint),
                  value: state.voice.gentleSharpen,
                  onChanged: state.voice.setGentleSharpen,
                ),
              if (VoiceController.choosesWhatToShare) ListTile(
                leading: const Icon(Icons.screen_share_outlined),
                title: Text(context.l10n.quality),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${state.voice.screenQuality.hint(context.l10n)} '
                        '${state.voice.uploadHint(state.voice.screenQuality, strings: context.l10n)} '
                        '${context.l10n.nextShare}',
                      ),
                      const SizedBox(height: 10),
                      SegmentedButton<ScreenQuality>(
                        showSelectedIcon: false,
                        segments: [
                          for (final q in ScreenQuality.values)
                            ButtonSegment(
                              value: q,
                              label: Text(q.label),
                              enabled: q != ScreenQuality.p1440fps60 || state.voice.canUpscaleScreen ||
                                  ((state.shop?.stream1440 ?? true) && !VoiceController.tallerThan(q, VoiceController.biggestScreen)),
                            ),
                        ],
                        selected: {state.voice.screenQuality},
                        onSelectionChanged: (picked) => state.voice.setScreenQuality(picked.first),
                      ),
                    ],
                  ),
                ),
              ),
            ]),
          ),
        SettingsSection(context.l10n.microphone, [
          // The Windows app: one 0–500% slider, Windows' own level up to 100% and the app's boost above (the other
          // platforms have the boost alone, below).
          if (Desktop.available)
            WindowsMicLevelTile(
              deviceName: state.audioDeviceName(input: true),
              boost: processing.inputVolume,
              onBoost: (v) => state.setMicProcessing(processing.copyWith(inputVolume: v)),
            ),
          if (kIsWeb || appMicrophone)
            ListTile(
              titleAlignment: ListTileTitleAlignment.top,
              leading: const Icon(Icons.graphic_eq),
              title: Text(context.l10n.noiseSuppression),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(switch (processing.noiseStrength) {
                      0 when isIOS => context.l10n.appleNoise,
                      0 when appMicrophone => context.l10n.appNoiseOff,
                      0 => context.l10n.webNoiseOff,
                      1 => context.l10n.lightHint,
                      3 when isPhone => context.l10n.phoneStrongHint,
                      3 => context.l10n.strongHint,
                      _ => context.l10n.normalHint,
                    }),
                    const SizedBox(height: 10),
                    MicChoice<int>(
                      labels: {0: context.l10n.off, 1: context.l10n.light, 2: context.l10n.normal, 3: context.l10n.strong},
                      value: processing.noiseStrength,
                      onChanged: (v) => state.setMicProcessing(processing.copyWith(noiseStrength: v)),
                    ),
                    if (processing.noiseSuppression && canChooseNoiseEngine) _NoiseRemovalChoice(state, processing),
                  ],
                ),
              ),
            )
          else
            AppSwitchTile(
              value: processing.noiseSuppression,
              onChanged: (on) => state.setMicProcessing(processing.copyWith(noiseStrength: on ? 2 : 0)),
              secondary: const Icon(Icons.graphic_eq),
              title: Text(context.l10n.noiseSuppression),
              subtitle: Text(context.l10n.basicNoise),
            ),
          // iPhone: Apple's Voice Isolation, for calls without headphones (call mode).
          if (isIOS) const _IphoneMicModeTile(),
          if (!Desktop.available) micBoostTile(context, state, processing),
          // The Windows app: a switch. Elsewhere it follows whether you use headphones (VoiceController.checkHeadphones).
          if (Desktop.available)
            AppSwitchTile(
              value: state.voice.windowsEcho,
              onChanged: state.setWindowsEcho,
              secondary: const Icon(Icons.surround_sound_outlined),
              title: Text(context.l10n.echo),
              subtitle: Text(context.l10n.echoWindows),
            )
          else
            ListTile(
              leading: const Icon(Icons.surround_sound_outlined),
              title: Text(context.l10n.echo),
              subtitle: Text(
                iphoneCallProcessing
                    ? context.l10n.echoApple
                    : processing.echoCancellation ? context.l10n.echoOn : context.l10n.echoOff,
              ),
            ),
          ...autoVolumeTiles(context, state, processing),
          if (appMicrophone) micSoundsTile(context, state),
          if (appMicrophone) recommendedMicTile(context, state),
        ]),
        equaliserSection(context, state, processing),
        compressorSection(context, state, processing),
      ];
  }
}

/// The accent colour, text size and frosted glass look. Changes show at once, everywhere in the app.
class AppearanceSettings extends StatelessWidget {
  const AppearanceSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final look = Appearance.instance;
    return SettingsPage(
      title: context.l10n.appearance,
      children: [
        SettingsSection(context.l10n.preview, [const _Preview()]),
        SettingsSection(context.l10n.seasonTheme, [
          for (final theme in [null, ...seasonalThemes])
            ListTile(
              leading: Icon(theme?.icon ?? Icons.block, color: theme?.accent),
              title: Text(theme?.name ?? context.l10n.none),
              subtitle: Text(theme?.description ?? context.l10n.usualLook),
              selected: look.season == theme?.id,
              trailing: look.season == theme?.id ? Icon(Icons.check, color: accent) : null,
              onTap: () {
                look.setSeason(theme?.id);
                if (look.seasonSounds == 'theme') Sounds.instance.previewJoin(); // a taste of its sounds
              },
            ),
        ]),
        // Phones only: how many results the search shows before you pick a kind.
        if (isPhone)
          SettingsSection(context.l10n.search, [
            ValueListenableBuilder<int>(
              valueListenable: SearchResults.count,
              builder: (context, count, _) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Results shown'),
                    const SizedBox(height: 4),
                    const Text(
                      'How many results the search shows. Tap People, Channels or another kind to see them all.',
                      style: TextStyle(fontSize: 13, color: mutedText),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<int>(
                      showSelectedIcon: false,
                      segments: [
                        for (final n in SearchResults.choices) ButtonSegment(value: n, label: Text('$n')),
                      ],
                      selected: {count},
                      onSelectionChanged: (picked) => unawaited(SearchResults.set(picked.first)),
                    ),
                  ],
                ),
              ),
            ),
          ]),
        SettingsSection(context.l10n.snowSounds, [
          SettingsControl(
            leading: const Icon(Icons.music_note_outlined),
            title: Text(context.l10n.sounds),
            subtitle: const Text('The chimes for voice, messages and pings. Seasonal ones work with any look.'),
            control: (stacked) => DropdownButton<String>(
              isExpanded: stacked,
              itemHeight: null,
              borderRadius: BorderRadius.circular(10),
              dropdownColor: dialogColor.withValues(alpha: 1),
              value: look.seasonSounds,
              underline: const SizedBox.shrink(),
              items: [
                const DropdownMenuItem(value: 'theme', child: Text('Same as the theme')),
                const DropdownMenuItem(value: 'usual', child: Text('Usual')),
                for (final theme in seasonalThemes) DropdownMenuItem(value: theme.id, child: Text(theme.name)),
              ],
              onChanged: (choice) {
                if (choice == null) return;
                look.setSeasonSounds(choice);
                Sounds.instance.previewJoin(); // a taste of them
              },
            ),
          ),
          AppSwitchTile(
              value: look.snowing,
              onChanged: (on) {
                look.setSnow(on);
                if (on) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
                    content: Text('Falling snow is on. It keeps the app redrawing, so it uses more CPU, GPU and battery.'),
                  ));
                }
              },
              secondary: const Icon(Icons.ac_unit),
              title: Text(context.l10n.fallingSnow),
              subtitle: const Text(
                'Light snow drifting over the app. It keeps the app redrawing, which uses more CPU, GPU and battery; '
                'pick how much under Snow settings. Works with or without a seasonal theme.',
              ),
            ),
          if (look.snowing) const _SnowSettings(),
        ]),
        SettingsSection(context.l10n.accent, [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (name, color) in accentChoices)
                  _Swatch(name: name, color: color, selected: look.accentColor == color, onTap: () => look.setAccent(color)),
              ],
            ),
          ),
        ]),
        SettingsSection(context.l10n.mentions, [const _HighlightSettings()]),
        SettingsSection(context.l10n.textSize, [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Row(
              children: [
                const Text('A', style: TextStyle(fontSize: 13, color: mutedText)),
                Expanded(
                  child: Slider(
                    value: look.textScale,
                    min: Appearance.minTextScale,
                    max: Appearance.maxTextScale,
                    divisions: 12,
                    // Only moved by dragging the knob: a tap on the bar (easy to make by accident while scrolling,
                    // above all on a phone) used to jump the size, often to the smallest.
                    allowedInteraction: SliderInteraction.slideThumb,
                    label: '${(look.textScale * 100).round()}%',
                    onChanged: look.setTextScale,
                  ),
                ),
                const Text('A', style: TextStyle(fontSize: 22, color: mutedText)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Row(
              children: [
                Text('${(look.textScale * 100).round()}%', style: const TextStyle(color: mutedText)),
                const Spacer(),
                if (look.textScale != 1)
                  TextButton(onPressed: () => look.setTextScale(1), child: const Text('Back to normal')),
              ],
            ),
          ),
        ]),
        SettingsSection(context.l10n.font, [_AppFontSettings()]),
        if (CursorStyle.available) SettingsSection(context.l10n.cursor, [CursorSettings()]),
        SettingsSection(context.l10n.effects, [
          if (canSeeThrough)
            AppSwitchTile(
              value: look.seeThrough,
              onChanged: look.setSeeThroughWindow,
              secondary: const Icon(Icons.window_outlined),
              title: Text(context.l10n.seeThrough),
              subtitle: Text(
                'See your desktop through the app. Choose a glass style and adjust how much shows through.',
              ),
              isThreeLine: true,
            ),
          if (canSeeThrough && look.seeThrough && glassStyles.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, box) => SegmentedButton<String>(
                      direction: box.maxWidth < glassStyles.length * MediaQuery.textScalerOf(context).scale(135)
                          ? Axis.vertical
                          : Axis.horizontal,
                      segments: [
                        for (final (id, name, _) in glassStyles)
                          ButtonSegment(value: id, label: Text(id == customBlurStyle ? context.l10n.customBlur : name)),
                      ],
                      selected: {look.glassStyle},
                      showSelectedIcon: false,
                      onSelectionChanged: (chosen) => look.setGlassStyle(chosen.first),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    look.glassStyle == customBlurStyle
                        ? context.l10n.customBlurNote
                        : glassStyles.firstWhere((s) => s.$1 == look.glassStyle, orElse: () => glassStyles.first).$3,
                    style: const TextStyle(fontSize: 13, color: mutedText),
                  ),
                  ValueListenableBuilder<String?>(
                    valueListenable: seeThroughProblem,
                    builder: (context, problem, _) => problem == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(problem, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Glass grey or not showing? Try these:\n'
                    '\u2022 Turn on Windows Settings \u2192 Personalization \u2192 Colors \u2192 Transparency effects.\n'
                    '\u2022 Turn off energy saver (Windows Settings \u2192 System \u2192 Power & battery): it turns '
                    'transparency off.\n'
                    '\u2022 If Windows blur looks black or grey, try No blur.\n'
                    '\u2022 Raise How see-through and lower Darker tint.\n'
                    '\u2022 Remote desktop, some graphics drivers and high-contrast themes also turn Windows\u2019 glass off.',
                    style: TextStyle(fontSize: 12, color: mutedText, height: 1.4),
                  ),
                  TextButton.icon(
                    onPressed: () => reapplySeeThrough(reset: true),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh glass'),
                  ),
                ],
              ),
            ),
          if (canSeeThrough && look.seeThrough && look.glassStyle == customBlurStyle)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.blur_on, size: 22),
                      const SizedBox(width: 16),
                      Expanded(child: Text(context.l10n.blurAmount, style: const TextStyle(fontSize: 16))),
                      Text('${(look.glassBlur * 100).round()}%', style: const TextStyle(color: mutedText)),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 38),
                    child: Slider(
                      value: look.glassBlur,
                      divisions: 20,
                      semanticFormatterCallback: (value) => '${(value * 100).round()}%',
                      onChanged: look.setGlassBlur,
                    ),
                  ),
                ],
              ),
            ),
          if (look.glassy)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.opacity, size: 22),
                      const SizedBox(width: 16),
                      const Expanded(child: Text('How see-through', style: TextStyle(fontSize: 16))),
                      Text('${(look.glassLevel * 100).round()}%', style: const TextStyle(color: mutedText)),
                    ],
                  ),
                  Row(
                    children: [
                      const SizedBox(width: 38),
                      const Text('Solid', style: TextStyle(fontSize: 12, color: mutedText)),
                      Expanded(
                        child: Slider(value: look.glassLevel, divisions: 20, onChanged: look.setGlassLevel),
                      ),
                      const Text('Clear', style: TextStyle(fontSize: 12, color: mutedText)),
                    ],
                  ),
                ],
              ),
            ),
          // See-through window: an extra dark tint over what shows through, for a darker app.
          if (canSeeThrough && look.seeThrough)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.brightness_4_outlined, size: 22),
                      const SizedBox(width: 16),
                      const Expanded(child: Text('Darker tint', style: TextStyle(fontSize: 16))),
                      Text('${(look.glassDarkness * 100).round()}%', style: const TextStyle(color: mutedText)),
                    ],
                  ),
                  Row(
                    children: [
                      const SizedBox(width: 38),
                      Text(context.l10n.none, style: TextStyle(fontSize: 12, color: mutedText)),
                      Expanded(
                        child: Slider(value: look.glassDarkness, divisions: 20, onChanged: look.setGlassDarkness),
                      ),
                      const Text('Dark', style: TextStyle(fontSize: 12, color: mutedText)),
                    ],
                  ),
                ],
              ),
            ),
          AppSwitchTile(
            value: look.frosted,
            onChanged: look.setFrosted,
            secondary: const Icon(Icons.blur_on),
            title: Text(context.l10n.glass),
            subtitle: Text(
              canSeeThrough && look.seeThrough
                  ? 'Adds a soft glow of your accent colour behind the glass.'
                  : 'See-through panels with a soft glow of your accent colour behind them. Light on your device: '
                        'the glow is drawn once, not every frame.',
            ),
            isThreeLine: true,
          ),
          AppSwitchTile(
            value: look.effectsOnlyInFront,
            onChanged: look.setEffectsOnlyInFront,
            secondary: const Icon(Icons.pause_rounded),
            title: Text(context.l10n.activeMotion),
            subtitle: Text(
              isPhone
                  ? 'Snow, moving profile cards and sliding role names stop as soon as you leave the app, '
                        'to save battery.'
                  : 'Snow, moving profile cards and sliding role names stop as soon as you switch to another window '
                        '(Alt+Tab), so they don’t slow down your game. They move again when you come back.',
            ),
            isThreeLine: true,
          ),
          AppSwitchTile(
            value: look.alwaysAnimate,
            onChanged: look.setAlwaysAnimate,
            secondary: const Icon(Icons.gif_box_outlined),
            title: Text(context.l10n.movingPictures),
            subtitle: Text(
              isPhone
                  ? 'Moving profile pictures play all the time, not just in someone’s profile. Uses a little more '
                        'battery.'
                  : look.effectsOnlyInFront
                  ? 'Moving profile pictures play all the time, not just when you point at them. Turn off “Only move '
                        'while you’re in the app” to keep them and banners moving behind other windows too.'
                  : 'Moving profile pictures play all the time, not just when you point at them. They, banners, '
                        'server icons and GIFs also keep moving behind other windows, which uses more processor.',
            ),
            isThreeLine: true,
          ),
        ]),
        Center(
          child: TextButton.icon(
            onPressed: look.reset,
            icon: const Icon(Icons.restart_alt),
            label: const Text('Reset appearance'),
          ),
        ),
      ],
    );
  }
}

/// A round colour to pick, with a tick when it's the one in use.
class _Swatch extends StatelessWidget {
  const _Swatch({required this.name, required this.color, required this.selected, required this.onTap});
  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: name,
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: AnimatedContainer(
        duration: Motion.time(context, 150),
        curve: Motion.enter,
        width: 44,
        height: 44,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 2),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: AnimatedScale(
            duration: Motion.time(context, 160),
            curve: Motion.enter,
            scale: selected ? 1 : 0,
            child: Icon(Icons.check_rounded, size: 20, color: Color.lerp(Colors.black, color, .14)),
          ),
        ),
      ),
    ),
  );
}

/// How a message that @mentions you or replies to you stands out: the classic gold, the theme's colours, a gradient
/// or two colours of your own, with a pretend message to see it.
class _HighlightSettings extends StatelessWidget {
  const _HighlightSettings();

  @override
  Widget build(BuildContext context) {
    final look = Appearance.instance;
    int rgb(Color c) => c.toARGB32() & 0xFFFFFF;
    final seasonGlows = look.seasonGlows;
    final themeColors = seasonGlows != null
        ? (rgb(seasonGlows[0]), rgb(seasonGlows[1]))
        : (rgb(look.accentColor), rgb(look.accentColor));
    final name = AppScope.of(context).user?.username ?? 'you';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'How a message that @mentions you, or replies to one of yours, stands out in chat.',
            style: TextStyle(color: mutedText, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              GradientSwatch(
                label: 'Classic gold',
                color: 0x7A6E2A,
                color2: 0xC9A93A,
                selected: look.highlight == 'classic',
                onTap: () => look.setHighlight('classic'),
              ),
              GradientSwatch(
                label: seasonGlows != null ? 'Seasonal theme' : 'Accent colour',
                color: themeColors.$1,
                color2: themeColors.$2,
                selected: look.highlight == 'theme',
                onTap: () => look.setHighlight('theme'),
              ),
              for (final (id, label, colors) in highlightPresets)
                GradientSwatch(
                  label: label,
                  color: rgb(colors[0]),
                  color2: rgb(colors[1]),
                  selected: look.highlight == id,
                  onTap: () => look.setHighlight(id),
                ),
              GradientSwatch(
                label: 'Your own colours',
                color: look.highlightFrom,
                color2: look.highlightTo,
                selected: look.highlight == 'custom',
                icon: look.highlight == 'custom' ? null : Icons.colorize,
                onTap: () => look.setHighlight('custom'),
              ),
            ],
          ),
          if (look.highlight == 'custom') ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: GradientEnd(
                    label: 'From',
                    color: look.highlightFrom,
                    onPicked: (c) => look.setHighlightColors(from: c),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GradientEnd(
                    label: 'To',
                    color: look.highlightTo,
                    onPicked: (c) => look.setHighlightColors(to: c),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Pick the same colour twice for one plain colour.',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
          ],
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
            decoration: highlightDecoration(),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '@${handleName(name)}',
                    style: TextStyle(color: accent, fontWeight: FontWeight.w600),
                  ),
                  const TextSpan(text: ' you coming to voice tonight?'),
                ],
              ),
              style: const TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

/// A pretend chat message, to see the colour and text size before leaving the page.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final name = state.user?.username ?? 'You';
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Avatar(name, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(shownName(name), style: nameStyleOf(name, TextStyle(fontWeight: FontWeight.w700, color: accent))),
                    const SizedBox(height: 2),
                    const Text('Anyone up for a game tonight? Jump in voice when you’re on!'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton(onPressed: () {}, child: const Text('Join voice')),
              FilledButton.tonal(onPressed: () {}, child: const Text('Invite people')),
            ],
          ),
        ],
      ),
    );
  }
}

/// The microphone, the speakers/headphones or the camera ([camera]) in use; tap to pick another.
class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.input, required this.state, this.camera = false});
  final bool input;
  final bool camera;
  final AppState state;

  String _title(BuildContext context) => camera
      ? context.l10n.camera
      : input
      ? context.l10n.microphone
      : context.l10n.speakers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => ListTile(
      leading: Icon(
        camera
            ? Icons.videocam_outlined
            : input
            ? Icons.mic_none_outlined
            : Icons.headphones_outlined,
      ),
      title: Text(_title(context)),
      subtitle: Text(
        (camera ? state.cameraDeviceName : state.audioDeviceName(input: input)) ?? context.l10n.systemDefault,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right, color: mutedText),
      onTap: () => _pick(context),
    ),
  );

  Future<void> _pick(BuildContext context) async {
    final devices = camera ? state.voice.cameras() : state.voice.devices(input: input);
    final chosen = camera
        ? state.voice.cameraId
        : input
        ? state.voice.inputId
        : state.voice.outputId;
    final picked = await showAppDialog<(MediaDevice?,)>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(_title(context)),
        children: [
          FutureBuilder(
            future: devices,
            builder: (context, list) {
              if (!list.hasData && !list.hasError) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final found = list.data ?? [];
              Widget option(MediaDevice? device, String name) => ListTile(
                leading: Icon(
                  (device?.deviceId) == chosen ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: (device?.deviceId) == chosen ? accent : mutedText,
                ),
                title: Text(name),
                onTap: () => Navigator.pop(context, (device,)),
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  option(null, context.l10n.systemDefault),
                  for (final d in found) option(d, d.label.isEmpty ? context.l10n.unnamedDevice : d.label),
                  if (found.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                      child: Text(
                        camera
                            ? context.l10n.noCamera
                            : input
                            ? context.l10n.noMic
                            : context.l10n.noOutput,
                        style: const TextStyle(color: mutedText),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
    if (picked == null) return;
    if (camera) return state.setCameraDevice(picked.$1);
    await state.setAudioDevice(input: input, device: picked.$1);
  }
}

/// The people you've blocked, with a button to unblock each; your data, encryption, and the privacy policy and terms.
class SafetySettings extends StatelessWidget {
  const SafetySettings({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return SettingsPage(
      title: context.l10n.privacySecurity,
      // A builder, so the list changes as soon as someone is unblocked.
      builder: () => [
        if (state.user != null && !RegExp(r'@(review\.invalid|guest\.test)$', caseSensitive: false).hasMatch(state.user!.email ?? ''))
          SettingsSection(context.l10n.accountSecurity, [TwoFactorTile(api: state.api, account: state.user!.username)]),
        SettingsSection(context.l10n.whoMessages, [_DmMode()]),
        // Only the Windows app can see which game or app is running (activity.dart); every app says when you share
        // your screen.
        if (!Desktop.available)
          SettingsSection(context.l10n.activity, [_streamingSwitch(state), _LiveChannels(state.api), _SpotifyLink(state.api)])
        else
          SettingsSection(context.l10n.activity, [
            _streamingSwitch(state),
            _LiveChannels(state.api),
            _SpotifyLink(state.api),
            AppSwitchTile(
              value: state.shareActivity,
              onChanged: state.setShareActivity,
              secondary: const Icon(Icons.sports_esports_outlined),
              title: Text(context.l10n.showActivity),
              subtitle: const Text('Shows the game you have open, or an app you added, on your profile card.'),
            ),
            for (final app in state.activityApps)
              ListTile(
                leading: _AppIcon(app.path),
                title: Text(app.label),
                subtitle: Text(app.exe),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Change the text',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () async {
                        final label = await _askActivityText(context, app.label);
                        if (label == null) return;
                        await state.setActivityApps([
                          for (final a in state.activityApps) a == app ? ActivityApp(a.path, label) : a,
                        ]);
                      },
                    ),
                    IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () =>
                          state.setActivityApps([for (final a in state.activityApps) if (a != app) a]),
                    ),
                  ],
                ),
              ),
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: Text(context.l10n.addApp),
              subtitle: const Text('Pick one that’s open now. It shows on your profile card while it runs.'),
              onTap: () => _addActivityApp(context, state),
            ),
          ]),
        SettingsSection(context.l10n.blocked, [
          if (state.blocked.isEmpty)
            ListTile(
              leading: const Icon(Icons.block),
              title: Text(context.l10n.noOne),
              subtitle: Text('People you block can’t send you friend requests, and you won’t hear them in voice.'),
            ),
          for (final person in state.blocked)
            ListTile(
              leading: Avatar(person.username, size: 32),
              title: Text(person.name),
              trailing: TextButton(
                onPressed: () => state.setBlocked(person.id, false).catchError((Object e) {
                  if (context.mounted) showError(context, e);
                }),
                child: const Text('Unblock'),
              ),
            ),
        ]),
        SettingsSection(context.l10n.restricted, [
          if (state.restricted.isEmpty)
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: Text(context.l10n.noOne),
              subtitle: Text(
                'People you restrict can still message you, but it comes here without a notification. They can’t '
                'see when you’re online, what you’re doing, or when you’ve read their messages, and aren’t told.',
              ),
            ),
          for (final person in state.restricted)
            Builder(
              builder: (context) {
                final dm = state.restrictedDmWith(person.id);
                final unread = dm?.unread ?? 0;
                return ListTile(
                  leading: Avatar(person.username, size: 32),
                  title: Text(person.name),
                  subtitle: Text(
                    dm == null
                        ? 'No messages'
                        : unread > 0
                        ? '$unread new message${unread == 1 ? '' : 's'}'
                        : 'Open messages',
                  ),
                  // Their DM opens from here (it isn't in your DMs).
                  onTap: dm == null
                      ? null
                      : () {
                          final navigator = Navigator.of(context);
                          navigator.popUntil((route) => route.isFirst);
                          openDm(navigator.context, state, dm);
                        },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (unread > 0) Badge(label: Text('$unread')),
                      TextButton(
                        onPressed: () => state.setRestricted(person.id, false).catchError((Object e) {
                          if (context.mounted) showError(context, e);
                        }),
                        child: const Text('Unrestrict'),
                      ),
                    ],
                  ),
                );
              },
            ),
        ]),
        const _MyReports(),
        SettingsSection(context.l10n.yourData, [
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(context.l10n.downloadData),
            subtitle: const Text('Everything the server has about you, as a file.'),
            onTap: () async {
              try {
                await launchUrl(await state.api.dataDownload(), mode: LaunchMode.externalApplication);
              } catch (e) {
                if (context.mounted) showError(context, e);
              }
            },
          ),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(context.l10n.encryption),
            subtitle: const Text(
              'Direct messages and group chats are encrypted on your device: only the people in them can read them. '
              'Server channels aren’t. A chat shows a lock once it’s encrypted.',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(context.l10n.privacyPolicy),
            onTap: () => launchUrl(state.api.page('/privacy'), mode: LaunchMode.externalApplication),
          ),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: Text(context.l10n.terms),
            onTap: () => launchUrl(state.api.page('/terms'), mode: LaunchMode.externalApplication),
          ),
          ListTile(
            leading: const Icon(Icons.school_outlined),
            title: Text(context.l10n.welcomeTour),
            subtitle: Text(context.l10n.welcomeTourHint),
            onTap: () => showTutorial(context),
          ),
        ]),
      ],
    );
  }
}

/// Who can message you: open, message requests or friends only (kept on the server, which turns the others away).
class _DmMode extends StatefulWidget {
  const _DmMode();
  @override
  State<_DmMode> createState() => _DmModeState();
}

class _DmModeState extends State<_DmMode> {
  static const modes = [
    ('open', 'Open', 'Anyone you share a server with can DM and call you.'),
    ('requests', 'Requests', 'DMs from people who aren’t your friends go to Message requests until you accept them.'),
    ('friends', 'Friends only', 'People who aren’t your friends can’t DM or call you, even if you share a server.'),
  ];
  String? mode;
  bool saving = false;
  Api? api;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (api != null) return;
    api = AppScope.of(context).api;
    api!.dmMode().then((value) {
      if (mounted) setState(() => mode = value);
    }, onError: (Object _) {});
  }

  Future<void> _set(String value) async {
    final was = mode;
    setState(() {
      mode = value;
      saving = true;
    });
    try {
      final saved = await api!.setDmMode(value);
      if (mounted) setState(() => mode = saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => mode = was);
      showError(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<String>(
          segments: [for (final (id, name, _) in modes) ButtonSegment(value: id, label: Text(name))],
          selected: {?mode},
          emptySelectionAllowed: mode == null,
          showSelectedIcon: false,
          onSelectionChanged: mode == null || saving ? null : (chosen) => _set(chosen.first),
        ),
        const SizedBox(height: 6),
        Text(
          mode == null ? 'Loading…' : modes.firstWhere((m) => m.$1 == mode, orElse: () => modes.first).$3,
          style: const TextStyle(fontSize: 13, color: mutedText),
        ),
      ],
    ),
  );
}

/// The reports you've sent and what came of them, and (when there are any) your pictures and videos the picture
/// check removed from servers, which you can appeal.
class _MyReports extends StatefulWidget {
  const _MyReports();
  @override
  State<_MyReports> createState() => _MyReportsState();
}

class _MyReportsState extends State<_MyReports> {
  late Future<(List<MyReport>, List<RemovedPicture>)> reports = AppScope.of(context).api.myReportsAndRemoved();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: reports,
    builder: (context, snapshot) {
      final data = snapshot.data;
      if (data == null) {
        return SettingsSection('Your reports', [
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: Text(snapshot.hasError ? 'Couldn’t load your reports.' : 'Loading…'),
          ),
        ]);
      }
      final (list, removed) = data;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (removed.isNotEmpty)
            SettingsSection('Removed by the picture check', [
              for (final r in removed)
                ListTile(
                  leading: const Icon(Icons.hide_image_outlined),
                  title: Text(r.what, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(r.outcome),
                  trailing: r.canAppeal
                      ? TextButton(
                          onPressed: () async {
                            final api = AppScope.of(context).api;
                            if (await appealRemoval(context, api, r.id) && mounted) {
                              setState(() {
                                reports = api.myReportsAndRemoved();
                              });
                            }
                          },
                          child: const Text('Appeal'),
                        )
                      : null,
                ),
            ]),
          SettingsSection('Your reports', [
            if (list.isEmpty)
              const ListTile(
                leading: Icon(Icons.flag_outlined),
                title: Text('None'),
                subtitle: Text('Report a message by holding it (or right-clicking it), or a person from their profile card.'),
              )
            else
              for (final r in list)
                ListTile(
                  leading: Icon(r.resolved ? Icons.check_circle_outline : Icons.hourglass_empty_rounded),
                  title: Text('${r.about}: ${r.reason}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(r.outcome),
                ),
          ]),
        ],
      );
    },
  );
}

/// A settings page: a title bar, then its sections in a centred column, kept up to date with the app's state.
/// A settings page: its title in the bar, and its sections down the middle. [builder], when given, makes them afresh
/// whenever the app's state changes.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.title, this.children = const [], this.builder, this.list, this.actions});
  final String title;

  /// Buttons on the right of the top bar, such as Save.
  final List<Widget>? actions;
  final List<Widget> children;
  final List<Widget> Function()? builder;

  /// The page's last section, made with [builder], when it can hold hundreds of rows (a [SettingsListSection]).
  final SettingsListSection? Function()? list;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      backgroundColor: _pageColor,
      appBar: AppBar(title: Text(title), backgroundColor: _pageColor, actions: actions),
      body: ListenableBuilder(
        listenable: Listenable.merge([state, state.voice]),
        builder: (context, _) {
          // Made out here: the space changes on every frame the keyboard slides, and only the padding needs it.
          final rows = builder?.call() ?? children;
          final last = list?.call();
          return ContainedLayout(
            // Glass pages skip the full route fade. Move only their contents.
            builder: (context, box) {
              final padding = EdgeInsets.symmetric(horizontal: max(16, (box.maxWidth - 720) / 2), vertical: 16);
              return MotionIn(
                onMount: Appearance.instance.glassy,
                fade: false,
                child: list == null
                    ? ListView(padding: padding, children: rows)
                    : CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: padding.copyWith(bottom: 0),
                            sliver: SliverList.list(children: rows),
                          ),
                          SliverPadding(padding: padding.copyWith(top: 0), sliver: last),
                        ],
                      ),
              );
            },
          );
        },
      ),
    );
  }
}

/// A wide control gets its own line on a small screen or with enlarged text.
class SettingsControl extends StatelessWidget {
  const SettingsControl({super.key, required this.leading, required this.title, this.subtitle, required this.control});

  final Widget leading;
  final Widget title;
  final Widget? subtitle;
  final Widget Function(bool stacked) control;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final stacked = box.maxWidth < 32 * MediaQuery.textScalerOf(context).scale(16);
      final description = ListTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: stacked ? null : control(false),
      );
      if (!stacked) return description;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          description,
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: control(true)),
        ],
      );
    },
  );
}

/// A heading and a rounded card holding [children], with lines between them.
class SettingsSection extends StatelessWidget {
  const SettingsSection(this.title, this.children, {super.key});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _title(title),
        Material(
          color: _cardColor,
          clipBehavior: Clip.antiAlias,
          shape: _shape,
          child: MotionSize(
            child: Column(
              children: [
                for (final (i, child) in children.indexed) ...[if (i > 0) const Divider(height: 1, indent: 56), child],
              ],
            ),
          ),
        ),
      ],
    ),
  );

  static Widget _title(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      title,
      style: const TextStyle(color: mutedText, fontWeight: FontWeight.w600, fontSize: 13),
    ),
  );

  static const _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(14)),
    side: BorderSide(color: Colors.white10),
  );

  /// A section around [sliver], for a list too long to make in one go. What's tapped in it needs a Material of its own:
  /// a splash on the page's would be under the section.
  static List<Widget> slivers(String title, Widget sliver) => [
    SliverToBoxAdapter(key: ValueKey('$title title'), child: _title(title)),
    DecoratedSliver(
      key: ValueKey(title),
      decoration: ShapeDecoration(color: _cardColor, shape: _shape),
      sliver: sliver,
    ),
    SliverToBoxAdapter(key: ValueKey('$title end'), child: const SizedBox(height: 20)),
  ];
}

/// A [SettingsSection] for a list that can get long, such as a server's members: it looks the same, but past 30 rows
/// only the ones on screen are made. A sliver, for [SettingsPage.list].
class SettingsListSection extends StatelessWidget {
  const SettingsListSection(this.title, {super.key, required this.ids, required this.row, required this.empty});
  final String title;

  /// Whose rows these are, in order: a row stays the same person's when others come, go or are searched away.
  final List<String> ids;
  final Widget Function(int index) row;

  /// What stands there without any rows.
  final Widget empty;

  @override
  Widget build(BuildContext context) {
    if (ids.length <= 30) {
      return SliverToBoxAdapter(
        child: SettingsSection(title, [if (ids.isEmpty) empty else for (var i = 0; i < ids.length; i++) row(i)]),
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: SettingsSection._title(title)),
        // One card behind all the rows, so there are no seams between them, also where it's see-through.
        DecoratedSliver(
          decoration: ShapeDecoration(color: _cardColor, shape: SettingsSection._shape),
          sliver: SliverList.builder(
            itemCount: ids.length,
            findChildIndexCallback: (key) {
              final i = ids.indexOf((key as ValueKey<String>).value);
              return i < 0 ? null : i;
            },
            itemBuilder: (context, i) =>
                _ListRow(key: ValueKey(ids[i]), first: i == 0, last: i == ids.length - 1, child: row(i)),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }
}

/// One row of a long [SettingsListSection], with the line under it. (The one the keyboard is on isn't thrown away when
/// it's scrolled out of sight: anything that lights up for the keyboard sees to that itself.)
class _ListRow extends StatelessWidget {
  const _ListRow({super.key, required this.first, required this.last, required this.child});
  final bool first;
  final bool last;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const corner = Radius.circular(14);
    // The card doesn't clip its rows: what lights up under the mouse follows its round corners here.
    return ClipRRect(
      clipBehavior: first || last ? Clip.antiAlias : Clip.none,
      borderRadius: BorderRadius.vertical(top: first ? corner : Radius.zero, bottom: last ? corner : Radius.zero),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          children: [
            child,
            if (!last) const Divider(height: 1, indent: 56),
          ],
        ),
      ),
    );
  }
}

/// A row that opens another settings page.
class SettingsNavRow extends StatelessWidget {
  const SettingsNavRow({super.key, required this.icon, required this.title, required this.onTap});
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: 60,
    leading: Icon(icon),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
    trailing: const Icon(Icons.chevron_right, color: mutedText),
    onTap: onTap,
  );
}

/// Your profile picture, name and email, with buttons to choose a new picture or remove it.
class _Profile extends StatefulWidget {
  const _Profile();
  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  bool busy = false; // changing your profile picture
  bool bannerBusy = false; // changing your banner picture
  bool saving = false; // saving your bio or banner colour

  /// Your bio and banner as the server has them; null while loading.
  ProfileLook? look;
  late final AppState _owner;
  String? _session;
  String? loadError;
  final bio = TextEditingController();
  bool _started = false;

  /// The banner colour the server last answered with, and how many times a colour was tapped (the latest one wins).
  int? _savedColor;
  int _colorTaps = 0;

  /// The same for the card's style (with whether its effect stays on the banner) and the badges.
  (String?, bool) _savedStyle = (null, false);
  int _styleTaps = 0;
  List<String>? _savedBadges;
  int _badgeTaps = 0;

  /// The badges you can show on your card (Destinova admin, app tester) and the ones you show; null while loading.
  ({List<String> available, List<String> shown})? badges;
  late bool _hadSupporter;

  // The shop can open on top of this page from the card customiser.
  void _shopChanged() {
    if (_owner.hasSupporter == _hadSupporter || _owner.api.token != _session) return;
    _hadSupporter = _owner.hasSupporter;
    _refreshBadges();
  }

  void _refreshBadges() {
    _owner.api.myBadges().then((mine) {
      if (!mounted || _owner.api.token != _session) return;
      _savedBadges = mine.shown;
      setState(() => badges = mine);
    }, onError: (Object _) {});
  }

  /// The bio and colour saves, one after another, so they reach the server in the order they were made.
  Future<void> _saves = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() save) {
    final result = _saves.then((_) => save());
    _saves = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _owner = AppScope.of(context);
    _session = _owner.api.token;
    _hadSupporter = _owner.hasSupporter;
    _owner.addListener(_shopChanged);
    bio.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _owner.removeListener(_shopChanged);
    bio.dispose();
    super.dispose();
  }

  void _remember(ProfileLook saved) {
    if (_owner.api.token == _session) _owner.profileCards.myLook = saved;
  }

  Future<void> _load() async {
    final state = AppScope.of(context);
    setState(() => loadError = null);
    try {
      final (loaded, _) = await state.api.myProfileAndSettings();
      if (!mounted) return;
      _remember(loaded);
      setState(() => look = loaded);
      _savedColor = loaded.bannerColor;
      _savedStyle = (loaded.cardStyle, loaded.keepBannerEffect);
      bio.text = loaded.bio;
      // The badges section only shows once this answers (a server from before badges has none to give).
      _refreshBadges();
    } catch (e) {
      if (mounted) setState(() => loadError = e.toString());
    }
  }

  Future<void> _choose() async {
    final state = AppScope.of(context);
    final XFile? file;
    try {
      // No size limits here: the picker would turn a GIF into a still picture. preparePicture shrinks the rest.
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (_) {
      if (mounted) showError(context, 'Couldn’t open your pictures. Check that the app is allowed to see them.');
      return;
    }
    if (file == null) return;
    final chosen = await file.readAsBytes();
    // Framing it first (a GIF too: every frame is cropped, so it keeps moving).
    Rect? area;
    if (mounted) {
      try {
        area = await framePicture(context, chosen);
      } catch (_) {
        if (mounted) showError(context, 'That file isn’t a picture the app can read. Try a JPEG, PNG or GIF.');
        return;
      }
      if (area == null) return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      final (bytes, type) = await preparePicture(chosen, area: area);
      await state.setPicture(bytes, type: type);
      if (mounted) showMessage(context, 'Profile picture updated.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _remove() async {
    final state = AppScope.of(context);
    setState(() => busy = true);
    try {
      await state.setPicture(null);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Choosing a banner picture: framed wide, then uploaded straight away (like a profile picture).
  Future<void> _chooseBanner() async {
    final state = AppScope.of(context);
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (_) {
      if (mounted) showError(context, 'Couldn’t open your pictures. Check that the app is allowed to see them.');
      return;
    }
    if (file == null) return;
    final chosen = await file.readAsBytes();
    Rect? area;
    if (mounted) {
      try {
        area = await framePicture(context, chosen, aspect: bannerAspect);
      } catch (_) {
        if (mounted) showError(context, 'That file isn’t a picture the app can read. Try a JPEG, PNG or GIF.');
        return;
      }
      if (area == null) return;
    }
    if (!mounted) return;
    setState(() => bannerBusy = true);
    try {
      final (bytes, type) = await prepareBanner(chosen, area: area);
      final now = await state.api.setBanner(bytes, type);
      _remember(now);
      if (now.banner case final version?) Banners.instance.put(state.user!.id, version, bytes);
      if (mounted) {
        setState(() => look = _withBanner(now.banner));
        showMessage(context, 'Banner updated.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => bannerBusy = false);
    }
  }

  Future<void> _removeBanner() async {
    final state = AppScope.of(context);
    setState(() => bannerBusy = true);
    try {
      _remember(await state.api.removeBanner());
      if (mounted) setState(() => look = _withBanner(null));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => bannerBusy = false);
    }
  }

  // The saved bio and colour stay as they were; only the banner picture changed.
  ProfileLook _withBanner(String? version) =>
      (look ?? const ProfileLook()).withBanner(version);

  /// Saves the banner colour straight away (with the bio as it's saved, not as it's being typed).
  Future<void> _setColor(Color? color) async {
    final before = look;
    if (before == null) return;
    final value = color?.toARGB32();
    if (value == before.bannerColor) return;
    final tap = ++_colorTaps;
    final api = AppScope.of(context).api;
    setState(() => look = before.withBioAndColor(before.bio, value));
    try {
      await _inTurn(() async {
        if (tap != _colorTaps) return; // tapped again since: that tap saves its colour
        final saved = await api.setProfile(bio: (look ?? before).bio, bannerColor: value);
        _remember(saved);
        _savedColor = saved.bannerColor;
        if (mounted && tap == _colorTaps) {
          setState(() => look = (look ?? before).withBioAndColor(saved.bio, saved.bannerColor));
        }
      });
    } catch (e) {
      if (mounted && tap == _colorTaps) {
        setState(() => look = (look ?? before).withBioAndColor((look ?? before).bio, _savedColor));
        showError(context, e);
      }
    }
  }

  /// Opens the Customise menu (colours, frame, effect) and saves what's picked there.
  Future<void> _customiseCard(String name) async {
    final current = look;
    if (current == null) return;
    final picked = await customiseCard(
      context,
      start: current.cardStyle,
      banner: ProfileBanner.colorOf(name, current),
      keepScene: current.keepBannerEffect,
    );
    if (mounted) await _setCardStyle(picked);
  }

  /// Saves the card's style (by name; null for plain) straight away; puts the old one back if that fails.
  Future<void> _setCardStyle(String? value, {bool? keepBannerEffect}) async {
    final before = look;
    if (before == null) return;
    final keep = keepBannerEffect ?? before.keepBannerEffect;
    if (value == before.cardStyle && keep == before.keepBannerEffect) return;
    final tap = ++_styleTaps;
    final api = AppScope.of(context).api;
    ProfileLook styled(ProfileLook l, String? s, bool persistent) =>
        ProfileLook(bio: l.bio, bannerColor: l.bannerColor, banner: l.banner, cardStyle: s, keepBannerEffect: persistent);
    setState(() => look = styled(before, value, keep));
    try {
      final saved = await _inTurn(() => api.setCardStyle(value, keepBannerEffect: keep));
      _remember(saved);
      _savedStyle = (saved.cardStyle, saved.keepBannerEffect);
      if (mounted && tap == _styleTaps) {
        setState(() => look = styled(look!, saved.cardStyle, saved.keepBannerEffect));
      }
    } catch (e) {
      if (mounted && tap == _styleTaps) {
        setState(() => look = styled(look!, _savedStyle.$1, _savedStyle.$2));
        showError(context, e);
      }
    }
  }

  /// Turns a badge on your card on or off straight away; puts it back if that fails.
  Future<void> _setBadge(String badge, bool on) async {
    final before = badges;
    if (before == null) return;
    final shown = [for (final b in before.available) if (b == badge ? on : before.shown.contains(b)) b];
    final tap = ++_badgeTaps;
    final api = AppScope.of(context).api;
    setState(() => badges = (available: before.available, shown: shown));
    try {
      final saved = await _inTurn(() => api.setBadges(shown));
      _savedBadges = saved.shown;
      if (look != null) _remember(look!);
      if (mounted && tap == _badgeTaps) setState(() => badges = saved);
    } catch (e) {
      if (mounted && tap == _badgeTaps) {
        setState(() => badges = (available: before.available, shown: _savedBadges ?? before.shown));
        showError(context, e);
      }
    }
  }

  Future<void> _saveBio() async {
    final before = look;
    if (before == null) return;
    setState(() => saving = true);
    final api = AppScope.of(context).api;
    final text = bio.text;
    try {
      final saved = await _inTurn(() async {
        // The colour as last tapped (a colour save waiting behind this one sends the same).
        final saved = await api.setProfile(bio: text, bannerColor: (look ?? before).bannerColor);
        _remember(saved);
        _savedColor = saved.bannerColor;
        if (mounted) setState(() => look = (look ?? before).withBioAndColor(saved.bio, look?.bannerColor));
        return saved;
      });
      if (!mounted) return;
      // The server tidies it (spaces at the ends, empty lines). What's typed since the save stays.
      if (bio.text == text && text != saved.bio) bio.text = saved.bio;
      showMessage(context, 'Bio saved.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = AppScope.of(context).user;
    final name = user?.username ?? '';
    final look = this.look;
    final bioChanged = look != null && bio.text.trim() != look.bio;
    return ValueListenableBuilder(
      valueListenable: Avatars.instance.of(name),
      builder: (context, picture, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('NAME', style: _label),
            const SizedBox(height: 8),
            const _NameEditor(),
            const SizedBox(height: 24),
            // Its own part under both names, not between them.
            const _NameFontPicker(),
            const SizedBox(height: 24),
            // A live preview of your profile card: the banner, your picture on it, your name and bio as you type it.
            const Text('PREVIEW', style: _label),
            const SizedBox(height: 8),
            // As wide as the card itself is on a computer (380 at most), so it looks like the one friends see.
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: _preview(name, user?.id ?? '', picture != null),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              picture == null
                  ? 'Friends see your initials until you add a picture.'
                  : 'Friends see this next to your name.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: mutedText, fontSize: 13),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: busy ? null : _choose,
                  style: _pictureButtonStyle,
                  icon: const Icon(Icons.photo_outlined, size: 18),
                  label: Text(picture == null ? 'Add picture' : 'Change picture'),
                ),
                if (picture != null) _removeButton(busy ? null : _remove),
              ],
            ),
            const SizedBox(height: 24),
            const Text('BANNER', style: _label),
            const SizedBox(height: 8),
            if (loadError != null)
              Row(
                children: [
                  Expanded(
                    child: Text(loadError!, style: const TextStyle(color: danger)),
                  ),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ],
              )
            else if (look == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else ...[
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: bannerBusy ? null : _chooseBanner,
                    style: _pictureButtonStyle,
                    icon: bannerBusy
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.wallpaper_outlined, size: 18),
                    label: Text(look.banner == null ? 'Upload banner picture' : 'Change banner picture'),
                  ),
                  if (look.banner != null) _removeButton(bannerBusy ? null : _removeBanner),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                look.banner == null ? 'Or pick a colour:' : 'Colour (shown if you remove the picture):',
                style: const TextStyle(color: mutedText, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _BannerSwatch(
                    color: Avatar.colorFor(name),
                    label: 'Default (from your name)',
                    selected: look.bannerColor == null,
                    auto: true,
                    onTap: () => _setColor(null),
                  ),
                  for (final (label, color) in [...accentChoices, ('White', Colors.white)])
                    _BannerSwatch(
                      color: color,
                      label: label,
                      selected: look.bannerColor == color.toARGB32(),
                      onTap: () => _setColor(color),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              const Text('SAVED LOOKS', style: _label),
              const SizedBox(height: 4),
              const Text(
                'Save your picture, banner and card style to switch back to them later.',
                style: TextStyle(color: mutedText, fontSize: 13),
              ),
              const SizedBox(height: 10),
              _SavedLooks(
                bannerColor: ProfileBanner.colorOf(name, look),
                canSave: picture != null || look.banner != null || look.cardStyle != null,
                busy: busy || bannerBusy,
                onUsed: (now) {
                  final before = this.look;
                  if (!mounted) return;
                  _styleTaps++;
                  _savedStyle = (now.cardStyle, now.keepBannerEffect);
                  setState(
                    () => this.look = ProfileLook(
                      bio: before?.bio ?? '',
                      bannerColor: before?.bannerColor,
                      banner: now.banner,
                      cardStyle: now.cardStyle,
                      keepBannerEffect: now.keepBannerEffect,
                    ),
                  );
                },
              ),
              const SizedBox(height: 24),
              const Text('CARD STYLE', style: _label),
              const SizedBox(height: 4),
              const Text(
                'How your profile card looks to everyone who opens it.',
                style: TextStyle(color: mutedText, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  CardStyleSample(
                    style: cardStyleOf(look.cardStyle),
                    label: 'Your card',
                    keepScene: look.keepBannerEffect,
                    banner: ProfileBanner.colorOf(name, look),
                    selected: false,
                    onTap: () => _customiseCard(name),
                  ),
                  FilledButton.icon(
                    onPressed: () => _customiseCard(name),
                    icon: const Icon(Icons.palette_outlined),
                    label: const Text('Customise'),
                  ),
                ],
              ),
              if (cardStyleOf(look.cardStyle).decor.coversBanner)
                ComBannerChoice(look, (cover) => _setCardStyle(look.cardStyle, keepBannerEffect: cover))
              else if (cardStyleOf(look.cardStyle).decor.scene)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.keepBannerEffect),
                  subtitle: Text(context.l10n.keepBannerEffectHint),
                  value: look.keepBannerEffect,
                  onChanged: (on) => _setCardStyle(look.cardStyle, keepBannerEffect: on),
                ),
              // Beta testers: their free cards (nothing for anyone else).
              const BetaCardsBanner(padding: EdgeInsets.only(top: 10)),
              const SizedBox(height: 24),
              const Text('ABOUT ME', style: _label),
              const SizedBox(height: 8),
              TextField(
                controller: bio,
                maxLength: 190,
                maxLengthEnforcement: MaxLengthEnforcement.enforced,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'A few words about you, for your profile card'),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: bioChanged && !saving ? _saveBio : null,
                  child: Text(saving ? 'Saving…' : 'Save bio'),
                ),
              ),
              // Only for Destinova's admins, developers, the app's testers and supporters: a badge next to their name on their card.
              if (badges case final b? when b.available.isNotEmpty) ...[
                const SizedBox(height: 24),
                const Text('BADGES', style: _label),
                const SizedBox(height: 4),
                const Text(
                  'Show a badge next to your name on your profile card.',
                  style: TextStyle(color: mutedText, fontSize: 13),
                ),
                if (b.available.contains('admin'))
                  AppSwitchTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.verified_user_rounded, color: adminBadgeColor),
                    title: const Text('Destinova Admin'),
                    value: b.shown.contains('admin'),
                    onChanged: (on) => _setBadge('admin', on),
                  ),
                if (b.available.contains('developer'))
                  AppSwitchTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.code_rounded, color: developerBadgeColor),
                    title: const Text('Developer'),
                    value: b.shown.contains('developer'),
                    onChanged: (on) => _setBadge('developer', on),
                  ),
                if (b.available.contains('tester'))
                  AppSwitchTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.science_rounded, color: testerBadgeColor),
                    title: const Text('Tester'),
                    value: b.shown.contains('tester'),
                    onChanged: (on) => _setBadge('tester', on),
                  ),
                if (b.available.contains('supporter'))
                  AppSwitchTile(
                    contentPadding: EdgeInsets.zero,
                    secondary: const Icon(Icons.favorite_rounded, color: supporterBadgeColor),
                    title: const Text('Supporter'),
                    value: b.shown.contains('supporter'),
                    onChanged: (on) => _setBadge('supporter', on),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  static const _pictureButtonStyle = ButtonStyle(
    visualDensity: VisualDensity.standard,
    minimumSize: WidgetStatePropertyAll(Size(0, 40)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
  );

  Widget _removeButton(VoidCallback? onPressed) => OutlinedButton(
    onPressed: onPressed,
    style: _pictureButtonStyle.merge(OutlinedButton.styleFrom(foregroundColor: danger)),
    child: const Text('Remove'),
  );

  Widget _preview(String name, String userId, bool hasPicture) {
    final text = bio.text.trim();
    final style = cardStyleOf(look?.cardStyle);
    final banner = ProfileBanner.colorOf(name, look);
    // Quieter words: dark grey on a white card (its other words are dark already, see CardTone).
    final muted = style.light(banner) ? CardTone.lightMuted : mutedText;
    return Container(
      clipBehavior: Clip.none,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: StyledCard(
        style: style,
        banner: banner,
        radius: 14,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final bannerHeight = ProfileBanner.heightFor(box.maxWidth);
              return SizedBox(
            height: bannerHeight + 40,
            child: Stack(
              children: [
                CardEffectOver(
                  keepScene: look?.keepBannerEffect ?? false,
                  child: ProfileBanner(userId: userId, username: name, look: look, height: bannerHeight),
                ),
                Positioned(
                  left: 14,
                  top: bannerHeight - 44,
                  child: Tooltip(
                    message: hasPicture ? 'Change your profile picture' : 'Add a profile picture',
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: busy ? null : _choose,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: style.top(banner), shape: BoxShape.circle),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            busy
                                ? const SizedBox.square(
                                    dimension: 76,
                                    child: Padding(
                                      padding: EdgeInsets.all(20),
                                      child: CircularProgressIndicator(strokeWidth: 3),
                                    ),
                                  )
                                : GifsPlay(playing: true, child: Avatar(name, size: 76)),
                            Positioned(
                              right: -2,
                              bottom: -2,
                              child: CircleAvatar(
                                radius: 13,
                                backgroundColor: accent,
                                child: Icon(Icons.photo_camera, size: 14, color: accentInk),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Rebuilt when the app state changes, so a newly picked name font shows here at once.
                ListenableBuilder(
                  listenable: AppScope.of(context),
                  builder: (context, _) => Text(
                    shownName(name),
                    style: nameStyleOf(name, const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                ),
                // Always here, so the page doesn't jump as you start typing (the real card leaves it out when empty).
                ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: style.box(banner), borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('ABOUT ME', style: _label.copyWith(color: muted)),
                        const SizedBox(height: 6),
                        text.isEmpty
                            ? Text('Your bio shows here.', style: TextStyle(color: muted))
                            : Text(text),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }
}

/// Your name: what everyone sees (it doesn't have to be unique). The # number people add you with stays the same
/// when it can, and shows only on your profile card.
class _NameEditor extends StatefulWidget {
  const _NameEditor();

  @override
  State<_NameEditor> createState() => _NameEditorState();
}

class _NameEditorState extends State<_NameEditor> {
  late final AppState state = AppScope.of(context);
  late final shown = TextEditingController(text: state.user?.displayName ?? '');
  // The display name the field was last filled from, so a name that arrives later (the account still loading, or
  // changed on another device) fills it too, unless you're already typing a new one.
  late String? _shownFrom = state.user?.displayName;
  late final name = TextEditingController(text: state.user?.handle ?? '');
  late final tag = TextEditingController(text: _tagOf(state.user?.username ?? ''));
  bool savingShown = false, savingName = false;

  static String _tagOf(String username) => RegExp(r'#(\d{4})$').firstMatch(username)?[1] ?? '';

  @override
  void dispose() {
    shown.dispose();
    name.dispose();
    tag.dispose();
    super.dispose();
  }

  bool get _shownChanged => shown.text.trim() != (state.user?.displayName ?? '');
  bool get _nameChanged =>
      name.text.trim().isNotEmpty &&
      (name.text.trim() != state.user?.handle || tag.text.trim() != _tagOf(state.user?.username ?? ''));

  Future<void> _saveShown() async {
    if (savingShown || !_shownChanged) return;
    setState(() => savingShown = true);
    try {
      final text = shown.text;
      await state.setDisplayName(text);
      if (!mounted) return;
      final saved = state.user?.displayName ?? '';
      if (shown.text == text) shown.text = saved; // (what's typed since stays)
      showMessage(context, saved.isEmpty ? 'Display name removed.' : 'Display name saved.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => savingShown = false);
    }
  }

  Future<void> _saveName() async {
    if (savingName || !_nameChanged) return;
    setState(() => savingName = true);
    try {
      final text = name.text, typedTag = tag.text;
      final number = typedTag.trim();
      await state.setName(text, tag: number.isEmpty || number == _tagOf(state.user?.username ?? '') ? null : number);
      if (!mounted) return;
      // (what's typed since stays)
      if (name.text == text) name.text = state.user?.handle ?? text;
      if (tag.text == typedTag) tag.text = _tagOf(state.user?.username ?? '');
      showMessage(context, 'Username saved: ${state.user?.username}');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => savingName = false);
    }
  }

  Widget _saveButton(bool saving, bool changed, VoidCallback save) => FilledButton(
    onPressed: saving || !changed ? null : save,
    child: saving
        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : const Text('Save'),
  );

  @override
  Widget build(BuildContext context) {
    final user = AppScope.of(context).user;
    if (user != null && user.displayName != _shownFrom) {
      if (shown.text.trim() == (_shownFrom ?? '')) shown.text = user.displayName ?? '';
      _shownFrom = user.displayName;
    }
    final display = TextField(
      controller: shown,
      maxLength: 32,
      decoration: InputDecoration(
        labelText: 'Display name',
        hintText: user?.handle,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        counterText: '',
      ),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _saveShown(),
    );
    final username = TextField(
      controller: name,
      autocorrect: false,
      maxLength: 24,
      decoration: const InputDecoration(labelText: 'Username', counterText: ''),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _saveName(),
    );
    final number = TextField(
      controller: tag,
      keyboardType: TextInputType.number,
      maxLength: 4,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: const InputDecoration(labelText: 'Number', prefixText: '#', counterText: ''),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _saveName(),
    );
    return LayoutBuilder(builder: (context, space) {
      final unit = MediaQuery.textScalerOf(context).scale(16);
      final saveShown = _saveButton(savingShown, _shownChanged, _saveShown);
      final saveName = _saveButton(savingName, _nameChanged, _saveName);
      Widget fieldAndSave(Widget field, Widget button) {
        if (space.maxWidth < 16 * unit) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [field, const SizedBox(height: 6), button],
          );
        }
        return Row(children: [Expanded(child: field), const SizedBox(width: 10), button]);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        fieldAndSave(display, saveShown),
        const SizedBox(height: 6),
        const Text(
          'What everyone sees in chats and lists. Spaces, capitals and emoji are fine. Leave it empty to show your '
          'username instead.',
          style: TextStyle(color: mutedText, fontSize: 12),
        ),
        const SizedBox(height: 18),
        if (space.maxWidth < 25 * unit) ...[
          username,
          const SizedBox(height: 10),
          fieldAndSave(number, saveName),
        ] else
          Row(children: [
            Expanded(child: username),
            const SizedBox(width: 10),
            SizedBox(width: 7 * unit, child: number),
            const SizedBox(width: 10),
            saveName,
          ]),
        const SizedBox(height: 6),
        const Text(
          'Your ID: what friends add you with and what @mentions use. Letters, numbers, dots and underscores; pick any '
          'free 4 numbers after the #.',
          style: TextStyle(color: mutedText, fontSize: 12),
        ),
      ],
    );
    });
  }
}

const _label = TextStyle(color: mutedText, fontWeight: FontWeight.w700, fontSize: 12, letterSpacing: .8);

const _fontFiles = files.XTypeGroup(
  label: 'Fonts',
  extensions: ['ttf', 'otf'],
  mimeTypes: ['font/ttf', 'font/otf', 'font/sfnt', 'application/x-font-ttf', 'application/x-font-otf'],
  uniformTypeIdentifiers: ['public.truetype-ttf-font', 'public.opentype-font', 'public.font'],
);

/// The font the whole app is in, on this device: Inter, the system's, one installed on this computer, or your own file.
class _AppFontSettings extends StatefulWidget {
  const _AppFontSettings();

  @override
  State<_AppFontSettings> createState() => _AppFontSettingsState();
}

class _AppFontSettingsState extends State<_AppFontSettings> {
  final look = Appearance.instance;
  late final installed = TextEditingController(text: look.appFontName);
  final installedFocus = FocusNode();
  late String choice = look.appFont; // what the dropdown shows: may be one still waiting for a name or a file
  late String _inUse = look.appFont;
  bool picking = false;
  // The fonts on this computer, to fill a name in as it's typed (empty where they can't be listed: any name is tried).
  List<String> fonts = const [];
  bool _picked = false; // Enter picked a font from the list

  @override
  void initState() {
    super.initState();
    look.addListener(_lookChanged);
    if (canUseInstalledFonts) {
      unawaited(
        Desktop.installedFonts().then((found) {
          if (mounted && found.isNotEmpty) setState(() => fonts = found);
        }),
      );
    }
  }

  // "Reset appearance", under this: the dropdown goes back with the font.
  void _lookChanged() {
    if (look.appFont == _inUse) return;
    setState(() => choice = _inUse = look.appFont);
  }

  @override
  void dispose() {
    look.removeListener(_lookChanged);
    installed.dispose();
    installedFocus.dispose();
    super.dispose();
  }

  void _choose(String? id) {
    if (id == null) return;
    setState(() => choice = id);
    switch (id) {
      case 'installed':
        if (look.appFontName.isNotEmpty) look.setAppFont(id);
      case 'file':
        if (look.ownFontName.isNotEmpty) {
          look.setAppFont(id);
        } else {
          unawaited(_pickFile());
        }
      default:
        look.setAppFont(id);
    }
  }

  Future<void> _pickFile() async {
    if (picking) return;
    setState(() => picking = true);
    try {
      final file = await files.openFile(acceptedTypeGroups: const [_fontFiles]);
      if (file == null || !mounted) return;
      if (await file.length() > maxOwnFontBytes) {
        if (mounted) showError(context, 'That file is too big. Fonts can be up to ${maxOwnFontBytes >> 20} MB.');
        return;
      }
      final problem = await look.setOwnFont(await file.readAsBytes(), file.name);
      if (!mounted) return;
      if (problem != null) {
        showError(context, problem);
      } else {
        showMessage(context, 'The app is now in ${file.name}.');
      }
    } catch (e) {
      if (mounted) showError(context, 'Couldn’t open the font: $e');
    } finally {
      if (mounted) {
        setState(() {
          picking = false;
          choice = look.appFont == 'file' || look.ownFontName.isNotEmpty ? choice : look.appFont;
        });
      }
    }
  }

  /// The app in the font that's typed: where this computer's fonts are known, the one it most likely means.
  void _useInstalled() {
    final name = installed.text.trim();
    if (name.isEmpty) return;
    if (fonts.isEmpty) {
      look.setInstalledFont(name);
      showMessage(context, 'The app is now in $name. If nothing changed, that font isn’t on this computer under that name.');
      return;
    }
    final likely = likelyFonts(name, fonts, limit: 1);
    if (likely.isEmpty) {
      showError(context, 'There’s no font called “$name” on this computer.');
    } else {
      _useFont(likely.first);
    }
  }

  void _useFont(String font) {
    _picked = true;
    if (installed.text != font) installed.text = font;
    installedFocus.unfocus(); // done typing: the list closes
    look.setInstalledFont(font);
    showMessage(context, 'The app is now in $font.');
  }

  /// What's typed of the name: without the rest that was filled in for it (which is selected, up to the end).
  static String _typed(TextEditingValue value) {
    final selection = value.selection;
    return selection.isValid && !selection.isCollapsed && selection.end == value.text.length
        ? value.text.substring(0, selection.start)
        : value.text;
  }

  Widget _installedField() => RawAutocomplete<String>(
    textEditingController: installed,
    focusNode: installedFocus,
    optionsBuilder: (value) => likelyFonts(_typed(value), fonts),
    onSelected: _useFont,
    fieldViewBuilder: (context, controller, focus, onSubmitted) => TextField(
      controller: controller,
      focusNode: focus,
      autocorrect: false,
      enableSuggestions: false,
      inputFormatters: [_FontNameFill(() => fonts)],
      decoration: const InputDecoration(labelText: 'Font name', hintText: 'Segoe UI'),
      onSubmitted: (_) {
        // Enter takes the font that's lit in the list; without a list, what's typed.
        _picked = false;
        onSubmitted();
        if (!_picked) _useInstalled();
      },
    ),
    optionsViewBuilder: (context, onSelected, options) => Align(
      alignment: Alignment.topLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Material(
          color: dialogColor.withValues(alpha: 1),
          elevation: 6,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: lineColor),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 4),
              shrinkWrap: true,
              itemCount: options.length,
              itemBuilder: (context, index) {
                final font = options.elementAt(index);
                final lit = AutocompleteHighlightedOption.of(context) == index;
                return InkWell(
                  onTap: () => onSelected(font),
                  child: Container(
                    color: lit ? Colors.white.withValues(alpha: .08) : null,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        Expanded(child: Text(font, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        const SizedBox(width: 12),
                        // A taste of it, in the font itself.
                        Text(
                          'Abc 123',
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: font,
                            fontFamilyFallback: const ['Inter'],
                            color: mutedText,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final choices = appFontChoices;
    if (!choices.any((c) => c.$1 == choice)) choice = 'inter';
    final about = choices.firstWhere((c) => c.$1 == choice).$3;
    return ListenableBuilder(
      listenable: look,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(builder: (context, space) {
              final stacked = space.maxWidth < 23 * MediaQuery.textScalerOf(context).scale(16);
              final selector = DropdownBox<String>(
                value: choice,
                isExpanded: stacked,
                items: [for (final (id, name, _) in choices) DropdownMenuItem(value: id, child: Text(name))],
                onChanged: _choose,
              );
              if (stacked) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [const Text('App font'), const SizedBox(height: 8), selector],
                );
              }
              return Row(children: [const Expanded(child: Text('App font')), selector]);
            }),
            const SizedBox(height: 4),
            Text(about, style: const TextStyle(color: mutedText, fontSize: 12)),
            if (choice == 'installed') ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: _installedField()),
                  const SizedBox(width: 10),
                  FilledButton(onPressed: _useInstalled, child: const Text('Use')),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                fonts.isEmpty
                    ? 'Its name as your computer lists it (on Windows: Settings → Personalization → Fonts).'
                    : 'Start typing: the closest font on this computer is filled in, with more below.',
                style: const TextStyle(color: mutedText, fontSize: 12),
              ),
            ],
            if (choice == 'file') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    look.ownFontName.isEmpty ? 'No file picked yet.' : look.ownFontName,
                    style: TextStyle(color: look.ownFontName.isEmpty ? mutedText : null),
                  ),
                  OutlinedButton.icon(
                    onPressed: picking ? null : _pickFile,
                    icon: const Icon(Icons.upload_file, size: 18),
                    label: Text(look.ownFontName.isEmpty ? 'Pick a file' : 'Another file'),
                  ),
                ],
              ),
            ],
            if (look.appFont != 'inter') ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => _choose('inter'), child: const Text('Back to Inter')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Fills in the rest of a font's name while it's typed, as a browser does an address: "seg" becomes "Segoe UI" with
/// "oe UI" selected, so typing on replaces it and Backspace takes it away again.
class _FontNameFill extends TextInputFormatter {
  _FontNameFill(this.fonts);
  final List<String> Function() fonts;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = newValue.text;
    final atEnd = newValue.selection.isCollapsed && newValue.selection.end == text.length;
    // Only while typing on at the end: not when deleting (the fill would come straight back), nor mid-word, nor
    // while a keyboard is still composing a letter.
    if (!atEnd || newValue.composing.isValid || text.length <= _AppFontSettingsState._typed(oldValue).length) {
      return newValue;
    }
    final font = fontStartingWith(text, fonts());
    if (font == null) return newValue;
    return TextEditingValue(
      text: font,
      selection: TextSelection(baseOffset: font.length, extentOffset: text.length),
    );
  }
}

/// The font your name shows in for everyone (chats, member lists, your profile card): the app's own or one of
/// font_choices.dart's nameFonts. Saved as soon as one is picked.
class _NameFontPicker extends StatefulWidget {
  const _NameFontPicker();

  @override
  State<_NameFontPicker> createState() => _NameFontPickerState();
}

class _NameFontPickerState extends State<_NameFontPicker> {
  String? saving; // the font being saved ('' for none)

  Future<void> _pick(AppState state, String? font) async {
    if (saving != null) return;
    setState(() => saving = font ?? '');
    try {
      await state.setNameFont(font);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final user = state.user;
    if (user == null) return const SizedBox.shrink();
    final current = nameFontById(nameFontOf(user.username))?.id ?? '';
    const size = TextStyle(fontSize: 15);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('NAME FONT', style: _label),
        const SizedBox(height: 8),
        // One closed list (each font written in itself); the preview below shows your name in the one picked.
        InputDecorator(
          decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 4)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              isExpanded: true,
              borderRadius: BorderRadius.circular(10),
              dropdownColor: dialogColor.withValues(alpha: 1),
              menuMaxHeight: 380,
              value: current,
              items: [
                const DropdownMenuItem(value: '', child: Text('Default', style: size)),
                for (final font in nameFonts)
                  DropdownMenuItem(
                    value: font.id,
                    child: Text(font.label, overflow: TextOverflow.ellipsis, style: nameFontStyle(font.id, size)),
                  ),
              ],
              onChanged: saving != null
                  ? null
                  : (choice) {
                      if (choice != null && choice != current) _pick(state, choice.isEmpty ? null : choice);
                    },
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Everyone sees your name in this font: in chats, member lists and on your profile card.',
          style: TextStyle(color: mutedText, fontSize: 12),
        ),
      ],
    );
  }
}

/// A banner colour to pick: a round swatch, ringed when it's the one chosen.
/// Your saved looks: each a small card (banner with the picture on it); tap one to switch to it.
class _SavedLooks extends StatefulWidget {
  const _SavedLooks({required this.bannerColor, required this.canSave, required this.busy, required this.onUsed});

  /// Shown on a look saved without a banner picture (your banner colour).
  final Color bannerColor;

  /// Whether you have a picture or banner to save now.
  final bool canSave;

  /// While a picture or banner is going up: saving then could keep the old one.
  final bool busy;
  final ValueChanged<ProfileLook> onUsed;

  @override
  State<_SavedLooks> createState() => _SavedLooksState();
}

class _SavedLooksState extends State<_SavedLooks> {
  List<ProfileSave>? saves;
  int max = 12;
  int? cycle; // minutes between switching by itself; null: off
  int? _savedCycle; // ...as the server has it
  int _cycleTaps = 0;
  String? error;
  String? working; // the save being used or deleted; '+' while saving a new one
  final pictures = <String, Uint8List?>{}; // '<id>/avatar', '<id>/banner'

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (saves == null && error == null) _load();
  }

  Future<void> _load() async {
    final api = AppScope.of(context).api;
    setState(() => error = null);
    try {
      final (list, most, every) = await api.profileSaves();
      if (!mounted) return;
      setState(() {
        saves = list;
        max = most;
        cycle = _savedCycle = every;
      });
      for (final save in list) {
        _fetch(save);
      }
    } catch (e) {
      if (mounted) setState(() => error = e is ApiException ? e.message : 'Couldn’t load your saved looks.');
    }
  }

  void _fetch(ProfileSave save) {
    final api = AppScope.of(context).api;
    for (final (part, has) in [('avatar', save.avatar), ('banner', save.banner)]) {
      final key = '${save.id}/$part';
      if (!has || pictures.containsKey(key)) continue;
      pictures[key] = null;
      api
          .profileSavePicture(save.id, part)
          .then(
            (bytes) {
              if (mounted) setState(() => pictures[key] = bytes);
            },
            onError: (Object _) {
              pictures.remove(key);
            },
          );
    }
  }

  Future<void> _save() async {
    final api = AppScope.of(context).api;
    setState(() => working = '+');
    try {
      final save = await api.addProfileSave();
      if (!mounted) return;
      setState(() => saves = [save, ...?saves]);
      _fetch(save);
      showMessage(context, 'Look saved.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => working = null);
    }
  }

  Future<void> _use(ProfileSave save) async {
    final state = AppScope.of(context);
    setState(() => working = save.id);
    try {
      final now = await state.useProfileSave(
        save.id,
        avatar:
            pictures['${save.id}/avatar'] ??
            (save.avatar ? await state.api.profileSavePicture(save.id, 'avatar') : null),
        banner: pictures['${save.id}/banner'],
      );
      widget.onUsed(now);
      if (mounted) showMessage(context, 'Switched to that look.');
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => working = null);
    }
  }

  /// How often the looks can switch by themselves (minutes, and what the menu says).
  static const _cycleChoices = [
    (15, 'Every 15 minutes'),
    (30, 'Every 30 minutes'),
    (60, 'Every hour'),
    (180, 'Every 3 hours'),
    (360, 'Every 6 hours'),
    (720, 'Every 12 hours'),
    (1440, 'Every day'),
    (4320, 'Every 3 days'),
    (10080, 'Every week'),
  ];

  String _cycleLabel(int minutes) {
    for (final (m, label) in _cycleChoices) {
      if (m == minutes) return label;
    }
    return minutes % 1440 == 0
        ? 'Every ${minutes ~/ 1440} days'
        : minutes % 60 == 0
        ? 'Every ${minutes ~/ 60} hours'
        : 'Every $minutes minutes';
  }

  Future<void> _setCycle(int? minutes) async {
    if (minutes == cycle) return;
    final tap = ++_cycleTaps;
    setState(() => cycle = minutes);
    try {
      await AppScope.of(context).api.setLookCycle(minutes);
      _savedCycle = minutes;
      if (mounted && tap == _cycleTaps) {
        showMessage(
          context,
          minutes == null ? 'Your look stays as it is.' : 'Your look will switch ${_cycleLabel(minutes).toLowerCase()}.',
        );
      }
    } catch (e) {
      if (mounted && tap == _cycleTaps) {
        setState(() => cycle = _savedCycle);
        showError(context, e);
      }
    }
  }

  /// Off or how often the looks switch by themselves (only with two or more of them, unless it's already on).
  Widget _cyclePicker(int count) {
    final cycle = this.cycle;
    return LayoutBuilder(builder: (context, space) {
      final stacked = space.maxWidth < 26 * MediaQuery.textScalerOf(context).scale(16);
      final picker = DropdownButton<int>(
          isExpanded: stacked,
          itemHeight: null,
          value: cycle ?? 0,
          isDense: !stacked,
          underline: const SizedBox.shrink(),
          borderRadius: BorderRadius.circular(10),
          onChanged: count < 2 && cycle == null ? null : (v) => _setCycle(v == 0 ? null : v),
          items: [
            const DropdownMenuItem(value: 0, child: Text('Off')),
            for (final (m, label) in _cycleChoices) DropdownMenuItem(value: m, child: Text(label)),
            if (cycle != null && !_cycleChoices.any((c) => c.$1 == cycle))
              DropdownMenuItem(value: cycle, child: Text(_cycleLabel(cycle))),
          ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Icon(Icons.autorenew, size: 18, color: mutedText),
            const SizedBox(width: 8),
            const Expanded(child: Text('Switch looks automatically', style: TextStyle(fontSize: 14))),
            if (!stacked) ...[const SizedBox(width: 12), picker],
          ]),
          if (stacked) picker,
        ],
      );
    });
  }

  Future<void> _delete(ProfileSave save) async {
    final api = AppScope.of(context).api;
    if (!await confirm(
      context,
      title: 'Delete this saved look?',
      message: 'Your profile stays as it is now.',
      action: 'Delete',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => working = save.id);
    try {
      await api.deleteProfileSave(save.id);
      if (mounted) {
        setState(() => saves = [for (final s in saves ?? const <ProfileSave>[]) if (s.id != save.id) s]);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => working = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = AppScope.of(context).user?.username ?? '';
    final saves = this.saves;
    if (error != null) {
      return Row(
        children: [
          Expanded(
            child: Text(error!, style: const TextStyle(color: danger)),
          ),
          TextButton(onPressed: _load, child: const Text('Try again')),
        ],
      );
    }
    if (saves == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final full = saves.length >= max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (saves.isNotEmpty) ...[
          Wrap(spacing: 10, runSpacing: 10, children: [for (final save in saves) _tile(save, name)]),
          const SizedBox(height: 10),
        ],
        Tooltip(
          message: full ? 'You can keep up to $max. Delete one first.' : '',
          child: OutlinedButton.icon(
            onPressed: widget.canSave && !widget.busy && !full && working == null ? _save : null,
            icon: working == '+'
                ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.bookmark_add_outlined, size: 18),
            label: const Text('Save current look'),
          ),
        ),
        const SizedBox(height: 12),
        Tooltip(
          message: saves.length < 2 && cycle == null ? 'Save at least two looks first.' : '',
          child: _cyclePicker(saves.length),
        ),
        if (cycle != null && saves.length < 2)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Nothing switches until you have two or more saved looks.',
              style: TextStyle(color: mutedText, fontSize: 12),
            ),
          ),
      ],
    );
  }

  Widget _tile(ProfileSave save, String name) {
    const width = 132.0;
    const bannerHeight = width / bannerAspect;
    final avatar = pictures['${save.id}/avatar'];
    final banner = pictures['${save.id}/banner'];
    final busy = working == save.id;
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.white.withValues(alpha: 0.04),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Colors.white10),
        ),
        child: InkWell(
          onTap: working == null ? () => _use(save) : null,
          child: Tooltip(
            message: 'Use this look',
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: bannerHeight,
                      child: banner != null
                          ? Image(image: bannerPicture(context, banner, width), fit: BoxFit.cover, gaplessPlayback: true)
                          : ColoredBox(color: save.banner ? Colors.white10 : widget.bannerColor),
                    ),
                    const SizedBox(height: 30),
                  ],
                ),
                Positioned(
                  left: 8,
                  top: bannerHeight - 22,
                  child: CircleAvatar(
                    radius: 24,
                    backgroundColor: Colors.black54,
                    child: ClipOval(
                      child: SizedBox.square(
                        dimension: 44,
                        child: avatar != null
                            ? Image(image: smallPicture(context, avatar, 44), fit: BoxFit.cover, gaplessPlayback: true)
                            : save.avatar
                            ? const ColoredBox(color: Colors.white10)
                            : ColoredBox(
                                color: Avatar.colorFor(name),
                                child: Center(
                                  child: Text(
                                    shownName(name).characters.firstOrNull?.toUpperCase() ?? '',
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
                if (save.cardStyle case final id?)
                  Positioned(
                    right: 38,
                    bottom: 7,
                    child: _StyleDot(style: cardStyleOf(id == 'plain' ? null : id), banner: widget.bannerColor),
                  ),
                Positioned(
                  right: 2,
                  bottom: 0,
                  child: IconButton(
                    tooltip: 'Delete',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: working == null ? () => _delete(save) : null,
                    icon: const Icon(Icons.delete_outline, color: mutedText),
                  ),
                ),
                if (busy)
                  const Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black38,
                      child: Center(
                        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A saved look's card style on its tile: a small round sample of its colours (its frame's, else its background's),
/// named when you point at it.
class _StyleDot extends StatelessWidget {
  const _StyleDot({required this.style, required this.banner});
  final CardStyle style;
  final Color banner;

  @override
  Widget build(BuildContext context) {
    final colors =
        style.frame ?? style.colors ?? (style.fromBanner ? [banner, banner] : const [Colors.white24, Colors.white24]);
    return Tooltip(
      message: 'Card style: ${style.name}',
      child: Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white38),
          gradient: SweepGradient(colors: colors.length == 1 ? [colors.first, colors.first] : colors),
        ),
      ),
    );
  }
}

class _BannerSwatch extends StatelessWidget {
  const _BannerSwatch({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
    this.auto = false,
  });
  final Color color;
  final String label;
  final bool selected;
  final bool auto; // the colour from your name, marked so it reads as "automatic"
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: selected ? Colors.white : Colors.transparent, width: 2),
          ),
          child: Container(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: selected
                ? Icon(Icons.check, size: 16, color: color.computeLuminance() > .35 ? Colors.black87 : Colors.white)
                : auto
                ? const Icon(Icons.auto_awesome, size: 14, color: Colors.white70)
                : null,
          ),
        ),
      ),
    ),
  );
}

/// Everything about the snow but turning it on, folded away under one row (Settings → Appearance): its quality, how
/// it falls, and whether it piles up.
class _SnowSettings extends StatelessWidget {
  const _SnowSettings();

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: Appearance.instance, builder: _build);

  Widget _build(BuildContext context, Widget? _) {
    final look = Appearance.instance;
    final quality = Appearance.snowQualities.firstWhere((q) => q.$1 == look.snowQuality);
    return ExpansionTile(
      leading: const Icon(Icons.tune),
      title: const Text('Snow settings'),
      subtitle: Text('Quality: ${quality.$2}'),
      shape: const Border(),
      collapsedShape: const Border(),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        ListTile(
          leading: const Icon(Icons.speed_outlined),
          title: const Text('Quality'),
          subtitle: Text(quality.$3),
          trailing: DropdownButton<String>(
            borderRadius: BorderRadius.circular(10),
            dropdownColor: dialogColor.withValues(alpha: 1),
            value: look.snowQuality,
            underline: const SizedBox.shrink(),
            items: [
              for (final (id, name, _) in Appearance.snowQualities) DropdownMenuItem(value: id, child: Text(name)),
            ],
            onChanged: (choice) {
              if (choice != null) look.setSnowQuality(choice);
            },
          ),
        ),
        _SnowSlider(
          icon: Icons.south,
          title: 'How fast it falls',
          low: 'Slow',
          high: 'Fast',
          value: look.snowSpeed,
          onChanged: look.setSnowSpeed,
        ),
        _SnowSlider(
          icon: Icons.grain,
          title: 'How much falls',
          low: 'A little',
          high: 'A lot',
          value: look.snowAmount,
          onChanged: look.setSnowAmount,
        ),
        _SnowSlider(
          icon: Icons.ac_unit,
          title: 'Flake size',
          low: 'Small',
          high: 'Big',
          value: look.snowSize,
          onChanged: look.setSnowSize,
        ),
        AppSwitchTile(
          value: look.snowPile,
          onChanged: look.setSnowPile,
          secondary: const Icon(Icons.landscape_outlined),
          title: const Text('Snow piles up'),
          subtitle: Text(
            look.snowQuality == 'low'
                ? 'A thin layer of snow builds up along the bottom (on the bars too at Medium and High). It never gets in '
                      'the way of clicks.'
                : 'A thin layer of snow builds up along the bottom and on top of the bars, the message box and server '
                      'pictures. It never gets in the way of clicks.',
          ),
        ),
        if (look.snowPile)
          AppSwitchTile(
            value: look.snowSweep,
            onChanged: look.setSnowSweep,
            secondary: const Icon(Icons.mouse_outlined),
            title: const Text('Brush snow away'),
            subtitle: const Text('Move the mouse (or drag a finger) over the piled-up snow to clear it.'),
          ),
        AppSwitchTile(
          value: look.snowPauseSharing,
          onChanged: look.setSnowPauseSharing,
          secondary: const Icon(Icons.screen_share_outlined),
          title: const Text('Stop while sharing my screen'),
          subtitle: const Text('Leaves the graphics card to your stream, so it stays smooth.'),
        ),
      ],
    );
  }
}

/// One of the snow's sliders (Settings → Appearance): from a quarter of the usual to three times it, 100% the usual.
class _SnowSlider extends StatelessWidget {
  const _SnowSlider({
    required this.icon,
    required this.title,
    required this.low,
    required this.high,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String title, low, high;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 22),
            const SizedBox(width: 16),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16))),
            Text('${(value * 100).round()}%', style: const TextStyle(color: mutedText)),
          ],
        ),
        Row(
          children: [
            const SizedBox(width: 38),
            Text(low, style: const TextStyle(fontSize: 12, color: mutedText)),
            Expanded(
              child: Slider(
                value: value,
                min: Appearance.snowRange.min,
                max: Appearance.snowRange.max,
                divisions: 11,
                label: '${(value * 100).round()}%',
                onChanged: onChanged,
              ),
            ),
            Text(high, style: const TextStyle(fontSize: 12, color: mutedText)),
          ],
        ),
      ],
    ),
  );
}

/// iPhone: Apple's Voice Isolation (iOS's Mic Mode), which only the person can turn on, in iOS's own panel. It works
/// in calls without headphones (call mode, Apple's call processing), and iOS remembers it for the app.
class _IphoneMicModeTile extends StatefulWidget {
  const _IphoneMicModeTile();

  @override
  State<_IphoneMicModeTile> createState() => _IphoneMicModeTileState();
}

class _IphoneMicModeTileState extends State<_IphoneMicModeTile> with WidgetsBindingObserver {
  ({String preferred, String active})? _modes;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from iOS's panel: show the mode chosen there.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final modes = await iphoneMicModes();
    if (!mounted) return;
    setState(() {
      _modes = modes;
      _checked = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checked && _modes == null) return const SizedBox.shrink(); // before iOS 15
    final mode = switch (_modes?.preferred) {
      'voiceIsolation' => context.l10n.on,
      'wideSpectrum' => context.l10n.wideSpectrum,
      _ => context.l10n.offStandard,
    };
    return ListTile(
      leading: const Icon(Icons.record_voice_over_outlined),
      title: Text(context.l10n.voiceIsolation(mode)),
      subtitle: Text(context.l10n.isolationHint),
      isThreeLine: true,
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await showIphoneMicModes();
        await Future<void>.delayed(const Duration(seconds: 1));
        await _load();
      },
    );
  }
}

/// The apps' choice of noise removal (ios/Runner/MicCleanup.m, native/mic_cleanup.h): Standard (DeepFilterNet's
/// low-latency model, then RNNoise: engine 2, called Test before), Lighter (DeepFilterNet 3: engine 0, the standard
/// one before) or Speed (RNNoise). Windows and Android download DeepFilterNet's model the first time
/// (noise_models.dart).
class _NoiseRemovalChoice extends StatelessWidget {
  const _NoiseRemovalChoice(this.state, this.processing);

  final AppState state;
  final MicProcessing processing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 16),
      Text(context.l10n.noiseRemoval, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(switch (processing.noiseEngine) {
        1 when isIOS => context.l10n.fastIos,
        1 => context.l10n.fastHint,
        2 => isIOS
            ? context.l10n.standardIos
            : context.l10n.standardHint,
        _ => isIOS
            ? context.l10n.lighterIos
            : context.l10n.lighterHint,
      }),
      const SizedBox(height: 10),
      MicChoice<int>(
        labels: {2: context.l10n.standard, 0: context.l10n.lighter, 1: context.l10n.speed},
        value: processing.noiseEngine,
        onChanged: (v) => state.setMicProcessing(processing.copyWith(noiseEngine: v)),
      ),
      if (processing.noiseEngine != 1) ...[
        const SizedBox(height: 8),
        Text(isPhone
            ? context.l10n.fallbackPhone
            : context.l10n.fallbackDesktop),
      ],
    ],
  );
}

/// A program's icon (activity.dart), or a plain one while it loads or when it has none.
class _AppIcon extends StatelessWidget {
  const _AppIcon(this.path);
  final String path;

  static final _loading = <String, Future<Uint8List?>>{};

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 32,
    height: 32,
    child: FutureBuilder<Uint8List?>(
      future: _loading[path] ??= appIconPng(path),
      builder: (context, got) => got.data == null
          ? const Icon(Icons.apps_rounded)
          : Image.memory(got.data!, filterQuality: FilterQuality.medium, gaplessPlayback: true),
    ),
  );
}

/// Asks for the text to show for an app (starting as [text]); null if cancelled or left empty.
/// Privacy & Security → Activity: whether others see "Streaming now" on your profile card while you share your screen.
Widget _streamingSwitch(AppState state) => AppSwitchTile(
  value: state.shareStreaming,
  onChanged: state.setShareStreaming,
  secondary: const Icon(Icons.live_tv_outlined),
  title: const Text('Show when you’re streaming'),
  subtitle: const Text(
    'Shows “Streaming now” on your profile card while you share your screen, with a Watch button. Only people who '
    'can get into that channel or call see it.',
  ),
);

/// Privacy & Security → Activity: your Twitch and YouTube channels. While one is live, everyone who sees you sees "Live
/// on Twitch" (or YouTube) on your profile card, with a button to watch; with the switch under them on, the channels
/// are on your card all the time too.
class _LiveChannels extends StatefulWidget {
  const _LiveChannels(this.api);
  final Api api;

  @override
  State<_LiveChannels> createState() => _LiveChannelsState();
}

class _LiveChannelsState extends State<_LiveChannels> {
  MyChannels? channels; // null: not loaded (yet)
  String? saving; // 'twitch', 'youtube' or 'show' while it's being saved

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.api.myChannels().then((loaded) {
        if (mounted) setState(() => channels = loaded);
      }, onError: (Object _) {}), // a server from before this: the rows stay as "not linked"
    );
  }

  Future<void> _edit(String site) async {
    // Both are saved together: not knowing the other one (they couldn't be loaded) would unlink it.
    if (channels == null) {
      setState(() => saving = site);
      try {
        final loaded = await widget.api.myChannels();
        if (mounted) setState(() => channels = loaded);
      } catch (e) {
        if (mounted) showError(context, e);
        return;
      } finally {
        if (mounted) setState(() => saving = null);
      }
      if (!mounted) return;
    }
    final now = channels;
    final current = site == 'twitch' ? now?.twitch : now?.youtube;
    final typed = await _askChannel(context, site, current ?? '');
    if (typed == null || !mounted) return;
    setState(() => saving = site);
    try {
      final saved = await widget.api.setMyChannels(
        twitch: site == 'twitch' ? typed : now?.twitch,
        youtube: site == 'youtube' ? typed : now?.youtube,
      );
      if (mounted) setState(() => channels = saved);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => saving = null);
    }
  }

  /// Whether the channels are on your profile card all the time.
  Future<void> _show(bool show) async {
    final now = channels;
    if (now == null) return;
    setState(() => saving = 'show');
    try {
      final saved = await widget.api.setMyChannels(twitch: now.twitch, youtube: now.youtube, show: show);
      if (mounted) setState(() => channels = saved);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => saving = null);
    }
  }

  Widget _row(String site, String name, IconData icon, String? channel) {
    final live = channels?.live.any((l) => l.on == site) ?? false;
    return ListTile(
      leading: Icon(icon),
      title: Text('$name channel'),
      subtitle: Text(
        channel == null
            ? 'Not linked. Link it to show “Live on $name” on your profile card while you stream there.'
            : live
            ? '$channel · live now'
            : channel,
      ),
      trailing: saving == site
          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.edit_outlined),
      onTap: saving != null ? null : () => _edit(site),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _row('twitch', 'Twitch', Icons.live_tv_outlined, channels?.twitch),
      _row('youtube', 'YouTube', Icons.smart_display_outlined, channels?.youtube),
      if (channels case final now? when now.twitch != null || now.youtube != null)
        AppSwitchTile(
          value: now.show,
          onChanged: saving != null ? null : _show,
          secondary: const Icon(Icons.badge_outlined),
          title: const Text('Show them on your profile card'),
          subtitle: const Text(
            'Your linked channels are on your profile card all the time, with a link. Off: they only show while '
            'you’re live.',
          ),
        ),
    ],
  );
}

/// Privacy & Security → Activity: Spotify. What you're playing shows on your profile card and under your name
/// ("Listening to …") while you're online, unless the switch is off: in the Windows app, read from the Spotify app's
/// window (activity.dart), and, where the server has Spotify's keys, from your linked account. Linking opens Spotify's
/// sign-in in the browser; this looks every few seconds (and when the app comes back to the front) until it's done.
class _SpotifyLink extends StatefulWidget {
  const _SpotifyLink(this.api);
  final Api api;

  @override
  State<_SpotifyLink> createState() => _SpotifyLinkState();
}

class _SpotifyLinkState extends State<_SpotifyLink> {
  MySpotify? spotify; // null: not loaded (yet), or a server from before this (then nothing shows)
  bool busy = false;
  Timer? _waiting; // while the browser is out linking it
  DateTime _waitUntil = DateTime(0);
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: () => unawaited(_load()));
    unawaited(_load());
  }

  @override
  void dispose() {
    _waiting?.cancel();
    _back.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final loaded = await widget.api.mySpotify();
      if (!mounted) return;
      setState(() => spotify = loaded);
      if (loaded.linked) _stopWaiting();
    } catch (_) {
      // Offline or a server from before this: left as it was.
    }
  }

  void _stopWaiting() {
    _waiting?.cancel();
    _waiting = null;
  }

  Future<void> _link() async {
    setState(() => busy = true);
    try {
      final url = await widget.api.spotifyLinkUrl();
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!mounted) return;
      // Looked at every few seconds for a few minutes, until Spotify sent the browser back.
      _waitUntil = DateTime.now().add(const Duration(minutes: 5));
      _stopWaiting();
      _waiting = Timer.periodic(const Duration(seconds: 3), (_) {
        if (DateTime.now().isAfter(_waitUntil)) return _stopWaiting();
        unawaited(_load());
      });
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _unlink() async {
    setState(() => busy = true);
    try {
      final saved = await widget.api.unlinkSpotify();
      if (mounted) setState(() => spotify = saved);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _show(bool show) async {
    setState(() => busy = true);
    try {
      final saved = await widget.api.setShowSpotify(show);
      if (mounted) setState(() => spotify = saved);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = spotify;
    // The Windows app reads what the Spotify app plays without any link; elsewhere, only a link can tell.
    final fromApp = Desktop.available;
    if (now == null || (!now.ready && !now.linked && !fromApp)) return const SizedBox.shrink();
    final playing = now.listening;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSwitchTile(
          value: now.show,
          onChanged: busy ? null : _show,
          secondary: const Icon(Icons.headphones_outlined),
          title: const Text('Show what you’re listening to on Spotify'),
          subtitle: Text(
            [
              fromApp
                  ? 'Shows the song playing in the Spotify app on this computer on your profile card and under your '
                        'name, while you’re online.'
                  : 'Shows the song playing on your linked Spotify on your profile card and under your name, while '
                        'you’re online.',
              if (playing != null && now.show) 'Now: ${playing.line.replaceFirst('Listening to ', '')}',
            ].join(' '),
          ),
        ),
        // Linking the account (only where the server has Spotify set up): what plays on your phone shows too.
        if (now.ready || now.linked)
          ListTile(
            leading: const Icon(Icons.link_rounded),
            title: const Text('Spotify account'),
            subtitle: Text(
              now.linked
                  ? (now.name == null ? 'Linked' : 'Linked as ${now.name}')
                  : 'Not linked. Link it to also show what you play on your phone or another device.',
            ),
            trailing: busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : now.linked
                ? TextButton(onPressed: _unlink, child: const Text('Unlink'))
                : FilledButton(onPressed: _link, child: Text(_waiting != null ? 'Link again' : 'Link')),
            onTap: busy || now.linked ? null : _link,
          ),
      ],
    );
  }
}

/// Asks for a Twitch or YouTube channel ([site]): what was typed (empty: unlink it), or null when cancelled.
Future<String?> _askChannel(BuildContext context, String site, String current) {
  final field = TextEditingController(text: current);
  final twitch = site == 'twitch';
  return showAppDialog<String>(
    context: context,
    builder: (context) => DisposeWith([field], child: AlertDialog(
      title: Text(twitch ? 'Your Twitch channel' : 'Your YouTube channel'),
      content: SizedBox(
        width: 380,
        child: TextField(
          controller: field,
          autofocus: true,
          maxLength: 120,
          decoration: InputDecoration(
            labelText: twitch ? 'Channel name or twitch.tv link' : '@handle or youtube.com link',
            helperText: 'Leave it empty to unlink. It can take a couple of minutes to show after you go live.',
            helperMaxLines: 3,
            counterText: '',
          ),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, field.text.trim()), child: const Text('Save')),
      ],
    )),
  );
}

Future<String?> _askActivityText(BuildContext context, String text) async {
  final field = TextEditingController(text: text);
  final chosen = await showAppDialog<String>(
    context: context,
    builder: (context) => DisposeWith([field], child: AlertDialog(
      title: const Text('What should it say?'),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: field,
          autofocus: true,
          maxLength: 64,
          decoration: const InputDecoration(labelText: 'Shown on your profile card'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, field.text), child: const Text('Save')),
      ],
    )),
  );
  final trimmed = chosen?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Windows' own helper programs that own windows but aren't apps anyone would show: left out of the list.
const _windowsHelpers = {
  'applicationframehost.exe',
  'textinputhost.exe',
  'shellexperiencehost.exe',
  'startmenuexperiencehost.exe',
  'searchhost.exe',
  'lockapp.exe',
  'systemsettingsbroker.exe',
};

/// The "Add an app" picker: the apps open now, with a search box; pops the one picked.
class _AppPicker extends StatefulWidget {
  const _AppPicker(this.apps);
  final List<RunningApp> apps;

  @override
  State<_AppPicker> createState() => _AppPickerState();
}

class _AppPickerState extends State<_AppPicker> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final app in widget.apps)
        if (query.isEmpty ||
            appNameOf(app).toLowerCase().contains(query) ||
            app.title.toLowerCase().contains(query) ||
            exeOf(app.path).contains(query))
          app,
    ];
    return Dialog(
      backgroundColor: dialogColor,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Add an app', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        SizedBox(height: 4),
                        Text(
                          'Pick an app that’s open now. It shows on your profile card while it runs.',
                          style: TextStyle(color: mutedText, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (widget.apps.length > 6) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) {
                      if (shown.length == 1) Navigator.pop(context, shown.single);
                    },
                    decoration: InputDecoration(
                      isDense: true,
                      floatingLabelBehavior: FloatingLabelBehavior.never,
                      hintText: 'Search',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      filled: true,
                      fillColor: surfaceColor,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: lineColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: lineColor),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: accent),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Flexible(
                child: shown.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.apps_rounded, size: 32, color: mutedText),
                            const SizedBox(height: 10),
                            Text(
                              widget.apps.isEmpty ? 'No other apps are open.' : 'No open app matches that.',
                              style: const TextStyle(color: mutedText),
                            ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(right: 8),
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, i) => _AppPickerTile(
                          shown[i],
                          onTap: () => Navigator.pop(context, shown[i]),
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

/// One open app in the picker: its icon in a rounded box, its name and window title, and a + on hover.
class _AppPickerTile extends StatefulWidget {
  const _AppPickerTile(this.app, {required this.onTap});
  final RunningApp app;
  final VoidCallback onTap;

  @override
  State<_AppPickerTile> createState() => _AppPickerTileState();
}

class _AppPickerTileState extends State<_AppPickerTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final title = app.title.trim();
    final name = appNameOf(app);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: Motion.time(context, 120),
            curve: Motion.enter,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: _hover ? cardColor : surfaceColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _hover ? accent.withValues(alpha: .5) : lineColor),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .05),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: FittedBox(child: _AppIcon(app.path)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (title.isNotEmpty && title != name) ...[
                        const SizedBox(height: 2),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: mutedText, fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedOpacity(
                  duration: Motion.time(context, 120),
                  curve: Motion.enter,
                  opacity: _hover ? 1 : 0,
                  child: Icon(Icons.add_circle_rounded, color: accent, size: 22),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lists the apps open now to pick one, then asks for its text (its name to start with) and adds it.
Future<void> _addActivityApp(BuildContext context, AppState state) async {
  final running = await Desktop.runningApps();
  // One entry per program, by name; ones already added left out.
  final byExe = <String, RunningApp>{};
  for (final app in running) {
    final exe = exeOf(app.path);
    if (state.activityApps.any((a) => a.exe == exe) || _windowsHelpers.contains(exe)) continue;
    byExe.putIfAbsent(exe, () => app);
  }
  final apps = byExe.values.toList()..sort((a, b) => appNameOf(a).toLowerCase().compareTo(appNameOf(b).toLowerCase()));
  if (!context.mounted) return;
  final picked = await showAppDialog<RunningApp>(context: context, builder: (_) => _AppPicker(apps));
  if (picked == null || !context.mounted) return;
  final label = await _askActivityText(context, appNameOf(picked));
  if (label == null) return;
  await state.setActivityApps([...state.activityApps, ActivityApp(picked.path, label)]);
}
