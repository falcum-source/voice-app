// For what shows a server but nothing of what comes and goes in it: who's online, what they're doing, who's in its
// voice rooms, what's unread. Each of those brings a new Group, many times a minute in a busy server.
import '../api.dart' show Group;

/// For a part that shows nothing of what comes and goes in the open server ([Group.sameInChat], or for the channel list
/// [Group.sameInList]): a number that stays the same for as long as only that changes.
class GroupTurn {
  GroupTurn([this._same = _sameInChat]);
  final bool Function(Group, Group) _same;
  static bool _sameInChat(Group a, Group b) => a.sameInChat(b);
  Group? _last;
  int _turn = 0;

  int of(Group? now) {
    final last = _last;
    // (compared with the one before it, not with the first of them: that one may have been changed in place since)
    if (!identical(now, last) && (now == null || last == null || !_same(now, last))) _turn++;
    _last = now;
    return _turn;
  }
}

/// Kinds of channels whose messages are all there is: who's online, in a room or what's unread elsewhere isn't in them.
/// The others (COM, its reports and chats, tickets, guess the rank) look things up again whenever the server changed.
const messagesOnly = {'text', 'announcement', 'rules', 'updates', 'audit'};
