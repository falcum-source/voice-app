// Invite links (…/invite/CODE: join a server) and friend links (…/add/CODE: send that person a friend request).
// Opened on the website, from a chat, or pasted into "Join a server", they ask first: "Join …?" / "Add … as a
// friend?". In a chat they show as a card with the button on it, like Discord.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../state.dart';
import '../web_address.dart';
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

/// Asks "Join …?" or "Add … as a friend?" for [link], and does it.
Future<void> openAppLink(BuildContext context, AppState state, AppLink link) async {
  try {
    if (link.invite) {
      final info = await state.api.inviteInfo(link.code);
      if (!context.mounted) return;
      if (info.joined) {
        await state.openGroup(info.groupId);
        return;
      }
      final go = await showAppDialog<bool>(context: context, builder: (_) => _AskDialog.invite(info));
      if (go == true) await state.joinGroup(info.code);
    } else {
      final (user, friend) = await state.api.friendLinkInfo(link.code);
      if (!context.mounted) return;
      if (friend == 'you') {
        showMessage(context, 'That’s your own friend link. Send it to people so they can add you.');
        return;
      }
      if (friend == 'friends') {
        showMessage(context, 'You and ${user.username} are already friends.');
        return;
      }
      final go = await showAppDialog<bool>(context: context, builder: (_) => _AskDialog.friend(user, friend));
      if (go != true) return;
      final message = await state.addByFriendLink(link.code);
      if (context.mounted) showMessage(context, message);
    }
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}

/// "Join Game night? 5 members" or "Add ana as a friend?", with the server's or person's picture.
class _AskDialog extends StatelessWidget {
  const _AskDialog({required this.picture, required this.title, required this.text, required this.action});

  factory _AskDialog.invite(InviteInfo info) => _AskDialog(
    picture: Avatar(info.name, size: 72, group: true),
    title: info.name,
    text: 'You’re invited to join · ${info.members} ${info.members == 1 ? 'member' : 'members'}',
    action: 'Join server',
  );

  factory _AskDialog.friend(User user, String? friend) => _AskDialog(
    picture: Avatar(user.username, size: 72),
    title: user.username,
    text: friend == 'incoming'
        ? '${user.username} already sent you a friend request.'
        : friend == 'outgoing'
        ? 'You already sent ${user.username} a friend request.'
        : '${user.username} invited you to be friends.',
    action: friend == 'incoming' ? 'Accept' : 'Send friend request',
  );

  final Widget picture;
  final String title;
  final String text;
  final String action;

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            picture,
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
        ),
      ),
    ),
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
  // Each card asks once, and remembers it while the app runs.
  static final _seen = <String, Future<Object?>>{};
  late Future<Object?> info = _load();

  Future<Object?> _load() {
    final l = widget.link;
    final key = '${l.invite}/${l.code.toUpperCase()}';
    return _seen[key] ??= (l.invite ? widget.state.api.inviteInfo(l.code) : widget.state.api.friendLinkInfo(l.code))
        .then<Object?>((v) => v)
        .catchError((Object _) {
          _seen.remove(key);
          return null;
        });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: info,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return const SizedBox.shrink();
      final data = snapshot.data;
      final invite = widget.link.invite;
      final Widget picture;
      final String title;
      final String text;
      final String? action;
      if (data is InviteInfo) {
        picture = Avatar(data.name, size: 48, group: true);
        title = data.name;
        text = '${data.members} ${data.members == 1 ? 'member' : 'members'}';
        action = data.joined ? 'Open' : 'Join';
      } else if (data is (User, String?)) {
        final (user, friend) = data;
        picture = Avatar(user.username, size: 48);
        title = user.username;
        text = 'Wants to be friends';
        action = switch (friend) {
          'you' => null,
          'friends' => null,
          'outgoing' => null,
          'incoming' => 'Accept',
          _ => 'Add friend',
        };
      } else {
        picture = const CircleAvatar(radius: 24, child: Icon(Icons.link_off));
        title = invite ? 'Invite link expired' : 'Friend link expired';
        text = 'Ask for a new one.';
        action = null;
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
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
                      onPressed: () async {
                        await openAppLink(context, widget.state, widget.link);
                        // Joined or asked: the button says what's next.
                        final l = widget.link;
                        _seen.remove('${l.invite}/${l.code.toUpperCase()}');
                        if (mounted) setState(() => info = _load());
                      },
                      child: Text(action),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
