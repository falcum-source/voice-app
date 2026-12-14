// An open text channel: its messages, kept live by asking the server to hold each request until something changes.
// Sending, reacting, editing and deleting show at once and are saved behind; a failure puts things back.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'live.dart';
import 'pictures.dart';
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
  }) {
    // The messages kept from last time show at once; the server's newest replace them as soon as they arrive.
    final kept = ChatCache.read(channelId);
    if (kept != null) {
      try {
        _apply(ChannelPage.fromJson(kept), fromCache: true);
      } catch (_) {
        ChatCache.forget(channelId);
      }
    }
    if (live != null) {
      live!.follow('channel:$channelId', _refresh);
    } else {
      unawaited(_follow());
    }
  }

  final Api api;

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

  List<ChatMessage> messages = [];
  List<ReadMark> reads = [];
  List<String> typing = [];
  int members = 0;
  bool more = false;
  bool loaded = false;
  bool loadingOlder = false;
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

  /// False while the chat isn't on screen (app in the background), so arriving messages stay unread.
  bool visible = true;

  /// How far you had read when the chat opened (null until the server's first page says, or from a server too old to
  /// say). The chat is marked read as soon as it shows, so this is kept from before that: the "New messages" line
  /// stays above the first message you hadn't seen for as long as the chat is open.
  int? openedReadSeq;

  /// The newest message when the chat opened: ones arriving while you're in the chat aren't counted as new.
  int _openedNewestSeq = 0;

  /// Once you start typing (or send) in the chat, the "New messages" line goes: you've caught up.
  void clearUnread() {
    if (_openedNewestSeq == 0) return;
    _openedNewestSeq = 0;
    notifyListeners();
  }

  bool _unseen(ChatMessage m) =>
      openedReadSeq != null && m.seq > openedReadSeq! && m.seq <= _openedNewestSeq && !m.mine && !m.deleted;

  bool get _mayHaveUnread => openedReadSeq != null && _openedNewestSeq > openedReadSeq!;

  /// The unread messages loaded so far (your own never count).
  int get unreadCount => _mayHaveUnread ? messages.where(_unseen).length : 0;

  /// Whether every unread message is loaded, so [firstUnread] is really the first (else older pages are needed).
  bool get unreadAllLoaded {
    if (!more) return true;
    final oldest = messages.where((m) => m.seq > 0).firstOrNull;
    return oldest != null && openedReadSeq != null && oldest.seq <= openedReadSeq! + 1;
  }

  /// The first message you hadn't read when the chat opened, once it's loaded; null when there was none.
  ChatMessage? get firstUnread => _mayHaveUnread && unreadAllLoaded ? messages.where(_unseen).firstOrNull : null;

  String? _mark;
  String? _lastPage; // the newest page from the server as last applied
  bool _closed = false;
  int _readSent = 0;
  DateTime _typingSent = DateTime.fromMillisecondsSinceEpoch(0);
  int _tempIds = 0;

  /// Fetches the newest page, for [live]: gives its mark (null once the channel is gone or closed).
  Future<String?> _refresh() async {
    if (_closed) return null;
    try {
      final page = await api.messages(channelId);
      if (_closed) return null;
      _apply(page);
      if (error != null) {
        error = null;
        notifyListeners();
      }
      return page.mark;
    } on ApiException catch (e) {
      if (_closed) return null;
      if (e.status == 404) {
        error = 'This channel was deleted.';
        live?.unfollow('channel:$channelId');
      } else if (loaded) {
        error = 'Reconnecting…';
      }
      notifyListeners();
      return null;
    }
  }

  /// Keeps asking for the next change for as long as the channel is open.
  Future<void> _follow() async {
    var failures = 0;
    while (!_closed) {
      try {
        final page = await api.messages(channelId, mark: _mark);
        if (_closed) return;
        _apply(page);
        failures = 0;
        error = null;
      } on ApiException catch (e) {
        if (_closed) return;
        if (e.status == 404) {
          error = 'This channel was deleted.';
          notifyListeners();
          return;
        }
        failures++;
        if (failures > 1 && loaded) {
          error = 'Reconnecting…';
          notifyListeners();
        }
        await Future<void>.delayed(Duration(seconds: failures < 3 ? 2 : 5));
      }
    }
  }

  void _apply(ChannelPage page, {bool fromCache = false}) {
    // The check every 25 seconds mostly finds nothing new: then nothing changes, nothing is saved and nothing is
    // redrawn (each redraw rebuilds the whole chat).
    if (!fromCache && page.raw != null) {
      final text = page.serverText ?? jsonEncode(page.raw);
      if (loaded && text == _lastPage) {
        _mark = page.mark;
        return;
      }
      _lastPage = text;
    }
    channelName = page.name;
    kind = page.kind;
    chatId = page.chatId ?? chatId;
    // Kept messages may be out of date: the first request to the server answers at once instead of waiting for a
    // change.
    _mark = fromCache ? null : page.mark;
    if (!fromCache && page.raw != null) ChatCache.write(channelId, page.raw!);
    // The first page from the server (not the one kept on the device, which may be out of date) says how far you had
    // read; taken before markRead below moves it on.
    if (!fromCache && openedReadSeq == null && page.readSeq != null) {
      openedReadSeq = page.readSeq;
      _openedNewestSeq = page.messages.lastOrNull?.seq ?? 0;
    }
    reads = page.reads;
    typing = page.typing;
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
    // The newest page replaces what it covers; older pages already loaded above it stay.
    final oldest = page.messages.isEmpty ? null : page.messages.first.seq;
    final merged = <ChatMessage>[];
    final pending = <ChatMessage>[];
    for (final m in messages) {
      if (m.seq == 0) {
        pending.add(m);
      } else if (loaded && oldest != null && m.seq > 0 && m.seq < oldest) {
        merged.add(m);
      }
    }
    // A poll you're voting on keeps showing your picks until the vote is through.
    for (final m in page.messages) {
      final wanted = _wantedVotes[m.id];
      final poll = m.poll;
      if (wanted == null || poll == null) continue;
      _serverPolls[m.id] = poll;
      m.poll = _withPicks(poll, wanted);
    }
    messages = merged
      ..addAll(page.messages.where((m) => !m.deleted))
      ..addAll(pending);
    if (!loaded) more = page.more;
    loaded = true;
    notifyListeners();
    if (!fromCache) markRead();
  }

  /// Tells the server you've seen the newest message, when the chat is in view.
  void markRead() {
    if (!visible || _closed) return;
    final newest = messages.reversed.where((m) => m.seq > 0).firstOrNull?.seq ?? 0;
    if (newest <= _readSent) return;
    _readSent = newest;
    unawaited(api.markRead(channelId, newest).catchError((Object _) {}));
  }

  /// When loading older messages last failed: they aren't asked for again by themselves for a while after.
  DateTime? _olderFailed;

  /// Loads the page of messages before the oldest one shown. [auto]: asked for because the top of the chat came into
  /// view rather than by scrolling, so not again straight after a failure.
  Future<void> loadOlder({bool auto = false}) async {
    if (loadingOlder || !more || !loaded) return;
    if (auto && _olderFailed != null && DateTime.now().difference(_olderFailed!) < const Duration(minutes: 1)) return;
    final first = messages.where((m) => m.seq > 0).firstOrNull;
    if (first == null) return;
    loadingOlder = true;
    notifyListeners();
    try {
      final page = await api.messages(channelId, before: first.seq);
      final have = messages.map((m) => m.id).toSet();
      messages = [...page.messages.where((m) => !have.contains(m.id) && !m.deleted), ...messages];
      more = page.more;
      _olderFailed = null;
    } catch (_) {
      // Tried again on the next scroll.
      _olderFailed = DateTime.now();
    } finally {
      loadingOlder = false;
      notifyListeners();
    }
  }

  /// Loads older pages until the first unread message is there ([pages] at most, so a channel never read before
  /// doesn't load its whole history). True once it's loaded.
  Future<bool> loadUnread({int pages = 20}) async {
    for (var i = 0; i < pages && !unreadAllLoaded && !_closed; i++) {
      // Another load (from scrolling) is already going: wait for it rather than asking twice.
      while (loadingOlder && !_closed) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (unreadAllLoaded) break;
      final before = messages.length;
      await loadOlder();
      if (messages.length == before && _olderFailed != null) return false;
    }
    return unreadAllLoaded;
  }

  /// A message to bring into view and light up for a moment (a search result picked); the chat view scrolls to it.
  String? focusId;
  Timer? _focusTimer;

  /// Counts up each time a message is focused, so focusing the same one again scrolls to it again.
  int focusTurn = 0;

  /// Loads older pages until message [id] (sent as [seq]) is in, then sets [focusId] to it. Gives up after 40 pages
  /// (2000 messages back), so a very old result doesn't load the whole channel; false when it wasn't reached.
  /// Without [seq] (a reply from an older server) it just pages back until it finds it, within the same limit.
  Future<bool> focusOn(String id, int? seq) async {
    // A channel just opened waits for its first page.
    for (var i = 0; i < 100 && !loaded && !_closed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    var pages = 0;
    while (!_closed) {
      if (messages.any((m) => m.id == id)) {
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
        await Future<void>.delayed(const Duration(milliseconds: 100));
        continue;
      }
      final before = messages.length;
      await loadOlder();
      pages++;
      if (messages.length == before && _olderFailed != null) return false;
    }
    return false;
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
  }) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    final words = text.trim();
    if (words.isEmpty && picture == null && file == null) return;
    clearUnread();
    final temp = ChatMessage(
      id: 'pending-${_tempIds++}',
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
    messages = [...messages, temp];
    notifyListeners();
    await _deliver(temp, replyTo?.id);
  }

  Future<void> retry(ChatMessage failed) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    failed
      ..failed = false
      ..failReason = null
      ..appealId = null
      ..pending = true;
    notifyListeners();
    await _deliver(failed, failed.replyTo?.id);
  }

  Future<void> _deliver(ChatMessage temp, String? replyId) async {
    _typingSent = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      // The picture goes up first (once: trying again reuses it), then the message that shows it.
      final outgoing = temp.outgoing;
      if (outgoing != null && temp.picture == null) temp.picture = await api.uploadPicture(channelId, outgoing);
      // The rest of an album the same way, each once.
      for (final part in temp.more) {
        if (part.outgoing != null && part.picture == null) part.picture = await api.uploadPicture(channelId, part.outgoing!);
      }
      // A file or voice message the same way.
      final outgoingFile = temp.outgoingFile;
      if (outgoingFile != null && temp.file == null && temp.voice == null) {
        final (file, voice) = await api.uploadFile(channelId, outgoingFile);
        temp
          ..file = file
          ..voice = voice;
      }
      final saved = await api.sendMessage(
        channelId,
        temp.text,
        replyTo: replyId,
        replyPing: temp.replyPing,
        pictureId: temp.picture?.id ?? temp.file?.id ?? temp.voice?.id,
        morePictureIds: [for (final part in temp.more) part.picture!.id],
        fallback: outgoingFile?.fallback,
      );
      // Your voice message plays without downloading it again.
      if (outgoingFile != null && outgoingFile.voice && saved.voice != null) {
        VoicePlayer.instance.keep(saved.voice!.id, outgoingFile.bytes);
      }
      // Kept here, so they show (or play) without downloading them again.
      for (final (sent, picture) in [
        (outgoing, saved.picture),
        for (final part in temp.more) (part.outgoing, part.picture),
      ]) {
        if (sent == null || picture == null) continue;
        if (sent.video) {
          unawaited(keepVideo(picture.id, sent.bytes));
        } else {
          Pictures.instance.put(picture.id, sent.bytes);
        }
      }
      final arrived = messages.any((m) => m.id == saved.id);
      messages = [
        for (final m in messages)
          if (m.id == temp.id) ...[if (!arrived) saved] else m,
      ];
      // Still-sending ones stay at the bottom.
      messages.sort((a, b) => a.seq == 0 || b.seq == 0 ? (a.seq == 0 ? 1 : 0) - (b.seq == 0 ? 1 : 0) : a.seq.compareTo(b.seq));
      _readSent = saved.seq > _readSent ? saved.seq : _readSent;
      // Slow mode: the wait starts now (the server's next page says the same).
      if (slowMode > 0 && !slowModeExempt) slowModeUntil = DateTime.now().add(Duration(seconds: slowMode));
    } catch (e) {
      temp
        ..pending = false
        ..failed = true
        // Refused (not just unreachable): the server's words say why, e.g. slow mode or the word filter.
        ..failReason = e is ApiException && e.status >= 400 && e.status < 500 && e.status != 401 ? e.message : null
        ..appealId = e is ApiException ? e.appeal : null;
    }
    notifyListeners();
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

  /// Several reactions each: picking one you already have takes just that one off; your others stay.
  Future<void> react(ChatMessage message, String emoji) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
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
    final before = (message.text, message.editedAt);
    final words = text.trim();
    if (words.isEmpty || words == message.text) return;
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
    final hadVote = poll.options.any((o) => o.mine);
    return Poll(
      question: poll.question,
      multi: poll.multi,
      ended: poll.ended,
      endsAt: poll.endsAt,
      voters: poll.voters + (hadVote && picked.isEmpty ? -1 : 0) + (!hadVote && picked.isNotEmpty ? 1 : 0),
      options: [
        for (final (i, o) in poll.options.indexed)
          PollOption(
            text: o.text,
            votes: o.votes - (o.mine ? 1 : 0) + (picked.contains(i) ? 1 : 0),
            mine: picked.contains(i),
          ),
      ],
    );
  }

  /// The message with this id as the chat shows it now (a refresh replaces the message objects).
  ChatMessage? _shown(String id) => messages.where((m) => m.id == id).firstOrNull;

  /// Votes [option] on [message]'s poll: picks it (instead of your earlier pick, unless several answers are
  /// allowed) or, picked already, takes it back. Shown at once, put back if it fails. Votes on one poll go one at a
  /// time, the newest picks last, so the server ends up with what you see.
  Future<void> votePoll(ChatMessage message, int option) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    final id = message.id;
    final shown = _shown(id) ?? message;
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
      final current = _shown(id);
      if (server != null && current != null) current.poll = server;
    } catch (e) {
      final current = _shown(id);
      if (current != null) current.poll = _serverPolls[id];
      rethrow;
    } finally {
      _wantedVotes.remove(id);
      _serverPolls.remove(id);
      if (!_closed) notifyListeners();
    }
  }

  /// Ends [message]'s poll now.
  Future<void> endPoll(ChatMessage message) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    message.poll = await api.endPoll(message.id) ?? message.poll;
    if (!_closed) notifyListeners();
  }

  Future<void> delete(ChatMessage message, {required bool forEveryone}) async {
    _lastPage = null; // the server's next answer is applied even if it looks the same as before
    await api.deleteMessage(message.id, forEveryone: forEveryone);
    // Gone from the chat, for you and (for everyone) everyone else.
    messages = [...messages]..remove(message);
    notifyListeners();
  }

  /// Under your newest message: who has seen it.
  String? receiptFor(ChatMessage message) {
    if (message.pending) return 'Sending…';
    if (message.failed) return null;
    // Large channels show a count. Only resolve display names when they will be shown.
    var count = 0;
    final readers = <ReadMark>[];
    for (final r in reads) {
      if (r.seq < message.seq) continue;
      if (members == 2) return _readAt(r.at);
      if (++count <= 3) readers.add(r);
    }
    if (count == 0) return 'Sent';
    if (members > 2 && count >= members - 1) return 'Seen by everyone';
    if (count > 3) return 'Seen by $count people';
    final seen = readers.map((r) => shownName(r.username));
    return 'Seen by ${seen.join(', ')}';
  }

  static String _readAt(DateTime? at) {
    if (at == null) return 'Read';
    String two(int n) => n.toString().padLeft(2, '0');
    final clock = '${two(at.hour)}:${two(at.minute)}';
    final now = DateTime.now();
    bool sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
    if (sameDay(at, now)) return 'Read $clock';
    if (sameDay(at, now.subtract(const Duration(days: 1)))) return 'Read yesterday $clock';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return 'Read ${at.day} ${months[at.month - 1]}${at.year == now.year ? '' : ' ${at.year}'}, $clock';
  }

  // Sending, reacting and loading older messages finish after an await: the chat may have been closed (another one
  // opened) by then.
  @override
  void notifyListeners() {
    if (!_closed) super.notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _focusTimer?.cancel();
    live?.unfollow('channel:$channelId');
    if (_typingSent.millisecondsSinceEpoch != 0) unawaited(api.setTyping(channelId, false).catchError((Object _) {}));
    super.dispose();
  }
}

/// The newest messages of the chats opened lately, kept on this device, so a chat shows straight away when the app
/// starts (the server's newest arrive a moment later and replace them).
class ChatCache {
  static SharedPreferences? prefs;
  static const _chats = 20; // how many chats are kept
  static const _messages = 40; // how many messages of each
  static final _timers = <String, Timer>{};

  static Map<String, dynamic>? read(String channelId) {
    final text = prefs?.getString('chatCache.$channelId');
    if (text == null) return null;
    try {
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static void forget(String channelId) => unawaited(prefs?.remove('chatCache.$channelId'));

  /// Keeps [page]; written a few seconds later, and once for a burst of changes.
  static void write(String channelId, Map<String, dynamic> page) {
    final p = prefs;
    if (p == null) return;
    _timers.remove(channelId)?.cancel();
    _timers[channelId] = Timer(const Duration(seconds: 3), () {
      _timers.remove(channelId);
      final messages = page['messages'] as List? ?? const [];
      final kept = {
        ...page,
        'messages': messages.length > _messages ? messages.sublist(messages.length - _messages) : messages,
        'more': page['more'] == true || messages.length > _messages,
        'typing': const <String>[],
      };
      // Preferences can rewrite the whole store for each setter. Most changes are in the same open chat.
      final order = p.getStringList('chatCache.order') ?? <String>[];
      if (order.lastOrNull != channelId || order.length > _chats) {
        order.removeWhere((id) => id == channelId);
        order.add(channelId);
        while (order.length > _chats) {
          unawaited(p.remove('chatCache.${order.removeAt(0)}'));
        }
        unawaited(p.setStringList('chatCache.order', order));
      }
      final key = 'chatCache.$channelId';
      final text = jsonEncode(kept);
      if (p.getString(key) != text) unawaited(p.setString(key, text));
    });
  }

  /// Forgets every kept chat (signing out).
  static void clear() {
    // A write still waiting would put a chat back after it was cleared (after signing out, the last account's).
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    final p = prefs;
    if (p == null) return;
    for (final id in p.getStringList('chatCache.order') ?? const <String>[]) {
      unawaited(p.remove('chatCache.$id'));
    }
    unawaited(p.remove('chatCache.order'));
  }
}
