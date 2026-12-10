// Invite links (…/invite/CODE: join a server) and friend links (…/add/CODE: send that person a friend request).
// Opened on the website, from a chat, or pasted into "Join a server", they ask first: "Join …?" / "Add … as a
// friend?". In a chat they show as a card with the button on it, like Discord.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../incoming_links.dart';
import '../open_in_app.dart';
import '../state.dart';
import '../web_address.dart';
import 'custom_emoji.dart' show ServerAvatar;
import 'server_banner.dart';
import 'theme.dart';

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
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.pathSegments.length != 2) return null;
  final own = Uri.tryParse(api.baseUrl)?.host;
  final host = uri.host.replaceFirst('www.', '');
  if (host != own && host != 'destinovacall.com') return null;
  final code = uri.pathSegments[1];
  if (!RegExp(r'^[A-Za-z0-9-]{4,40}$').hasMatch(code)) return null;
  return switch (uri.pathSegments[0]) {
    'invite' => (invite: true, code: code),
    'add' => (invite: false, code: code),
    _ => null,
  };
}

/// The invite or friend link the website was opened with (…/invite/CODE or …/add/CODE), or null.
AppLink? startLink() {
  final address = Uri.tryParse(webAddress() ?? '');
  if (address == null || address.pathSegments.length != 2) return null;
  return appLinkOf('${address.origin}/${address.pathSegments.join('/')}', Api(address.origin));
}

/// An invite or friend link that opened the app from outside it (a link pressed in another app or the browser, see
/// incoming_links.dart), or null. It's for this app's own server: each app only gets its own site's links.
AppLink? incomingAppLink(String address) {
  final parts = appLinkParts(address);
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
        if (phone) navigator.popUntil((r) => r.isFirst);
        return;
      }
      final go = await showAppDialog<bool>(context: context, builder: (_) => _AskDialog.invite(info));
      if (go == true && context.mounted) {
        final navigator = Navigator.of(context);
        final phone = MediaQuery.sizeOf(context).width < 820;
        await state.joinGroup(info.code);
        // On a phone a chat (or another page) covers the server list: go back to it, where the server now shows.
        if (phone) navigator.popUntil((r) => r.isFirst);
      }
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
      final go = await showAppDialog<bool>(context: context, builder: (_) => _AskDialog.friend(user, friend));
      if (go != true) return;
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
        : friend == 'outgoing'
        ? 'You already sent ${user.name} a friend request.'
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
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?banner,
          Padding(padding: EdgeInsets.fromLTRB(24, banner == null ? 28 : 0, 24, 20), child: _body(context)),
        ],
      ),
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
          icon: Icon(copied ? Icons.check_rounded : Icons.copy, size: 18),
          label: Text(copied ? 'Copied' : 'Copy'),
        ),
      ],
    ),
  );
}

/// An invite or friend link in a chat: the server or person, with a button to join or add them.
class AppLinkCard extends StatefulWidget {
  const AppLinkCard({super.key, required this.state, required this.link});
  final AppState state;
  final AppLink link;

  @override
  State<AppLinkCard> createState() => _AppLinkCardState();
}

class _AppLinkCardState extends State<AppLinkCard> {
  // Each link is looked up once, and remembered while the app runs.
  static final _seen = <String, Future<Object?>>{};
  static const _gone = Object(); // the link doesn't work anymore

  Object? data; // InviteInfo, (User, String?), _gone, or null while it first loads
  bool busy = false;

  String get _key => '${widget.link.invite}/${widget.link.code.toUpperCase()}';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  // Keeps showing what it had while it looks again, so the card never vanishes and comes back.
  Future<void> _load({bool fresh = false}) async {
    final key = _key;
    if (fresh) _seen.remove(key);
    final l = widget.link;
    final future = _seen[key] ??= (l.invite ? widget.state.api.inviteInfo(l.code) : widget.state.api.friendLinkInfo(l.code))
        .then<Object?>((v) => v)
        .catchError((Object e) {
          _seen.remove(key);
          // Only a link that's really gone says so; a dropped connection keeps what was shown.
          return e is ApiException && e.status == 404 ? _gone : null;
        });
    final result = await future;
    if (!mounted) return;
    if (result != null || data == null) setState(() => data = result ?? _gone);
  }

  Future<void> _press() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final key = _key;
      await openAppLink(context, widget.state, widget.link, known: data);
      // Joined or asked: look again so the button says what's next ("Open", "Request sent"). On a phone the chat
      // may have closed (it goes back to the server just joined): the card is then looked up again when it's next shown.
      if (mounted) {
        await _load(fresh: true);
      } else {
        _seen.remove(key);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = this.data;
    if (data == null) return const SizedBox.shrink();
    final invite = widget.link.invite;
    final Widget picture;
    final String title;
    final String text;
    String? action;
    String? done; // shown instead of a button once there's nothing left to do
    Widget? banner;
    if (data is InviteInfo) {
      picture = ServerAvatar(data.groupId, data.name, icon: data.icon, size: 48);
      if (data.banner case final version?) {
        banner = ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ServerBanner(groupId: data.groupId, version: version, height: 110),
        );
      }
      title = data.name;
      text = '${data.members} ${data.members == 1 ? 'member' : 'members'}';
      action = data.joined ? 'Open' : 'Join';
    } else if (data is (User, String?)) {
      final (user, friend) = data;
      picture = Avatar(user.username, size: 48);
      title = user.name;
      text = friend == 'you' ? 'Your friend link' : 'Wants to be friends';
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
    } else {
      picture = const CircleAvatar(radius: 24, child: Icon(Icons.link_off));
      title = invite ? 'Invite link expired' : 'Friend link expired';
      text = 'Ask for a new one.';
    }
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .24), borderRadius: BorderRadius.circular(10)),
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
              Row(
                children: [
                  picture,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        Text(text, style: const TextStyle(color: mutedText, fontSize: 13)),
                      ],
                    ),
                  ),
                  if (action != null) ...[
                    const SizedBox(width: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(minimumSize: const Size(84, 40)),
                      onPressed: busy ? null : _press,
                      child: busy
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.4))
                          : Text(action),
                    ),
                  ] else if (done != null) ...[
                    const SizedBox(width: 12),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle_rounded, size: 18, color: Color(0xFF3BA55C)),
                        const SizedBox(width: 6),
                        Text(done, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      );
  }
}
