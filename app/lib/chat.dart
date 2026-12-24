// An open text channel: its messages, kept live by asking the server to hold each request until something changes.
// Sending, reacting, editing and deleting show at once and are saved behind; a failure puts things back.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, max;
import 'dart:typed_data' show Uint32List;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_files.dart';
import 'chat_places.dart';
import 'core/core.dart';
import 'api.dart';
import 'calm.dart';
import 'e2ee.dart' show unreadableText;
import 'live.dart';
import 'message_history.dart';
import 'message_outbox.dart';
import 'pictures.dart';
import 'ui/window_active.dart' show windowActive;
import 'video_source.dart';
import 'voice_messages.dart';

class ChannelChat extends ChangeNotifier {
  ChannelChat(
    this.api,
    this.channelId, {
    required this.channelName,
    required this.myId,
    required this.myName,
    this.kind = 'server',
    this.live,
  }) : _session = api.token, _server = api.baseUrl {
    _open[_key] = this;
    _unsent.removeWhere((key, _) => key.$1 != _server || key.$2 != _session);
    final unsent = _unsent.remove(_key);
    // The messages kept from last time show at once; the server's newest replace them as soon as they arrive.
    final kept = ChatCache.read(channelId);
    if (kept != null) {
      try {
        learnKeptNames(kept);
        _apply(ChannelPage.fromJson(kept), fromCache: true);
      } catch (_) {
        ChatCache.forget(channelId);
      }
    }
    if (unsent != null) {
      messages = [...messages, ...unsent];
      for (final m in unsent) {
        if (m.sendTag case final tag?) _sending[tag] = m;
      }
    }
    if (live != null) {
      live!.follow('channel:$channelId', _refresh);
    } else {
      unawaited(_follow());
    }
  }

  final Api api;
  final String? _session;
  final String _server;
  bool get _sameSession => api.token == _session && api.baseUrl == _server;

  /// What wasn't sent yet when its chat was closed (a video still uploading, one that failed), by chat: opened again, it
  /// shows it as before, so it can still be tried again. Kept for this sign-in, while the app runs.
  static final _unsent = <(String, String?, String), List<ChatMessage>>{};

  /// The chats open now, to show there how something sent before it was closed went.
  static final _open = <(String, String?, String), ChannelChat>{};
  (String, String?, String) get _key => (_server, _session, channelId);

  /// Whether this chat can still accept an action from a menu or dialog.
  bool get active => !_closed && !unavailable && _sameSession;

  /// The app's one waiting request for everything open (see live.dart); without it, the channel waits on its own.
  final LiveWatch? live;
  final String channelId;
  String channelName;

  /// 'server', 'dm' or 'group' (a group chat).
  String kind = 'server';

  /// The DM's or group chat's id (null for a server's channel, or until its first page has come).
  String? chatId;
  bool get isServer => kind == 'server';
  final String myId;
  final String myName;

  /// Messages translated with "Translate" while this chat is open, by message id: the text that was translated (an edit
  /// makes it stale) and its translation, null while it's on its way.
  final translations = ValueNotifier<Map<String, (String, MessageTranslation?)>>(const {});

  List<ChatMessage> messages = [];
  List<ReadMark> reads = [];
  // Typing and read receipts can change without touching the message list.
  final _receipts = ValueNotifier<int>(0);
  Listenable get receiptChanges => _receipts;
  final _typing = ValueNotifier<List<String>>(const []);
  ValueListenable<List<String>> get typingChanges => _typing;
  List<String> get typing => _typing.value;
  int members = 0;
  bool more = false;
  bool loaded = false;
  Completer<void>? _older;
  bool get loadingOlder => _older != null;
  bool unavailable = false;
  String? error;

  /// Slow mode (a server's channel): the seconds between someone's messages (0: off), whether it leaves you out
  /// (you can manage messages or channels, or have 'Ignore slow mode'), and until when you have to wait after your last message.
  int slowMode = 0;
  bool slowModeExempt = false;
  DateTime? slowModeUntil;

  /// Links only (a server's channel): every message has to have a link, and whether it leaves you out.
  bool linksOnly = false;
  bool linksOnlyExempt = false;

  /// How long until you can send again (zero: now).
  Duration get slowModeLeft {
    final until = slowModeUntil;
    if (until == null || slowMode == 0 || slowModeExempt) return Duration.zero;
    final left = until.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// False while the chat isn't on screen (app in the background, minimized, in the tray or behind another window), so
  /// arriving messages stay unread and the other side doesn't see them as read. Taken from [windowActive] each time,
  /// not only when the app's state changes: a chat opened (or opened again) while the app is away starts unseen too.
  bool get visible => windowActive.value;

  /// Whether someone is there to see the chat, for a view that can stay open with nobody looking (COM's chats beside
  /// Play; null: as long as it's [visible]). Its view calls [markRead] once they're back.
  bool Function()? watched;

  /// How far you had read when the chat opened (null until the server's first page says, or from a server too old to
  /// say). The chat is marked read as soon as it shows, so this is kept from before that: the "New messages" line
  /// stays above the first message you hadn't seen for as long as the chat is open.
  int? openedReadSeq;

  /// The newest message when the chat opened: ones arriving while you're in the chat aren't counted as new.
  int _openedNewestSeq = 0;

  void _newSince(int read) {
    openedReadSeq = read;
    final newest = _newestSeq;
    _openedNewestSeq = newest > read ? newest : 0;
  }

  // How far you had read when the app last came in front with this chat on screen, and when that was.
  (int, DateTime)? _cameBack;

  /// The app came in front with this chat on screen, or went away: what arrived while you were away is read now.
  void visibleChanged() {
    if (!visible) return;
    _cameBack = (_readSoFar, DateTime.now());
    markRead();
  }

  /// Counts up each time the chat is opened again while it's the one on screen (see [reopened]).
  int reopenedTurn = 0;

  // How far you had read when it was, until the server's next answer.
  int? _reopenedRead;

  /// The chat on screen is opened again: you left the app in it, and tapped the notification of a new message. What
  /// came since you last saw it is new, as it is when a chat opens.
  void reopened() {
    if (openedReadSeq == null || unavailable) return; // its first page is still on its way
    // The app may have been in front for a moment already, and what was here has been read then.
    final back = _cameBack;
    final justBack = visible && back != null && DateTime.now().difference(back.$2).abs() < const Duration(seconds: 5);
    final read = justBack ? back.$1 : _readSoFar;
    _heldUnread = 0;
    _newSince(read);
    reopenedTurn++;
    if (live != null) {
      _reopenedRead = read;
      // (Not in front yet: it's asked for as the app comes back.)
      if (visible && !_refreshing) live!.retry('channel:$channelId');
    }
    markRead();
    notifyListeners();
  }

  /// Its row in the list is tapped while it's the one on screen: what you marked unread here is read after all.
  void readAgain() {
    if (_heldUnread == 0) return;
    _heldUnread = 0;
    markRead();
  }

  /// Once you start typing (or send) in the chat, the "New messages" line goes: you've caught up.
  void clearUnread() {
    if (_openedNewestSeq == 0) return;
    _openedNewestSeq = 0;
    notifyListeners();
  }

  // The list and deletion flags are mutable. Compute once per build directly
  // on the objects, without serializing the whole history or caching stale rows.
  ({int count, ChatMessage? first}) get unread {
    final read = openedReadSeq;
    final newest = _openedNewestSeq;
    if (read == null || newest == 0 || read >= newest) return (count: 0, first: null);
    final rows = messages;
    var count = 0;
    ChatMessage? first;
    for (var i = _after(read); i < rows.length; i++) {
      final m = rows[i];
      if (m.seq == 0 || m.seq > newest) break;
      if (m.mine || m.deleted) continue;
      first ??= m;
      count++;
    }
    return (count: count, first: first != null && unreadAllLoaded ? first : null);
  }

  /// Pagination only needs the oldest confirmed message, even after clearing the divider.
  bool get unreadAllLoaded {
    if (!more) return true;
    final read = openedReadSeq;
    if (read == null) return false;
    for (final m in messages) {
      if (m.seq > 0) return m.seq <= read + 1;
    }
    return false;
  }

  int get unreadCount => unread.count;
  ChatMessage? get firstUnread => unread.first;

  // Confirmed rows are ordered by sequence, followed by pending sends (0).
  // Find the first later row or the pending tail without walking the history.
  int _after(int seq) {
    var lo = 0, hi = messages.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      final n = messages[mid].seq;
      if (n > 0 && n <= seq) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Look up an already loaded message. Confirmed rows have unique, increasing
  /// sequence numbers, possibly with gaps. An old draft can lack the sequence
  /// or have a stale hint, so the ID always decides which row we return.
  ChatMessage? messageById(String id, int? seq) {
    final rows = messages;
    if (seq != null && seq > 0) {
      final index = _after(seq - 1);
      if (index < rows.length) {
        final found = rows[index];
        if (found.id == id) return found;
      }
    }
    for (final m in rows) {
      if (m.id == id) return m;
    }
    return null;
  }

  int get _pendingStart {
    var i = messages.length;
    while (i > 0 && messages[i - 1].seq == 0) {
      i--;
    }
    return i;
  }

  /// [same]: the ids of the messages the server sent again exactly as on its last page. They keep their object, so the
  /// chat only builds the rows of the others again.
  List<ChatMessage> _mergePage(ChannelPage page, Set<ChatMessage>? confirmed, Set<String> same) {
    final incoming = page.messages;
    final fresh = [for (final m in incoming) if (!m.deleted) m];
    // After a long absence the live page may start past the end of our cache.
    // Paging backwards from that cache would permanently skip the gap.
    var keep = loaded && page.more && incoming.isNotEmpty ? _after(incoming.first.seq - 1) : 0;
    if (keep == messages.length || (keep > 0 && messages[keep].seq == 0)) keep = 0;
    if (keep == 0) {
      more = page.more && incoming.isNotEmpty;
      _olderFailed = null;
    }
    if (messages.isEmpty) return fresh;
    final pending = _pendingStart;
    if (same.isNotEmpty) {
      final had = <String, ChatMessage>{};
      for (var i = keep; i < pending; i++) {
        if (same.contains(messages[i].id)) had[messages[i].id] = messages[i];
      }
      for (var i = 0; i < fresh.length; i++) {
        fresh[i] = had[fresh[i].id] ?? fresh[i];
      }
    }
    // A live page can confirm several optimistic rows. Filter only the
    // pending tail as we merge, without constructing a second full history.
    for (var i = pending; i < messages.length; i++) {
      final row = messages[i];
      if (confirmed == null || !confirmed.contains(row)) fresh.add(row);
    }
    return keep == 0 ? fresh : replaceMessageTail(messages, keep, fresh);
  }

  Uint32List? _deliveryOrder(ChatMessage temp, ChatMessage saved) {
    if (!coreAvailable || saved.seq.abs() > 9007199254740991) return null;
    final input = Float64List(1 + 2 * messages.length);
    input[0] = saved.seq.toDouble();
    var i = 1;
    for (final m in messages) {
      if (m.seq.abs() > 9007199254740991) return null;
      input[i++] = m.seq.toDouble();
      input[i++] = m.id == temp.id ? 1 : (m.id == saved.id ? 2 : 0);
    }
    return CoreOp.delivered.numbers(input);
  }

  String? _mark;
  /// The server's last page as it was sent: each message by its id, and everything around them. Null once something
  /// here was changed on this device: then every message of the next page is taken from the server. [since]: the mark to
  /// ask only for changes with (see _changesSince), null when the next page has to be a whole one.
  ({String around, Map<String, String> rows, String receipts, String? since})? _lastPage;

  /// The page kept on this device that shows until the server's first one is here. That one mostly says the same, and
  /// comes while the chat still slides in: a message that's the same in it stays as it is, instead of all of them being
  /// made and laid out again. (As it was when it was read: another view of this chat may have kept a newer one since.)
  Map<String, dynamic>? _onDevice;
  static Map<String, String> _rowsOf(Map<String, dynamic> page) =>
      {for (final m in page['messages'] as List? ?? const []) (m as Map)['id'] as String: jsonEncode(m)};

  DateTime _wholeAt = DateTime(0); // when a page last came whole
  bool get _onlyKept => _wholeAt.year < 1; // nothing from the server yet, at most what this device kept

  /// Whether the newest messages are still on their way for the first time (and nothing went wrong with that).
  bool get coming => _onlyKept && error == null;
  bool _refreshing = false;

  /// Goes up whenever messages may show something else while staying the same objects (a reaction, an edit, a vote).
  /// A page from the server doesn't raise it: it brings a new object for each message it changes (see [_mergePage]).
  int rowsTurn = 0;

  bool _closed = false;
  Timer? _retry;
  int _readSent = 0;
  int _readConfirmed = 0;
  int get _readSoFar => max(_readSent, _readConfirmed);
  DateTime _typingSent = DateTime.fromMillisecondsSinceEpoch(0);
  static int _tempIds = 0;
  // One stable idempotency key per optimistic row, including manual retries.
  static final _random = Random.secure();
  static String _newTag() => List.generate(8, (_) => _random.nextInt(65536).toRadixString(16).padLeft(4, '0')).join();
  final _sending = <String, ChatMessage>{};
  final _rowIds = <String, (int, String)>{};
  int _lastDelivered = 0;

  // A refresh begun before a send can arrive after its confirmation. Its
  // mark still triggers the next fetch, but its history would undo the send.
  bool _predatesSend(ChannelPage page, int startedAt) =>
      startedAt < _lastDelivered && (page.messages.lastOrNull?.seq ?? 0) < _lastDelivered;

  void _confirm(ChatMessage temp, ChatMessage saved) {
    // Whichever response arrives first primes the preview before the UI
    // swaps models. This also covers a live update beating the POST.
    final tag = temp.sendTag;
    if (tag != null && _sameSession) api.forgetSend(channelId, tag);
    final file = temp.outgoingFile;
    if (file != null && file.voice && saved.voice != null) {
      VoicePlayer.instance.keep(saved.voice!.id, file.bytes);
    }
    if (file?.picture != null && saved.file != null) Pictures.instance.put(saved.file!.id, file!.bytes);
    if (temp.outgoing != null) {
      for (final part in [temp, ...temp.more]) {
        final media = part.outgoing;
        final picture = part.picture;
        if (media == null || picture == null) continue;
        if (media.file case final video?) {
          unawaited(keepSent(picture.id, video));
        } else if (media.video) {
          unawaited(keepVideo(picture.id, media.bytes));
        } else {
          Pictures.instance.put(picture.id, media.bytes);
        }
      }
    }
    if (_closed) return;
    saved.localId = temp.id;
    _rowIds[saved.id] = (saved.seq, temp.id);
    if (saved.seq > _lastDelivered) _lastDelivered = saved.seq;
    if (saved.seq > _readSent) _readSent = saved.seq;
    _heldUnread = 0; // sending reads the chat on the server
  }

  Set<ChatMessage>? _matchSends(List<ChatMessage> incoming) {
    if (_sending.isEmpty && _rowIds.isEmpty) return null;
    final oldest = incoming.firstOrNull?.seq;
    if (oldest != null) _rowIds.removeWhere((_, row) => row.$1 < oldest);
    Set<ChatMessage>? confirmed;
    for (final m in incoming) {
      if (!m.mine) continue;
      final temp = m.sendTag == null ? null : _sending.remove(m.sendTag);
      if (temp != null) {
        _confirm(temp, m);
        (confirmed ??= {}).add(temp);
      } else {
        m.localId = _rowIds[m.id]?.$2;
      }
    }
    return confirmed;
  }

  /// How long the messages on screen are only asked about again (see [Api.channelChanges]), before they're fetched again
  /// whole, for what the server doesn't tell about by itself: a name or a permission that changed. Less than a quiet
  /// wait takes (see [LiveWatch]), so what's fetched after one is always whole.
  @visibleForTesting
  static Duration wholeEvery = const Duration(seconds: 20);

  /// The mark of the page on screen, when it's enough to ask what changed since then: usually just that someone is
  /// typing or has read it.
  String? get _changesSince {
    final last = _lastPage;
    if (live == null || last == null || DateTime.now().difference(_wholeAt).abs() >= wholeEvery) return null;
    return last.since;
  }

  /// Fetches the newest page, for [live]: gives its mark (null once the channel is gone or closed).
  Future<String?> _refresh() async {
    if (!active) return null;
    _refreshing = true;
    try {
      late int startedAt;
      late String? since;
      late ChannelPage page;
      Future<void> ask() async {
        startedAt = _lastDelivered;
        since = _changesSince;
        page = since == null
            ? await api.messages(channelId, mark: live == null ? _mark : null)
            : await api.channelChanges(channelId, since!, reads: reads, members: members);
      }

      await ask();
      // With messages to see already, the others wait until the page they're on (or a menu, a dialog over it) is in its
      // place: they'd hold it up halfway.
      if (active && loaded && messages.isNotEmpty && !page.same && Calm.moving) {
        final turn = rowsTurn;
        // (Kept on the device now: the chat may well be closed by then.)
        if (page.raw != null && !_predatesSend(page, startedAt)) ChatCache.write(channelId, page.raw!);
        await Calm.still();
        // Reacted to, edited or sent something meanwhile: this page may not have that yet.
        if (active && rowsTurn != turn) await ask();
      }
      if (!active) return null;
      if (since == null) _wholeAt = DateTime.now();
      if (page.same) {
        _applyChanges(page);
        if (error != null) {
          error = null;
          notifyListeners();
        }
        return page.mark;
      }
      if (_predatesSend(page, startedAt)) {
        _mark = page.mark;
        return page.mark;
      }
      _apply(page);
      if (error != null) {
        error = null;
        notifyListeners();
      }
      return page.mark;
    } catch (e) {
      if (_closed) return null;
      if (e is ApiException && (e.status == 403 || e.status == 404)) {
        unavailable = true;
        error = 'This channel is no longer available.';
        messages = [];
        reads = [];
        _lastPage = null;
        _typing.value = [];
        more = false;
        loaded = false;
        ChatCache.forget(channelId);
        live?.unfollow('channel:$channelId');
      } else {
        final message = loaded ? 'Reconnecting…' : 'Couldn’t load messages. Check your connection.';
        if (error == message) return null;
        error = message;
      }
      notifyListeners();
      return null;
    } finally {
      _refreshing = false;
    }
  }

  void retryLoading() {
    if (_closed || unavailable || error == null) return;
    error = null;
    _lastPage = null;
    notifyListeners();
    if (live != null) {
      live!.retry('channel:$channelId');
    } else if (_retry?.isActive ?? false) {
      _retry?.cancel();
      unawaited(_follow());
    }
  }

  /// Keeps asking for the next change for as long as the channel is open.
  Future<void> _follow([int failures = 0]) async {
    while (active) {
      final mark = await _refresh();
      if (!active) return;
      if (mark == null) {
        _retry = Timer(Duration(seconds: failures < 2 ? 2 : 5), () => _follow(failures + 1));
        return;
      }
      failures = 0;
    }
  }

  Timer? _sendRetry;

  Future<void> _replay() => api.resumeSends(channelId, () => active && visible, (saved) {
    final temp = _sending.remove(saved.sendTag);
    if (temp == null) return; // A restored send arrives via the live page.
    _confirm(temp, saved);
    if (_closed) return;
    _replacePending(temp, saved);
    notifyListeners();
  }, (tag, error) {
    final temp = _sending.remove(tag);
    if (temp == null) return;
    api.forgetSend(channelId, tag);
    temp.failReason = error.message;
    notifyListeners();
  });

  // One timer for the open conversation. The outbox holds the exact original
  // request, including encrypted text and the server's deduplication tag.
  void _retrySends([int attempt = 0]) {
    if (!active || !visible || _sendRetry != null || attempt >= 2) return;
    if (!_sending.entries.any((e) => e.value.failed && api.queuedSend(channelId, e.key))) return;
    _sendRetry = Timer(Duration(seconds: attempt == 0 ? 1 : 4), () async {
      if (active && visible) await _replay();
      _sendRetry = null;
      _retrySends(attempt + 1);
    });
  }

  /// The messages are still the ones on screen (see [ChannelPage.same]): only who is typing and who has read changed.
  void _applyChanges(ChannelPage page) {
    _reopenedRead = null;
    if (page.raw?['retrySafe'] == true) unawaited(_replay());
    if (!listEquals(typing, page.typing)) _typing.value = page.typing;
    _mark = page.mark;
    if ((page.readSeq ?? 0) > _readConfirmed) _readConfirmed = page.readSeq!;
    bool same(ReadMark a, ReadMark b) => a.userId == b.userId && a.seq == b.seq && a.at == b.at;
    final changed = !identical(page.reads, reads) &&
        (reads.length != page.reads.length || page.reads.indexed.any((r) => !same(r.$2, reads[r.$1])));
    final last = _lastPage;
    // What was typed, reacted or deleted here meanwhile cleared it: then the next page is a whole one.
    if (last != null) {
      _lastPage = (around: last.around, rows: last.rows, receipts: changed ? '' : last.receipts, since: page.mark);
    }
    if (changed) {
      reads = page.reads;
      final kept = ChatCache.read(channelId);
      if (kept != null) ChatCache.write(channelId, {...kept, 'reads': page.raw!['reads'], 'readSeq': page.readSeq});
      _receipts.value++;
    }
    markRead();
  }

  void _apply(ChannelPage page, {bool fromCache = false}) {
    // Reconnect or reopen only after the server confirms the user can still read this chat.
    if (!fromCache && page.raw?['retrySafe'] == true) unawaited(_replay());
    if (!listEquals(typing, page.typing)) _typing.value = page.typing;
    // A cached mark can't be used to wait for the first live page.
    _mark = fromCache ? null : page.mark;
    if (!fromCache && (page.readSeq ?? 0) > _readConfirmed) _readConfirmed = page.readSeq!;
    final previous = _lastPage, onDevice = _onDevice;
    // (Nothing [around] it, so whatever the server says is taken over whole, but for the messages that are the same.)
    _lastPage = fromCache ? (around: '', rows: const {}, receipts: '', since: null) : null;
    _onDevice = fromCache ? page.raw : null;
    final same = <String>{};
    if (!fromCache && page.raw != null) {
      final around = {...page.raw!}
        ..remove('messages')
        ..remove('mark')
        ..remove('typing')
        ..remove('reads')
        ..remove('members')
        ..remove('readSeq');
      final rows = _rowsOf(page.raw!);
      // A message (or a quoted one) that couldn't be opened yet needs its scrambled words again, once its key is here.
      final whole = page.raw!['changes'] != true ||
          (page.kind != 'server' && rows.values.any((row) => row.contains(unreadableText)));
      final next = (
        around: jsonEncode(around),
        rows: rows,
        receipts: jsonEncode([page.raw!['reads'], page.members, page.readSeq]),
        since: whole ? null : page.mark,
      );
      _lastPage = next;
      if (previous != null) {
        final before = onDevice == null ? previous.rows : _rowsOf(onDevice);
        for (final MapEntry(key: id, value: row) in next.rows.entries) {
          if (before[id] == row) same.add(id);
        }
      }
      final opening = openedReadSeq == null && page.readSeq != null;
      if (loaded && !opening && previous != null && previous.around == next.around &&
          previous.rows.length == next.rows.length && same.length == next.rows.length) {
        if (previous.receipts != next.receipts) {
          reads = page.reads;
          members = page.members;
          ChatCache.write(channelId, page.raw!);
          _receipts.value++;
        }
        _reopenedRead = null;
        markRead();
        return;
      }
      ChatCache.write(channelId, page.raw!);
    }
    channelName = page.name;
    kind = page.kind;
    chatId = page.chatId ?? chatId;
    // The first page from the server (not the one kept on the device, which may be out of date) says how far you had
    // read; taken before markRead below moves it on.
    if (!fromCache && openedReadSeq == null && page.readSeq != null) {
      openedReadSeq = page.readSeq;
      final newest = page.messages.lastOrNull?.seq ?? 0;
      _openedNewestSeq = newest > page.readSeq! ? newest : 0;
    }
    reads = page.reads;
    members = page.members;
    // A kept page's wait is old news; only the server's newest says how long is left.
    if (!fromCache) {
      slowMode = page.slowMode;
      slowModeExempt = page.slowModeExempt;
      linksOnly = page.linksOnly;
      linksOnlyExempt = page.linksOnlyExempt;
      if (page.slowModeLeft > Duration.zero) {
        final until = DateTime.now().add(page.slowModeLeft);
        if (slowModeUntil == null || until.isAfter(slowModeUntil!)) slowModeUntil = until;
      }
    }
    // A poll you're voting on keeps showing your picks until the vote is through.
    for (final m in page.messages) {
      final wanted = _wantedVotes[m.id];
      final poll = m.poll;
      if (wanted == null || poll == null) continue;
      _serverPolls[m.id] = poll;
      m.poll = _withPicks(poll, wanted);
      same.remove(m.id);
    }
    final confirmed = _matchSends(page.messages);
    messages = _mergePage(page, confirmed, same);
    loaded = true;
    if (_reopenedRead case final read? when !fromCache) {
      _reopenedRead = null;
      // Read further on another device meanwhile, perhaps.
      final server = page.readSeq ?? 0;
      _newSince(server > _readSent ? max(read, server) : read);
    }
    _receipts.value++; // "Seen by" is under a message which may stay as it is
    if (!_closed) super.notifyListeners(); // not this class's own: see [rowsTurn]
    if (!fromCache) markRead();
  }

  // Wait for earlier receipts before moving the read cursor backwards.
  final _pendingReads = <Future<void>>{};

  /// Until the server knows what you've read here, or couldn't be told. Null when it does.
  Future<void>? get tellingRead => _pendingReads.isEmpty ? null : Future.wait(_pendingReads);
  bool _markingUnread = false;
  // Hold through the current newest message until another arrives or the chat reopens.
  int _heldUnread = 0;
  bool get markedUnread => _heldUnread > 0;

  // When the newest message you've read here was sent (0: none, or the server couldn't be told).
  int _readAt = 0;

  /// Whether you've read the message sent [at] here, or a newer one, and the server hears so.
  bool readUpTo(int at) => _readAt >= at;

  /// Mark unread from [message] on: the DM list (and the server) count it as unread again, and the "New messages"
  /// line moves above it.
  Future<void> markUnread(ChatMessage message) async {
    if (message.seq <= 0 || _markingUnread || !active) return;
    _markingUnread = true;
    final newest = _newestSeq;
    final int read;
    try {
      await Future.wait(_pendingReads);
      if (!_sameSession) return;
      read = await api.markUnread(channelId, message.seq);
    } finally {
      _markingUnread = false;
    }
    if (_closed) return;
    _heldUnread = newest;
    _readSent = _readConfirmed = read;
    _readAt = 0;
    openedReadSeq = read;
    _openedNewestSeq = _heldUnread;
    markRead();
    notifyListeners();
  }

  /// When the newest message here was sent (null: none, or not loaded yet).
  DateTime? get newestAt => loaded ? _newest?.at : null;

  ChatMessage? get _newest {
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].seq > 0) return messages[i];
    }
    return null;
  }

  int get _newestSeq => _newest?.seq ?? 0;

  /// Tells the server you've seen the newest message, when the chat is in view.
  void markRead() {
    if (_markingUnread || !visible || !active || _mark == null || !(watched?.call() ?? true)) return;
    final newest = _newestSeq;
    if (_heldUnread > 0) {
      if (newest <= _heldUnread) return;
      _heldUnread = 0;
    }
    _readAt = max(_readAt, newestAt?.millisecondsSinceEpoch ?? 0);
    if (newest <= _readSent || newest <= _readConfirmed) return;
    _readSent = newest;
    final pending = _saveRead(newest);
    _pendingReads.add(pending);
    unawaited(pending.whenComplete(() { _pendingReads.remove(pending); }));
  }

  Future<void> _saveRead(int seq) async {
    try {
      await api.markRead(channelId, seq);
      if (seq > _readConfirmed) _readConfirmed = seq;
    } catch (_) {
      // Retry on the next refresh or when the window comes back into view.
      if (_readSent == seq) {
        _readSent = _readConfirmed;
        _readAt = 0;
      }
    }
  }

  /// When loading older messages last failed: they aren't asked for again by themselves for a while after.
  DateTime? _olderFailed;
  bool get olderFailed => _olderFailed != null;

  /// Loads the page of messages before the oldest one shown. [auto]: asked for because the top of the chat came into
  /// view rather than by scrolling, so not again straight after a failure.
  Future<void> loadOlder({bool auto = false}) async {
    final active = _older;
    if (active != null) return active.future;
    if (_closed || !more || !loaded) return;
    if (auto && _olderFailed != null && DateTime.now().difference(_olderFailed!) < const Duration(minutes: 1)) return;
    final first = messages.where((m) => m.seq > 0).firstOrNull;
    if (first == null) return;
    bool stillCurrent() => !_closed && more && messages.where((m) => m.seq > 0).firstOrNull?.id == first.id;
    final pending = _older = Completer<void>();
    notifyListeners();
    try {
      final page = await api.messages(channelId, before: first.seq);
      if (!stillCurrent()) return;
      // Confirmed messages are ordered by sequence. A disjoint older
      // page needs no scan of the history, even after a live refresh.
      final oldest = messages.where((m) => m.seq > 0).firstOrNull;
      final rows = page.messages.where((m) => !m.deleted).toList();
      final ids = {for (final m in rows) m.id};
      if (oldest != null && rows.any((m) => m.seq >= oldest.seq)) {
        for (final m in messages) {
          if (ids.isEmpty) break;
          ids.remove(m.id);
        }
      }
      rows.removeWhere((m) => !ids.remove(m.id));
      if (rows.isNotEmpty) messages = rows..addAll(messages);
      more = rows.isNotEmpty && page.more;
      _olderFailed = null;
    } catch (_) {
      if (stillCurrent()) _olderFailed = DateTime.now();
    } finally {
      _older = null;
      pending.complete();
      notifyListeners();
    }
  }

  /// Loads older pages until the first unread message is there ([pages] at most, so a channel never read before
  /// doesn't load its whole history). True once it's loaded.
  Future<bool> loadUnread({int pages = 20}) async {
    for (var i = 0; i < pages && !unreadAllLoaded && !_closed; i++) {
      // Another load (from scrolling) is already going: wait for it rather than asking twice.
      if (loadingOlder) await _older!.future;
      if (_closed || unreadAllLoaded) break;
      final before = messages.length;
      await loadOlder();
      if (messages.length == before && _olderFailed != null) return false;
    }
    return unreadAllLoaded;
  }

  /// Look up the original message without filling the list with all the pages between it and the newest.
  /// Older saved drafts have only an id. Try a few recent pages for them, leaving the choice to the sender
  /// if the message can't be located.
  Future<ChatMessage?> replyMessage(String id, int? seq) async {
    final current = messageById(id, seq);
    if (current != null && !current.deleted) return current;
    if (_closed || !more) return null;
    final oldest = messages.where((m) => m.seq > 0).firstOrNull?.seq;
    if (oldest == null || (seq != null && seq >= oldest)) return null;
    var before = seq == null ? oldest : seq + 1;
    for (var i = 0; i < 3 && !_closed; i++) {
      final page = await api.messages(channelId, before: before);
      final match = page.messages.where((m) => m.id == id && !m.deleted).firstOrNull;
      if (match != null || !page.more || seq != null) return match;
      final earlier = page.messages.firstOrNull?.seq;
      if (earlier == null || earlier >= before) break;
      before = earlier;
    }
    return null;
  }

  /// A message to bring into view and light up for a moment (a search result picked); the chat view scrolls to it.
  String? focusId;
  Timer? _focusTimer;

  /// Counts up each time a message is focused, so focusing the same one again scrolls to it again.
  int focusTurn = 0;
  int _focusRequest = 0;

  /// Loads older pages until message [id] (sent as [seq]) is in, then sets [focusId] to it. Gives up after 40 pages
  /// (2000 messages back), so a very old result doesn't load the whole channel; false when it wasn't reached (not when
  /// the chat closed or another message was asked for meanwhile: nobody waits for this one then).
  /// Without [seq] (a reply from an older server) it just pages back until it finds it, within the same limit.
  Future<bool> focusOn(String id, int? seq) async {
    final request = ++_focusRequest;
    // A channel just opened waits for its first page. So does a message that may be newer than the ones here (one
    // tapped in a notification) while the newest are on their way: older pages can't have it. (Without [live] a refresh
    // under way is a wait for the next change.)
    bool comes() => (seq == null || seq > _newestSeq) && messageById(id, seq) == null &&
        (_onlyKept || _reopenedRead != null || (live != null && _refreshing));
    for (var i = 0; i < 100 && (!loaded || comes()) && !_closed && request == _focusRequest && error == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    var pages = 0;
    while (!_closed && request == _focusRequest) {
      if (messageById(id, seq) != null) {
        focusId = id;
        focusTurn++;
        notifyListeners();
        _focusTimer?.cancel();
        _focusTimer = Timer(const Duration(seconds: 6), () {
          if (focusId != id) return;
          focusId = null;
          notifyListeners();
        });
        return true;
      }
      final first = messages.where((m) => m.seq > 0).firstOrNull;
      if (!more || first == null || (seq != null && first.seq < seq) || pages >= 40) return false;
      if (loadingOlder) {
        await _older!.future;
        continue;
      }
      final before = messages.length;
      await loadOlder();
      pages++;
      if (messages.length == before && _olderFailed != null) return false;
    }
    return true;
  }

  /// Shows the message at once as "sending", then swaps in the saved one.
  /// Sends a message: words, a picture (or a file or voice message), or both. [morePictures]: more pictures and videos
  /// in the same message, after [picture] (an album).
  Future<void> send(
    String text, {
    ChatMessage? replyTo,
    bool replyPing = true,
    OutgoingPicture? picture,
    List<OutgoingPicture> morePictures = const [],
    OutgoingFile? file,
    List<OutgoingFile> followingFiles = const [],
  }) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    if (!active) return;
    final words = text.trim();
    if (words.isEmpty && picture == null && file == null) return;
    _openedNewestSeq = 0; // Notify together with the new bubble.
    final temp = ChatMessage(
      id: 'pending-${_tempIds++}',
      sendTag: _newTag(),
      seq: 0,
      userId: myId,
      username: myName,
      mine: true,
      text: words,
      at: DateTime.now(),
      replyTo: replyTo == null
          ? null
          : ReplyPreview(
              id: replyTo.id,
              seq: replyTo.seq,
              username: replyTo.username,
              text: replyTo.text.isEmpty ? replyTo.attachmentPreview : replyTo.text,
              mine: replyTo.mine,
            ),
      pending: true,
      outgoing: picture,
      outgoingFile: file,
      replyPing: replyPing,
    );
    if (picture != null) temp.more = [for (final p in morePictures) temp.part(outgoing: p)];
    // Insert the entire selection in one frame. File uploads can overlap,
    // but their message posts must retain the user's selection order.
    final batch = [
      temp,
      for (final next in followingFiles)
        ChatMessage(
          id: 'pending-${_tempIds++}',
          sendTag: _newTag(),
          seq: 0,
          userId: myId,
          username: myName,
          mine: true,
          text: '',
          at: temp.at,
          pending: true,
          outgoingFile: next,
        ),
    ];
    messages = replaceMessageTail(messages, messages.length, batch);
    notifyListeners();
    final first = _deliver(temp, replyTo?.id);
    if (batch.length == 1) return first;
    // Albums already use two upload slots. Avoid simultaneous large
    // encryption buffers when a video or a large file is being sent.
    var previous = first;
    Future<void>? older;
    for (var i = 1; i < batch.length; i++) {
      final before = batch[i - 1];
      if (before.outgoing != null || (before.outgoingFile?.bytes.length ?? 0) > _parallelLimit ||
          batch[i].outgoingFile!.bytes.length > _parallelLimit) {
        await previous;
      } else if (older != null) {
        await older;
      }
      older = previous;
      previous = _deliver(batch[i], null, after: previous);
    }
    await previous;
  }

  static const _parallelLimit = 12 << 20;

  Future<void> _uploadAlbum(ChatMessage temp) async {
    final parts = [temp, ...temp.more];
    Future<void> upload(ChatMessage part) async {
      if (!_sameSession || unavailable) throw ApiException(401, 'Your sign-in changed.');
      part.picture = await api.uploadPicture(channelId, part.outgoing!);
    }

    // Keep completed uploads on their original parts for retries. Each
    // pair settles before an error is surfaced or another pair is started.
    final small = <Future<void>>[];
    for (final part in parts) {
      final media = part.outgoing;
      if (media == null || part.picture != null) continue;
      if (media.length > _parallelLimit) {
        if (small.isNotEmpty) await Future.wait(small);
        small.clear();
        await upload(part);
      } else {
        small.add(upload(part));
        if (small.length == 2) {
          await Future.wait(small);
          small.clear();
        }
      }
    }
    if (small.isNotEmpty) await Future.wait(small);
  }

  Future<void> retry(ChatMessage failed, {String? revisedText}) async {
    if (!active || !failed.failed || failed.pending || !messages.contains(failed)) return;
    if (revisedText != null) {
      if (!failed.blockedByWordFilter) return;
      failed.text = revisedText;
    }
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    failed
      ..failed = false
      ..failReason = null
      ..appealId = null
      ..pending = true;
    notifyListeners();
    await _deliver(failed, failed.replyTo?.id);
  }

  Future<void> _deliver(ChatMessage temp, String? replyId, {Future<void>? after}) async {
    if (!_sameSession || unavailable) return;
    final wasTyping = after == null && _typingSent.millisecondsSinceEpoch != 0;
    if (wasTyping) _typingSent = DateTime.fromMillisecondsSinceEpoch(0);
    String? tag;
    try {
      if (temp.outgoing != null) await _uploadAlbum(temp);
      // A file or voice message the same way.
      if (!_sameSession || unavailable) return;
      final outgoingFile = temp.outgoingFile;
      if (outgoingFile != null && temp.file == null && temp.voice == null) {
        final (file, voice) = await api.uploadFile(channelId, outgoingFile);
        temp
          ..file = file
          ..voice = voice;
      }
      if (after != null) await after;
      if (!_sameSession || unavailable) return;
      // Never match by text: rapid identical messages are separate sends.
      tag = temp.sendTag ?? _newTag();
      _sending[tag] = temp;
      final saved = await api.sendMessage(
        channelId,
        temp.text,
        sendTag: tag,
        replyTo: replyId,
        replyPing: temp.replyPing,
        pictureId: temp.picture?.id ?? temp.file?.id ?? temp.voice?.id,
        morePictureIds: [for (final part in temp.more) part.picture!.id],
        fallback: outgoingFile?.fallback,
      );
      // Live delivery can win the race with the POST response.
      if (!_sameSession || unavailable || !_sending.containsKey(tag)) return;
      if (_closed) return _settled(temp, saved);
      _confirm(temp, saved);
      _replacePending(temp, saved);
      // Slow mode: the wait starts now (the server's next page says the same).
      if (slowMode > 0 && !slowModeExempt) slowModeUntil = DateTime.now().add(Duration(seconds: slowMode));
    } catch (e) {
      if (after != null) await after;
      if (!_sameSession || unavailable || (tag != null && !_sending.containsKey(tag))) return;
      if (wasTyping && _typingSent.millisecondsSinceEpoch == 0 && !_closed) {
        unawaited(api.setTyping(channelId, false).catchError((Object _) {}));
      }
      temp
        ..pending = false
        ..failed = true
        ..failReason = e is ApiException && !e.connectionFailed && e.status < 500 && e.status != 401 ? e.message : null
        ..appealId = e is ApiException ? e.appeal : null;
      if (_closed) return _settled(temp, null);
      if (e is ApiException && (e.connectionFailed || e.status == 408 || e.status >= 500)) _retrySends();
    } finally {
      if (!temp.failed) _sending.remove(tag);
    }
    notifyListeners();
  }

  /// A send that outlived this chat went through ([saved]) or failed (null): in the chat if it's open again, else for
  /// when it is.
  void _settled(ChatMessage temp, ChatMessage? saved) {
    final open = _open[_key];
    if (saved == null) {
      open?._retrySends();
      open?.notifyListeners();
      return;
    }
    _unsent[_key]?.remove(temp);
    if (open == null) {
      _confirm(temp, saved);
    } else if (open._sending.remove(temp.sendTag) != null) { // else its live page had it first
      open
        .._confirm(temp, saved)
        .._replacePending(temp, saved)
        ..notifyListeners();
    }
  }

  void _replacePending(ChatMessage temp, ChatMessage saved) {
    // When the server confirms the next message, only the pending tail
    // changes. Other pending rows stay in selection order, even in a burst.
    final start = _pendingStart;
    if (start < messages.length &&
        (start == 0 || messages[start - 1].seq < saved.seq) &&
        messages.indexOf(temp, start) >= 0) {
      messages = replaceMessageTail(messages, start, [
        saved,
        for (var i = start; i < messages.length; i++)
          if (!identical(messages[i], temp)) messages[i],
      ]);
      return;
    }
    // A newer row may have arrived first, or the live page already included
    // this ID. Resolve duplicates and the insertion point together.
    final order = _deliveryOrder(temp, saved);
    if (order != null) {
      messages = [for (final i in order) i == messages.length ? saved : messages[i]];
    } else {
      final arrived = messages.any((m) => m.id == saved.id);
      // Confirmed history is already ordered. Insert once without sorting
      // equal-sequence pending rows, which would shuffle a large selection.
      final rows = [for (final m in messages) if (m.id != temp.id) m];
      if (!arrived && rows.length < messages.length) {
        final at = rows.indexWhere((m) => m.seq == 0 || m.seq > saved.seq);
        rows.insert(at < 0 ? rows.length : at, saved);
      }
      messages = rows;
    }
  }

  /// Its removed picture or video was appealed: it says so, and can't be appealed again.
  void appealed(ChatMessage failed) {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    failed
      ..appealId = null
      ..failReason = 'appeal sent. If it’s let through, you’ll get an email and can try again.';
    notifyListeners();
  }

  void discard(ChatMessage failed) {
    final tag = failed.sendTag;
    if (tag != null) {
      _sending.remove(tag);
      api.forgetSend(channelId, tag);
    }
    for (final part in [failed, ...failed.more]) {
      part.outgoing?.discard();
    }
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    messages = [...messages]..remove(failed);
    notifyListeners();
  }

  /// Tells the others you're typing, at most every few seconds; [typing] false when the box is cleared.
  void typingChanged(bool typingNow) {
    if (typingNow) clearUnread();
    final since = DateTime.now().difference(_typingSent);
    if (typingNow && since < const Duration(seconds: 3)) return;
    if (!typingNow && _typingSent.millisecondsSinceEpoch == 0) return;
    _typingSent = typingNow ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(0);
    unawaited(api.setTyping(channelId, typingNow).catchError((Object _) {}));
  }

  /// [message] as the chat has it now: a refresh while its menu, its reactions or an edit was open replaced it.
  ChatMessage _shown(ChatMessage message) => messageById(message.id, message.seq) ?? message;

  /// Several reactions each: picking one you already have takes just that one off; your others stay.
  Future<void> react(ChatMessage message, String emoji) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    message = _shown(message);
    final before = message.reactions;
    final taking = message.myReactions.contains(emoji);
    final next = <Reaction>[];
    for (final r in message.reactions) {
      if (r.emoji != emoji) {
        next.add(r);
      } else if (taking) {
        final users = r.users.toList()..remove(myName);
        if (users.isNotEmpty) next.add(Reaction(r.emoji, users));
      } else {
        next.add(Reaction(r.emoji, [...r.users, myName], mine: true));
      }
    }
    if (!taking && !next.any((r) => r.emoji == emoji)) next.add(Reaction(emoji, [myName], mine: true));
    message.reactions = next;
    notifyListeners();
    try {
      await api.react(message.id, emoji);
    } catch (e) {
      message.reactions = before;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> edit(ChatMessage message, String text) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    message = _shown(message);
    final before = (message.text, message.editedAt);
    final words = text.trim();
    // Only a message with a picture, video or file can be left without words (one with only words is deleted).
    if ((words.isEmpty && message.attachmentPreview.isEmpty) || words == message.text) return;
    message
      ..text = words
      ..editedAt = DateTime.now();
    notifyListeners();
    try {
      await api.editMessage(message.id, words, channelId: channelId);
    } catch (e) {
      message
        ..text = before.$1
        ..editedAt = before.$2;
      notifyListeners();
      rethrow;
    }
  }

  /// Pins or unpins [message]; shown at once, put back if it fails.
  Future<void> setPinned(ChatMessage message, bool pinned) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    message = _shown(message);
    message.pinned = pinned;
    notifyListeners();
    try {
      await api.pin(message.id, pinned);
    } catch (e) {
      message.pinned = !pinned;
      notifyListeners();
      rethrow;
    }
  }

  /// Starts a poll here; it shows once the server has it (a poll has no words to show while it's sending).
  Future<void> sendPoll({
    required String question,
    required List<String> options,
    bool multi = false,
    Duration? duration,
  }) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    final sent = await api.createPoll(
      channelId,
      question: question,
      options: options,
      multi: multi,
      duration: duration,
    );
    if (_closed || messages.any((m) => m.id == sent.id)) return;
    // In order: before any newer message that already came in, and before your messages still sending.
    messages = [
      ...messages.where((m) => m.seq > 0 && m.seq < sent.seq),
      sent,
      ...messages.where((m) => m.seq > sent.seq),
      ...messages.where((m) => m.seq == 0),
    ];
    notifyListeners();
  }

  /// Your picks on polls whose vote is still on its way (message id → option indexes), and the poll as the server
  /// last gave it. While one is there, the poll shows your picks over the server's counts, whatever comes in
  /// meanwhile (the vote's own answers, the channel's refreshes), so quick taps don't flip back and forth.
  final _wantedVotes = <String, List<int>>{};
  final _serverPolls = <String, Poll>{};

  /// [poll] with your picks set to [picked]: the counts moved to match.
  static Poll _withPicks(Poll poll, List<int> picked) {
    final counts = CoreOp.poll.numbers([
      poll.voters,
      picked.isNotEmpty ? 1 : 0,
      for (final (i, o) in poll.options.indexed) ...[o.votes, o.mine ? 1 : 0, picked.contains(i) ? 1 : 0],
    ]);
    final hadVote = counts == null && poll.options.any((o) => o.mine);
    return Poll(
      question: poll.question,
      multi: poll.multi,
      ended: poll.ended,
      endsAt: poll.endsAt,
      voters:
          counts?[0] ?? poll.voters + (hadVote && picked.isEmpty ? -1 : 0) + (!hadVote && picked.isNotEmpty ? 1 : 0),
      options: [
        for (final (i, o) in poll.options.indexed)
          PollOption(
            text: o.text,
            votes: counts?[i + 1] ?? o.votes - (o.mine ? 1 : 0) + (picked.contains(i) ? 1 : 0),
            mine: picked.contains(i),
          ),
      ],
    );
  }

  /// Votes [option] on [message]'s poll: picks it (instead of your earlier pick, unless several answers are
  /// allowed) or, picked already, takes it back. Shown at once, put back if it fails. Votes on one poll go one at a
  /// time, the newest picks last, so the server ends up with what you see.
  Future<void> votePoll(ChatMessage message, int option) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    final id = message.id;
    final shown = _shown(message);
    final poll = shown.poll;
    if (poll == null || poll.isOver) return;
    final mine = [for (final (i, o) in poll.options.indexed) if (o.mine) i];
    final picked = mine.contains(option) ? ([...mine]..remove(option)) : (poll.multi ? [...mine, option] : [option]);
    final sending = _wantedVotes.containsKey(id);
    _serverPolls.putIfAbsent(id, () => poll);
    _wantedVotes[id] = picked;
    shown.poll = _withPicks(_serverPolls[id]!, picked);
    notifyListeners();
    if (sending) return; // the vote on its way sends these picks next
    try {
      while (!_closed) {
        final sent = _wantedVotes[id]!;
        final answer = await api.votePoll(id, sent);
        if (answer != null) _serverPolls[id] = answer;
        if (identical(_wantedVotes[id], sent)) break;
      }
      final server = _serverPolls[id];
      final current = messageById(id, message.seq);
      if (server != null && current != null) current.poll = server;
    } catch (e) {
      final current = messageById(id, message.seq);
      if (current != null) current.poll = _serverPolls[id];
      rethrow;
    } finally {
      _wantedVotes.remove(id);
      _serverPolls.remove(id);
      _lastPage = null; // the server's next answer is applied even if it looks the same as before
      if (!_closed) notifyListeners();
    }
  }

  /// Ends [message]'s poll now.
  Future<void> endPoll(ChatMessage message) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    final ended = await api.endPoll(message.id);
    if (_closed) return;
    if (ended != null) _shown(message).poll = ended;
    notifyListeners();
  }

  Future<void> delete(ChatMessage message, {required bool forEveryone}) async {
    if (!active) return;
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    await api.deleteMessage(message.id, forEveryone: forEveryone);
    if (!_sameSession) return;
    // Gone from the chat, for you and (for everyone) everyone else.
    messages = [...messages]..removeWhere((m) => m.id == message.id);
    ChatCache.forget(channelId);
    notifyListeners();
  }

  /// Under your newest message: who has seen it.
  String? receiptFor(ChatMessage message) {
    if (message.pending) return 'Sending…';
    if (message.failed) return null;
    var count = 0;
    final names = <String>[];
    for (final reader in reads) {
      if (reader.seq < message.seq) continue;
      if (members == 2) return readAtLabel(reader.at);
      count++;
      if (members > 2 && count >= members - 1) return 'Seen by everyone';
      if (count <= 3) names.add(shownName(reader.username));
    }
    if (count == 0) return 'Sent';
    if (count > 3) return 'Seen by $count people';
    return 'Seen by ${names.join(', ')}';
  }

  /// Everyone who has read up to [message] (yourself not counted), the latest readers first.
  List<ReadMark> seenBy(ChatMessage message) {
    if (message.pending || message.failed) return const [];
    return [for (final r in reads) if (r.seq >= message.seq) r]..sort((a, b) {
      final x = a.at, y = b.at;
      if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
      return y.compareTo(x);
    });
  }

  /// Whether [at] was on the day before [now]'s. By the calendar, as a day is an hour longer or shorter when the clocks
  /// change (24 hours back is then sometimes the same day, or two days before).
  static bool wasYesterday(DateTime at, DateTime now) {
    final day = DateTime(now.year, now.month, now.day - 1);
    return at.year == day.year && at.month == day.month && at.day == day.day;
  }

  /// "Read 22:15", "Read yesterday 22:15", "Read 3 Dec, 22:15" ("Read" without a time).
  static String readAtLabel(DateTime? at) {
    if (at == null) return 'Read';
    String two(int n) => n.toString().padLeft(2, '0');
    final clock = '${two(at.hour)}:${two(at.minute)}';
    final now = DateTime.now();
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    if (sameDay(at, now)) return 'Read $clock';
    if (wasYesterday(at, now)) return 'Read yesterday $clock';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return 'Read ${at.day} ${months[at.month - 1]}${at.year == now.year ? '' : ' ${at.year}'}, $clock';
  }

  // Sending, reacting and loading older messages finish after an await: the chat may have been closed (another one
  // opened) by then.
  @override
  void notifyListeners() {
    rowsTurn++;
    if (!_closed) super.notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    if (identical(_open[_key], this)) _open.remove(_key);
    final unsent = messages.sublist(_pendingStart);
    if (unsent.isNotEmpty && _sameSession && !unavailable) (_unsent[_key] ??= []).addAll(unsent);
    _retry?.cancel();
    _sendRetry?.cancel();
    _focusTimer?.cancel();
    _receipts.dispose();
    _typing.dispose();
    live?.unfollow('channel:$channelId');
    // A slow refresh or upload can outlive the view. Drop its history now
    // without mutating a previous frame's list or cancelling queued sends.
    messages = [];
    reads = [];
    _lastPage = null;
    _rowIds.clear();
    if (_typingSent.millisecondsSinceEpoch != 0 && api.token == _session) {
      unawaited(api.setTyping(channelId, false).catchError((Object _) {}));
    }
    super.dispose();
  }
}

/// The newest messages of the chats opened lately, kept on this device, so a chat shows straight away when the app
/// starts (the server's newest arrive a moment later and replace them).
class ChatCache {
  static SharedPreferences? prefs;

  /// Where the apps keep them. The website, which has none, keeps them in [prefs].
  static ChatFiles? files;
  static const _chats = 20; // how many chats are kept
  static const _messages = 40; // how many messages of each
  static final _timers = <String, Timer>{};
  // Keep a few decoded snapshots for quick switches. Always create fresh
  // ChatMessage objects on read so optimistic edits stay local to their chat.
  static final _recent = <String, Map<String, dynamic>>{};
  static final _pending = <String, Map<String, dynamic>>{};

  /// Drop only decoded history on memory pressure. Pending writes must survive.
  static void trimMemory() => _recent.clear();

  static void _remember(String id, Map<String, dynamic> page) {
    _recent.remove(id);
    _recent[id] = page;
    if (_recent.length > 4) _recent.remove(_recent.keys.first);
  }

  static Map<String, dynamic>? read(String channelId) {
    final cached = _pending[channelId] ?? _recent[channelId];
    if (cached != null) {
      if (!_pending.containsKey(channelId)) _remember(channelId, cached);
      return cached;
    }
    // In the apps too, until [moveOld] has moved it.
    final text = files?.read(channelId) ?? prefs?.getString('chatCache.$channelId');
    if (text == null) return null;
    try {
      final page = jsonDecode(text) as Map<String, dynamic>;
      _remember(channelId, page);
      return page;
    } catch (_) {
      return null;
    }
  }

  static void forget(String channelId) {
    _timers.remove(channelId)?.cancel();
    _pending.remove(channelId);
    _recent.remove(channelId);
    ChannelChat._unsent.removeWhere((key, _) => key.$3 == channelId);
    files?.forget(channelId);
    final p = prefs;
    if (p != null && p.containsKey('chatCache.$channelId')) unawaited(p.remove('chatCache.$channelId'));
  }

  /// Keeps [page]; written a few seconds later, and once for a burst of changes.
  static void write(String channelId, Map<String, dynamic> page) {
    final p = prefs;
    if (p == null) return;
    _timers.remove(channelId)?.cancel();
    final messages = page['messages'] as List? ?? const [];
    _pending[channelId] = {
      ...page,
      'messages': messages.length > _messages ? messages.sublist(messages.length - _messages) : messages,
      'more': page['more'] == true || messages.length > _messages,
      'typing': const <String>[],
    };
    _recent.remove(channelId);
    _timers[channelId] = Timer(const Duration(seconds: 3), () {
      _timers.remove(channelId);
      final kept = _pending.remove(channelId)!;
      _remember(channelId, kept);
      final store = files;
      if (store != null) {
        unawaited(store.write(channelId, jsonEncode(kept), keep: _chats));
        return;
      }
      final before = p.getStringList('chatCache.order') ?? const <String>[];
      final order = [for (final id in before) if (id != channelId) id, channelId];
      while (order.length > _chats) {
        final oldest = order.removeAt(0);
        _recent.remove(oldest);
        unawaited(p.remove('chatCache.$oldest'));
      }
      // The same chat again leaves the order as it was: one write, not two.
      if (!listEquals(order, before)) unawaited(p.setStringList('chatCache.order', order));
      unawaited(p.setString('chatCache.$channelId', jsonEncode(kept)));
    });
  }

  static Timer? _moving;

  /// Moves the chats an older version of the app kept in the settings to files. One at a time with a pause between
  /// them, as on Windows each one taken out writes the whole settings file again. An app closed halfway goes on
  /// next time.
  static void moveOld({Duration wait = const Duration(seconds: 10)}) {
    final p = prefs, store = files;
    if (p == null || store == null) return;
    _moving?.cancel();
    if (!p.getKeys().any((key) => key.startsWith('chatCache.'))) return;
    late final Timer turn;
    turn = _moving = Timer(wait, () async {
      final order = p.getStringList('chatCache.order') ?? const <String>[];
      final key = p.getKeys().where((key) => key.startsWith('chatCache.') && key != 'chatCache.order').firstOrNull;
      final text = key == null ? null : p.getString(key);
      if (text != null) {
        final id = key!.substring('chatCache.'.length);
        // Dated long ago, in the order they were in, so they go before the ones written since.
        final at = DateTime(2020).add(Duration(minutes: order.indexOf(id) + 1));
        if (!_pending.containsKey(id) && !store.has(id)) await store.write(id, text, keep: _chats, at: at);
      }
      if (_moving != turn) return; // signed out meanwhile
      await p.remove(key ?? 'chatCache.order');
      if (_moving == turn) moveOld(wait: const Duration(seconds: 2));
    });
  }

  /// Forgets every kept chat (signing out).
  static void clear() {
    // A write still waiting would put a chat back after it was cleared (after signing out, the last account's).
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _pending.clear();
    _recent.clear();
    ChannelChat._unsent.clear();
    _moving?.cancel();
    _moving = null;
    files?.clear();
    final p = prefs;
    if (p == null) return;
    MessageOutbox.clear(p);
    ChatPlaces.instance.clear(p);
    for (final key in p.getKeys().where((key) => key.startsWith('chatCache.')).toList()) {
      unawaited(p.remove(key));
    }
  }
}
