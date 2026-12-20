import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:destinova/api.dart';
import 'package:destinova/message_history.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_test/flutter_test.dart';

ChatMessage _message(int i) => ChatMessage(
  id: 'm$i',
  userId: 'u',
  username: 'name',
  seq: i,
  text: 'message $i',
  mine: false,
  at: DateTime.fromMillisecondsSinceEpoch(i * 1000),
);

void main() {
  test('plain rows, late edits, failures and attachments keep independent state', () {
    final a = _message(1);
    final b = _message(2);
    expect(a.replyPing, isTrue);
    expect([a.mine, a.deleted, a.pending, a.failed, a.pinned], everyElement(isFalse));
    expect([a.more, a.reactions], everyElement(isEmpty));
    a
      ..pending = true
      ..failed = true
      ..deleted = true
      ..pinned = true
      ..replyPing = false
      ..editedAt = b.at
      ..appealId = 'appeal'
      ..failReason = 'failed'
      ..picture = ChatPicture('p', 12, 14)
      ..more = [a.part(picture: ChatPicture('v', 20, 24, video: true))]
      ..poll = Poll(question: 'pick', options: []);
    expect([a.pending, a.failed, a.deleted, a.pinned], everyElement(isTrue));
    expect(a.replyPing, isFalse);
    expect(a.hasPicture, isTrue);
    expect(a.more.single.hasVideo, isTrue);
    expect(a.poll?.question, 'pick');
    expect([a.failReason, a.appealId], ['failed', 'appeal']);
    a
      ..deleted = false
      ..failed = false
      ..picture = null
      ..more = []
      ..file = ChatFile('file', 'note.txt', 10)
      ..poll = null
      ..replyPing = true;
    expect([a.pending, a.pinned, a.replyPing, a.hasFile], everyElement(isTrue));
    expect([a.deleted, a.failed, a.hasPicture, a.hasVoice], everyElement(isFalse));
    expect(a.editedAt, b.at);
    a
      ..file = null
      ..voice = ChatVoice('recording', const Duration(seconds: 1), [1, 2]);
    expect(a.hasVoice, isTrue);
    expect(a.hasFile, isFalse);
    expect([b.failReason, b.appealId, b.voice, b.file, b.poll, b.picture, b.editedAt], everyElement(isNull));
    expect(b.more, isEmpty);
    final outgoing = OutgoingPicture(Uint8List(4), 'image/png', 1, 1);
    expect(b.part(outgoing: outgoing).outgoing, same(outgoing));
  });

  test('paging keeps sender renames, flags, notices and album parts intact', () {
    final data = jsonDecode(jsonEncode({
      'channel': {'kind': 'server', 'name': 'Room'},
      'messages': [
        for (var i = 1; i <= 3; i++)
          {
            'id': 'message$i',
            'seq': i,
            'userId': 'some-user',
            'username': i == 3 ? 'renamed#0001' : 'person#0001',
            'at': i * 1000,
            if (i == 1) ...{
              'mine': true,
              'forwarded': true,
              'replyPing': false,
              'noEmbeds': true,
              'pinned': true,
              'pingedMe': true,
              'editedAt': 3000,
              'picture': {'id': 'photo', 'width': 42, 'height': 42},
              'more': [
                {'video': {'id': 'clip', 'width': 60, 'height': 40}},
              ],
            },
            if (i == 2) ...{'kind': 'pin', 'aboutId': 'message1'},
          },
      ],
    })) as Map<String, dynamic>;
    final rows = ChannelPage.fromJson(data).messages;
    final a = rows.first;
    expect([a.mine, a.forwarded, a.noEmbeds, a.pinned, a.pingedMe], everyElement(isTrue));
    expect(a.replyPing, isFalse);
    a.pinned = false;
    expect([a.mine, a.forwarded, a.noEmbeds, a.pingedMe], everyElement(isTrue));
    expect(a.editedAt?.millisecondsSinceEpoch, 3000);
    expect(a.more.single.hasVideo, isTrue);
    expect(a.more.single.userId, a.userId);
    expect(a.userId, same(rows.last.userId));
    expect(a.username, same(rows[1].username));
    expect(rows.last.username, 'renamed#0001');
    expect(rows[1].kind, 'pin');
    expect(rows[1].aboutId, a.id);
    expect(rows.last.kind, isNull);
    expect(rows.last.replyPing, isTrue);
    expect(ChatMessage.fromJson((data['messages'] as List).first as Map<String, dynamic>).pinned, isTrue);
  });

  test('an arrival reuses the older history and never changes earlier lists', () {
    final original = List.generate(20000, _message);
    final a = replaceMessageTail(original, 19950, [_message(20000)]);
    final b = replaceMessageTail(a, 19850, [_message(20001)]);
    final c = replaceMessageTail(b, b.length, [_message(20002)]);
    final shared = sharedMessagePrefix(a, c);
    expect(shared, inInclusiveRange(19723, 19850));
    expect(c[19849], same(original[19849]));
    expect(c[19850].seq, 20001);
    expect(a[19850], same(original[19850]));
    c[0] = _message(-1);
    expect(sharedMessagePrefix(a, c), 0);
    expect(a.first, same(original.first));
    expect(b.first, same(original.first));
    expect(c.first.seq, -1);
    expect(c.last.seq, 20002);
    expect(() => c[-1], throwsRangeError);
    expect(() => b[b.length], throwsRangeError);
  });

  test('refresh and locate a replaced page of 50 in 20000 messages', () {
    const keep = 19950;
    final original = List.generate(20000, _message);
    final tail = original.sublist(keep);
    final paged = replaceMessageTail(original, keep, tail);
    final incoming = List.generate(50, (i) => _message(keep + i + 1));
    // A single update can take less than one browser timer tick.
    const batch = kIsWeb ? 32 : 1;
    final flatTimes = <int>[], pagedTimes = <int>[];

    // Same new page, separate old snapshots. Exclude network, decoding,
    // rendering and the one-time conversion from a flat history.
    void sample(bool useBlocks, int round) {
      final old = useBlocks ? paged : original;
      var next = old;
      var matches = 0;
      final watch = Stopwatch()..start();
      for (var iteration = 0; iteration < batch; iteration++) {
        next = useBlocks
            ? replaceMessageTail(old, keep, incoming)
            : (List<ChatMessage>.filled(20000, old.first, growable: true)
                ..setRange(0, keep, old)
                ..setRange(keep, 20000, incoming));
        var common = useBlocks ? sharedMessagePrefix(old, next) : 0;
        while (common < old.length && identical(old[common], next[common])) {
          common++;
        }
        matches += common;
      }
      watch.stop();
      expect(matches, keep * batch);
      expect(next.last, same(incoming.last));
      expect(old.last, same(tail.last));
      if (round >= 10) (useBlocks ? pagedTimes : flatTimes).add(watch.elapsedMicroseconds);
    }

    for (var i = 0; i < 41; i++) {
      sample(i.isEven, i);
      sample(i.isOdd, i);
    }
    flatTimes.sort();
    pagedTimes.sort();
    String median(List<int> times) =>
        times[15] == 0 ? 'below timer resolution' : (times[15] / batch).toStringAsFixed(1);
    debugPrint(
      'Page refresh and prefix check, median microseconds per update (batch $batch). '
      'Flat ${median(flatTimes)}, blocks ${median(pagedTimes)}.',
    );
  });

  test('refreshes agree with ordinary mutable lists at block and short-chat boundaries', () {
    final random = Random(9348);
    List<ChatMessage> actual = List.generate(512, _message);
    var expected = List.of(actual);
    for (var i = 0; i < 160; i++) {
      final keep = max(0, actual.length - random.nextInt(90));
      final tail = List.generate(random.nextInt(110), (n) => _message(i * 110 + n));
      final previous = actual;
      actual = replaceMessageTail(actual, keep, tail);
      final shared = sharedMessagePrefix(previous, actual);
      expect(shared, lessThanOrEqualTo(keep));
      expect(previous, expected);
      expected = [...expected.take(keep), ...tail];
      expect(actual, expected);
    }
    final row = _message(-1);
    for (final list in [actual, expected]) {
      list
        ..add(row)
        ..addAll([row, row])
        ..insert(0, row)
        ..insertAll(1, [row])
        ..replaceRange(2, 4, [row])
        ..removeAt(3)
        ..removeLast();
    }
    expect(actual, expected);
  });
}
