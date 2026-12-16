// Invite links (…/invite/CODE: join a server) and friend links (…/add/CODE: send that person a friend request).
// Opened on the website, from a chat, or pasted into "Join a server", they ask first: "Join …?" / "Add … as a
// friend?". In a chat they show as a card with the button on it, like Discord.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../incoming_links.dart';
import '../open_in_app.dart';
import '../state.dart';
import '../web_address.dart';
import 'custom_emoji.dart' show ServerAvatar;
import 'home_screen.dart' show openChannel;
import 'server_banner.dart';
import 'theme.dart';
import 'window_active.dart' show SlowClock, whileShown;

/// An invite or friend link, taken apart.
typedef AppLink = ({bool invite, String code});

String _base(Api api) => api.baseUrl.replaceAll(RegExp(r'/+$'), '');

/// The link that invites people to a server.
String inviteLinkOf(Api api, String code) => '${_base(api)}/invite/$code';

/// Your link that lets people send you a friend request.
String friendLinkOf(Api api, String code) => '${_base(api)}/add/$code';

/// The invite or friend link [url] is, or null when it's some other address. Links to this app's own server count,
/// and to destinovacall.com.
AppLink? appLinkOf(String url, Api api) {
  final parts = appLinkParts(url, server: api.baseUrl, webOnly: true);
  return parts == null ? null : (invite: parts.$1 == 'invite', code: parts.$2);
}

/// The invite or friend link the website was opened with (…/invite/CODE or …/add/CODE), or null.
AppLink? startLink() {
  final address = Uri.tryParse(webAddress() ?? '');
  if (address == null || (address.scheme != 'https' && address.scheme != 'http') || address.host.isEmpty) return null;
  return appLinkOf(address.toString(), Api(address.origin));
}

/// An invite or friend link that opened the app from outside it (a link pressed in another app or the browser, see
/// incoming_links.dart), or null. It's for this app's own server: each app only gets its own site's links.
AppLink? incomingAppLink(String address) {
  final parts = appLinkParts(address, server: builtInServer);
  return parts == null ? null : (invite: parts.$1 == 'invite', code: parts.$2);
}

/// The website opened with an invite or friend link on a Windows PC: the address that opens it in the Windows app
/// (destinova://invite/CODE, or destinova-test:// on the test site), or null.
String? appAddressOfStartLink() {
  if (!kIsWeb || defaultTargetPlatform != TargetPlatform.windows) return null;
  final link = startLink();
  if (link == null) return null;
  final host = Uri.tryParse(webAddress() ?? '')?.host ?? '';
  final scheme = host.startsWith('test.') ? 'destinova-test' : 'destinova';
  return '$scheme://${link.invite ? 'invite' : 'add'}/${link.code}';
}

// The Windows app's address for the link the website was opened with, while the bar offering it shows.
final _appAddress = ValueNotifier<String?>(null);

/// The website opened with an invite or friend link on a Windows PC: tries the Windows app at once (the browser asks
/// to open it when it's installed; otherwise nothing happens), and shows a bar to open it in the app or carry on here.
void offerStartLinkInApp() {
  final address = appAddressOfStartLink();
  if (address == null) return;
  _appAddress.value = address;
  openInstalledApp(address);
}

/// "Open this invite in the Destinova app?" along the top of the website, after [offerStartLinkInApp].
class OpenInAppBar extends StatefulWidget {
  const OpenInAppBar({super.key});

  @override
  State<OpenInAppBar> createState() => _OpenInAppBarState();
}

class _OpenInAppBarState extends State<OpenInAppBar> {
  // As the download bar: its buttons can't take focus before it's laid out once (see DownloadBar).
  bool laidOut = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => laidOut = true);
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: _appAddress,
    builder: (context, address, _) {
      if (address == null) return const SizedBox.shrink();
      final narrow = MediaQuery.sizeOf(context).width < 620;
      final invite = address.contains('://invite/');
      return ExcludeFocus(
        excluding: !laidOut,
        child: Material(
          color: cardColor,
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      narrow
                          ? 'Have the app?'
                          : 'Have Destinova for Windows? Open this ${invite ? 'invite' : 'friend link'} in the app.',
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
                    onPressed: () => openInstalledApp(address),
                    child: const Text('Open in app'),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(0, 30),
                    ),
                    onPressed: () => _appAddress.value = null,
                    child: Text(narrow ? 'Not now' : 'Continue in browser'),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The server may have picked a channel for new members. On phones the server list
/// and the channel are separate pages, so return to the list before opening it.
Future<void> joinFromInvite(BuildContext context, AppState state, String code) async {
  final session = state.api.token;
  final navigator = Navigator.of(context);
  final channel = await state.joinGroup(code);
  if (!navigator.mounted || session != state.api.token) return;
  final root = navigator.overlay?.context;
  if (root == null || !root.mounted) return;
  if (MediaQuery.sizeOf(root).width < 820) navigator.popUntil((r) => r.isFirst);
  if (channel != null) openChannel(root, state, channel);
}

// Only one "Join …?" / "Add …?" at a time: pressing again while one is loading or open does nothing.
bool _asking = false;

/// Asks "Join …?" or "Add … as a friend?" for [link], and does it. [known] is what the link leads to when it's
/// already loaded (an InviteInfo, or a (User, String?) for a friend link), so the question shows at once.
Future<void> openAppLink(BuildContext context, AppState state, AppLink link, {Object? known}) async {
  if (_asking) return;
  _asking = true;
  try {
    if (link.invite) {
      final info = known is InviteInfo ? known : await state.api.inviteInfo(link.code);
      if (!context.mounted) return;
      if (info.joined || state.groups.any((g) => g.id == info.groupId)) {
        final navigator = Navigator.of(context);
        final phone = MediaQuery.sizeOf(context).width < 820;
        await state.openGroup(info.groupId);
        if (phone && navigator.mounted && state.group?.id == info.groupId) navigator.popUntil((r) => r.isFirst);
        return;
      }
      final go = await showAppDialog<bool>(context: context, builder: (_) => _AskDialog.invite(info));
      if (go == true && context.mounted) await joinFromInvite(context, state, info.code);
    } else {
      final (user, friend) = known is (User, String?) ? known : await state.api.friendLinkInfo(link.code);
      if (!context.mounted) return;
      if (friend == 'you') {
        showMessage(context, 'That’s your own friend link. Send it to people so they can add you.');
        return;
      }
      if (friend == 'friends') {
        showMessage(context, 'You and ${user.name} are already friends.');
        return;
      }
      if (friend == 'outgoing') {
        showMessage(context, 'You already sent ${user.name} a friend request.');
        return;
      }
      final go = await showAppDialog<bool>(context: context, builder: (_) => _AskDialog.friend(user, friend));
      if (go != true || !context.mounted) return;
      final message = await state.addByFriendLink(link.code);
      if (context.mounted) showMessage(context, message);
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  } finally {
    _asking = false;
  }
}

/// "Join Game night? 5 members" or "Add ana as a friend?", with the server's or person's picture.
class _AskDialog extends StatelessWidget {
  const _AskDialog({required this.picture, required this.title, required this.text, required this.action, this.banner});

  factory _AskDialog.invite(InviteInfo info) => _AskDialog(
    picture: ServerAvatar(info.groupId, info.name, icon: info.icon, size: 72),
    banner: info.banner == null ? null : ServerBanner(groupId: info.groupId, version: info.banner!),
    title: info.name,
    text: 'You’re invited to join · ${info.members} ${info.members == 1 ? 'member' : 'members'}',
    action: 'Join server',
  );

  factory _AskDialog.friend(User user, String? friend) => _AskDialog(
    picture: Avatar(user.username, size: 72),
    title: user.name,
    text: friend == 'incoming'
        ? '${user.name} already sent you a friend request.'
        : '${user.name} invited you to be friends.',
    action: friend == 'incoming' ? 'Accept' : 'Send friend request',
  );

  final Widget picture;
  final String title;
  final String text;
  final String action;

  /// The server's banner: across the top, with its icon half over the bottom edge.
  final Widget? banner;

  @override
  Widget build(BuildContext context) => Dialog(
    clipBehavior: Clip.antiAlias,
    insetPadding: const EdgeInsets.all(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?banner,
          Padding(padding: EdgeInsets.fromLTRB(24, banner == null ? 28 : 0, 24, 20), child: _body(context)),
        ],
      )),
    ),
  );

  Widget _body(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (banner == null)
        picture
      else
        // Half over the banner, on a ring of the dialog's colour.
        Align(
          heightFactor: .5,
          alignment: Alignment.bottomCenter,
          child: DecoratedBox(
            decoration: BoxDecoration(color: dialogColor, shape: BoxShape.circle),
            child: Padding(padding: const EdgeInsets.all(4), child: picture),
          ),
        ),
      const SizedBox(height: 14),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text(text, textAlign: TextAlign.center, style: const TextStyle(color: mutedText)),
      const SizedBox(height: 22),
      SizedBox(
        width: double.infinity,
        child: FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ),
      const SizedBox(height: 6),
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
    ],
  );
}

/// A link shown with a copy button, which says "Copied" for a moment once pressed.
class CopyLinkBox extends StatefulWidget {
  const CopyLinkBox({super.key, required this.link});
  final String link;

  @override
  State<CopyLinkBox> createState() => _CopyLinkBoxState();
}

class _CopyLinkBoxState extends State<CopyLinkBox> {
  bool copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
    decoration: BoxDecoration(color: railColor, borderRadius: BorderRadius.circular(10), border: Border.all(color: lineColor)),
    child: Row(
      children: [
        Expanded(
          child: SelectableText(widget.link, maxLines: 1, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(width: 8),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          onPressed: () {
            unawaited(Clipboard.setData(ClipboardData(text: widget.link)));
            setState(() => copied = true);
            _reset?.cancel();
            _reset = Timer(const Duration(seconds: 2), () {
              if (mounted) setState(() => copied = false);
            });
          },
          icon: MotionIcon(copied ? Icons.check_rounded : Icons.copy, size: 18),
          label: Text(copied ? 'Copied' : 'Copy'),
        ),
      ],
    ),
  );
}

/// An invite or friend link in a chat: the server or person, with a button to join or add them.
class AppLinkCard extends StatefulWidget {
  const AppLinkCard({super.key, required this.state, required this.link, this.bare = false});
  final AppState state;
  final AppLink link;

  /// On its own in a chat (the message is only this link): no bubble around it, so it has its own background.
  final bool bare;

  @override
  State<AppLinkCard> createState() => _AppLinkCardState();
}

enum _LinkError { expired, temporary }

class _AppLinkCardState extends State<AppLinkCard> {
  // Whether an invite was accepted or a request was sent belongs to this signed-in account.
  static final _cache = Expando<Map<String, Future<Object?>>>();
  static const _gone = _LinkError.expired;
  static const _failed = _LinkError.temporary;

  Object? data;
  bool busy = false;
  int _loadId = 0;
  Object? _owner;
  String? _lastKey;
  String get _key => '${widget.state.api.baseUrl}/${widget.link.invite}/${widget.link.code.toUpperCase()}';
  Object get _account => widget.state.user ?? widget.state.api;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(AppLinkCard old) {
    super.didUpdateWidget(old);
    if (_lastKey != _key || !identical(_owner, _account)) {
      data = null;
      busy = false;
      unawaited(_load());
    }
  }

  // Keep showing the previous result on a failed refresh. Only a missing link is expired.
  Future<void> _load({bool fresh = false}) async {
    final load = ++_loadId;
    final key = _lastKey = _key;
    final owner = _owner = _account;
    final seen = _cache[owner] ??= {};
    final cached = seen.remove(key);
    final link = widget.link;
    final api = widget.state.api;
    late final Future<Object?> future;
    future = (fresh ? null : cached) ??
        (link.invite ? api.inviteInfo(link.code) : api.friendLinkInfo(link.code)).then<Object?>((v) => v).catchError((Object e) {
          if (identical(seen[key], future)) seen.remove(key);
          return e is ApiException && e.status == 404 ? _gone : _failed;
        });
    seen[key] = future;
    if (seen.length > 128) seen.remove(seen.keys.first);
    final result = await future;
    if (!mounted || load != _loadId || !identical(owner, _account)) return;
    if (result != _failed || data == null) setState(() => data = result);
  }

  Future<void> _press() async {
    if (busy) return;
    final key = _key;
    final owner = _account;
    setState(() => busy = true);
    try {
      if (data != _failed) await openAppLink(context, widget.state, widget.link, known: data);
      // A joined server may have closed this page. In that case look up the link next time.
      if (mounted && _key == key && identical(owner, _account)) {
        await _load(fresh: true);
      } else {
        _cache[owner]?.remove(key);
      }
    } finally {
      if (mounted && _key == key && identical(owner, _account)) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = this.data;
    final invite = widget.link.invite;
    final card = BoxDecoration(
      color: widget.bare ? surfaceColor : Colors.black.withValues(alpha: .24),
      borderRadius: BorderRadius.circular(12),
      border: widget.bare ? Border.all(color: lineColor) : null,
    );
    if (data == null) {
      // On its own (no bubble around it), it keeps its place while it loads, so the message isn't empty.
      if (!widget.bare) return const SizedBox.shrink();
      return Container(
        width: 400,
        height: 96,
        alignment: Alignment.center,
        decoration: card,
        child: const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.4)),
      );
    }
    final Widget picture;
    final String title;
    Widget subtitle;
    String? action;
    String? done; // shown instead of a button once there's nothing left to do
    Widget? banner;
    var button = const InviteButton();
    TextStyle muted = const TextStyle(color: mutedText, fontSize: 13);
    if (data is InviteInfo) {
      picture = ServerAvatar(data.groupId, data.name, icon: data.icon, size: 52, square: true);
      if (data.banner case final version?) {
        banner = ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ServerBanner(groupId: data.groupId, version: version, height: 110),
        );
      }
      title = data.name;
      // "● 3 Online  ● 6 Members"
      Widget count(Color dot, String words) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Flexible(child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)),
        ],
      );
      subtitle = Wrap(
        spacing: 12,
        runSpacing: 2,
        children: [
          if (data.online case final online?) count(const Color(0xFF3BA55C), '$online Online'),
          count(const Color(0xFF80848E), '${data.members} ${data.members == 1 ? 'Member' : 'Members'}'),
        ],
      );
      action = data.joined ? 'Open' : 'Join';
      button = data.button;
    } else if (data is (User, String?)) {
      final (user, friend) = data;
      picture = Avatar(user.username, size: 48);
      title = user.name;
      subtitle = Text(
        friend == 'you' ? 'Your friend link' : friend == 'incoming' ? 'Sent you a request' : user.username,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: muted,
      );
      switch (friend) {
        case 'you':
          break;
        case 'friends':
          done = 'Friends';
        case 'outgoing':
          done = 'Request sent';
        case 'incoming':
          action = 'Accept';
        default:
          action = 'Add friend';
      }
    } else if (data == _failed) {
      picture = const CircleAvatar(radius: 24, child: Icon(Icons.cloud_off_outlined));
      title = 'Couldn’t load the link';
      subtitle = Text('Check your connection.', style: muted);
      action = 'Retry';
    } else {
      picture = const CircleAvatar(radius: 24, child: Icon(Icons.link_off));
      title = invite ? 'Invite link expired' : 'Friend link expired';
      subtitle = Text('Ask for a new one.', style: muted);
    }
    final Widget? control = action != null
        ? InviteActionButton(style: button, label: action, busy: busy, onPressed: _press)
        : done == null ? null : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF3BA55C)),
              const SizedBox(width: 6),
              Flexible(child: Text(done, style: const TextStyle(fontWeight: FontWeight.w700))),
            ],
          );
    return Padding(
      padding: EdgeInsets.only(top: widget.bare ? 0 : 6),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400),
        padding: const EdgeInsets.all(14),
        decoration: card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              invite ? 'YOU’VE BEEN INVITED TO JOIN A SERVER' : 'FRIEND INVITE',
              style: const TextStyle(fontSize: 11, color: mutedText, fontWeight: FontWeight.w700, letterSpacing: .6),
            ),
            const SizedBox(height: 10),
            if (banner != null) ...[banner, const SizedBox(height: 12)],
            LayoutBuilder(builder: (context, space) {
              final stacked = space.maxWidth < 300 || MediaQuery.textScalerOf(context).scale(14) > 17;
              final details = Row(
                children: [
                  if (space.maxWidth >= MediaQuery.textScalerOf(context).scale(156)) ...[picture, const SizedBox(width: 12)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, maxLines: stacked ? 2 : 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        subtitle,
                      ],
                    ),
                  ),
                  if (!stacked && control != null) ...[const SizedBox(width: 12), control],
                ],
              );
              if (!stacked || control == null) return details;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [details, const SizedBox(height: 12), control],
              );
            }),
          ],
        ),
      ),
    );
  }
}

/// Whether [text] is nothing but one invite or friend link: it then shows as its card alone, without the link or a
/// bubble around it.
bool isLoneAppLink(String text, Api api) {
  final t = text.trim();
  return t.isNotEmpty && !t.contains(RegExp(r'\s')) && appLinkOf(t, api) != null;
}

/// The button on an invite card, as the server's owner styled it (Server settings → Overview → Invite button): its
/// colour and an effect that plays on it.
class InviteActionButton extends StatelessWidget {
  const InviteActionButton({super.key, required this.style, required this.label, this.busy = false, this.onPressed});
  final InviteButton style;
  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  // One slow clock for every invite button, not a frame per screen refresh (see SlowClock).
  static final _clock = SlowClock(const Duration(milliseconds: 2600), effect: true);

  @override
  Widget build(BuildContext context) {
    final effect = style.effect;
    if (effect.isEmpty) return _face(0);
    return RepaintBoundary(
      child: ListenableBuilder(listenable: whileShown(context, _clock), builder: (context, _) => _face(_clock.value)),
    );
  }

  /// The button at [t] (0 to 1) through its effect's loop.
  Widget _face(double t) {
    final base = style.color == null ? accent : Color(0xFF000000 | style.color!);
    final wave = (1 - math.cos(t * 2 * math.pi)) / 2; // 0 → 1 → 0
    final rainbow = style.effect == 'rainbow';
    final fill = rainbow
        ? LinearGradient(colors: [
            for (var i = 0; i < 3; i++) HSVColor.fromAHSV(1, (t * 360 + i * 60) % 360, .55, 1).toColor(),
          ])
        : null;
    final ink = rainbow
        ? Colors.black
        : style.color == null
        ? accentInk
        : (base.computeLuminance() > .45 ? Colors.black : Colors.white);
    Widget button = Container(
      constraints: const BoxConstraints(minWidth: 84, minHeight: 48),
      decoration: BoxDecoration(
        color: rainbow ? null : base.withValues(alpha: onPressed == null ? .6 : 1),
        gradient: fill,
        borderRadius: BorderRadius.circular(10),
        boxShadow: style.effect == 'glow'
            ? [BoxShadow(color: base.withValues(alpha: .35 + .45 * wave), blurRadius: 6 + 12 * wave)]
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // A band of light sweeping across, in the first half of each loop.
          if (style.effect == 'shine' && t < .5)
            Positioned.fill(
              child: FractionalTranslation(
                translation: Offset(-1.2 + t * 4.4, 0),
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(-1, -.4),
                      end: Alignment(1, .4),
                      colors: [Color(0x00FFFFFF), Color(0x88FFFFFF), Color(0x00FFFFFF)],
                      stops: [.3, .5, .7],
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: busy
                ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: ink))
                : Text(label, style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14)),
          ),
        ],
      ),
    );
    if (style.effect == 'pulse') button = Transform.scale(scale: 1 + .06 * wave, child: button);
    return Semantics(
      button: true,
      enabled: !busy && onPressed != null,
      label: busy ? label : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: busy ? null : onPressed,
        child: button,
      ),
    );
  }
}
