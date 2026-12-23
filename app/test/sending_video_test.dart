@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show AesGcm, SecretBox, SecretKey;
import 'package:destinova/api.dart';
import 'package:destinova/attachment_aes_io.dart';
import 'package:destinova/chat.dart';
import 'package:destinova/live.dart';
import 'package:destinova/picked_files_io.dart';
import 'package:destinova/sending_video_io.dart';
import 'package:destinova/ui/media_to_send.dart';
import 'package:destinova/ui/video_view.dart';
import 'package:destinova/video_source_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

/// A server with the parts of uploading; it writes down what it was sent.
class _Server {
  final log = <String>[];
  final videos = <String, Uint8List>{};
  final _uploads = <String, (String, BytesBuilder)>{};

  /// One from before uploads in pieces.
  bool old = false;

  /// After this many pieces the rest are refused.
  int? stopsAfter;

  /// Waits here with the first piece.
  Completer<void>? reached, go;

  /// The messages it takes, or null: none.
  int? posts = 1 << 30;

  Future<http.Response> handle(http.Request request) async {
    http.Response json(Object? body, [int status = 200]) =>
        http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
    final path = request.url.path;
    if (path == '/api/probe') return http.Response('', 404);
    log.add(
      '${request.method} ${request.url.path}?${request.url.query} ${request.headers['x-story-layers']} '
      '${sha256.convert(request.bodyBytes)}',
    );
    if (path == '/api/uploads') {
      if (old) return json({'error': 'No'}, 404);
      final asked = jsonDecode(request.body) as Map<String, dynamic>;
      final resume = asked['resume'] as String;
      final before = _uploads.entries.where((u) => u.value.$1 == resume).firstOrNull;
      final id = before?.key ?? 'upload-${_uploads.length}';
      final had = (_uploads[id] ??= (resume, BytesBuilder())).$2.toBytes();
      final piece = asked['piece'] as int;
      final proof = BytesBuilder();
      for (var at = 0; at < had.length; at += piece) {
        proof.add(sha256.convert(had.sublist(at, at + piece)).bytes);
      }
      return json({'id': id, 'piece': piece, 'offset': had.length, 'proof': '${sha256.convert(proof.takeBytes())}'});
    }
    if (path.startsWith('/api/uploads/')) {
      if (reached != null && !reached!.isCompleted) reached!.complete();
      await go?.future;
      if (stopsAfter == 0) return json({'error': 'Enough'}, 400);
      final (_, got) = _uploads[path.split('/').last]!;
      // Pieces go up three at once: each waits for the ones before it.
      while (got.length < int.parse(request.url.queryParameters['at']!)) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (stopsAfter == 0) return json({'error': 'Enough'}, 400);
      }
      got.add(request.bodyBytes);
      if (stopsAfter != null) stopsAfter = stopsAfter! - 1;
      return json({});
    }
    if (path.endsWith('/videos')) {
      final upload = request.headers['x-upload'];
      final id = 'video-${videos.length}';
      videos[id] = upload == null ? request.bodyBytes : _uploads.remove(upload)!.$2.takeBytes();
      final enc = request.url.queryParameters['enc'];
      return json({
        'video': {'id': id, 'width': 640, 'height': 360, 'enc': enc == null ? null : int.parse(enc)},
      });
    }
    return json({});
  }
}

class _Api extends Api {
  _Api(this.server) : super('https://sending.invalid', token: 'me');
  final _Server server;

  @override
  Future<ChannelPage> messages(String channelId, {int? before, String? mark}) async => ChannelPage.fromJson({
    'channel': {'kind': 'server', 'name': 'Room'},
    'messages': [],
  });
  @override
  Future<void> markRead(String channelId, int seq) async {}
  @override
  Future<void> setTyping(String channelId, bool typing) async {}

  @override
  Future<ChatMessage> sendMessage(
    String channelId,
    String text, {
    String? sendTag,
    String? replyTo,
    String? pictureId,
    List<String> morePictureIds = const [],
    bool forwarded = false,
    bool replyPing = true,
    String? storyId,
    String? fallback,
  }) async {
    if (server.posts == null) throw ApiException(400, 'Not now');
    return ChatMessage(
      id: 'message-$pictureId',
      seq: 1,
      userId: 'me',
      username: 'me',
      mine: true,
      text: text,
      at: DateTime.now(),
      picture: ChatPicture(pictureId!, 640, 360, video: true),
      sendTag: sendTag,
    );
  }
}

/// Nothing else happens in the chat meanwhile.
class _Quiet extends LiveWatch {
  _Quiet(super.api);
  @override
  void follow(String key, Future<String?> Function() refresh) {}
}

Uint8List _box(String type, List<int> inside, {bool long = false, int? size}) {
  final header = ByteData(long ? 16 : 8);
  final length = size ?? header.lengthInBytes + inside.length;
  header.setUint32(0, long ? 1 : length);
  if (long) header.setUint32(12, length);
  final bytes = header.buffer.asUint8List()..setAll(4, type.codeUnits);
  return Uint8List.fromList([...bytes, ...inside]);
}

/// A movie header with one video track, [width] x [height].
Uint8List _moov(int width, int height) {
  final track = ByteData(84)
    ..setInt32(40, 0x10000)
    ..setInt32(56, 0x10000)
    ..setUint32(76, width << 16)
    ..setUint32(80, height << 16);
  return _box('moov', _box('trak', _box('tkhd', track.buffer.asUint8List())));
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final ftyp = _box('ftyp', 'isom0000'.codeUnits);
  // 3 MB: bigger than what goes up whole, and not a whole number of pieces.
  final movie = Uint8List.fromList([
    ...ftyp,
    ..._box('mdat', List.generate(3 << 20, (i) => (i * 7 + (i >> 12)) & 255)),
    ..._moov(640, 360),
  ]);

  late Directory temporary, chosen;
  late _Server server;
  late _Api api;
  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('sending-test-');
    chosen = await Directory.systemTemp.createTemp('sending-chosen-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => temporary.path);
  });
  tearDownAll(() async {
    await temporary.delete(recursive: true);
    await chosen.delete(recursive: true);
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    api = _Api(server);
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await Future.wait([clearSendingVideos(), clearPlaybackVideos()]);
  });

  List<String> namesIn(String folder) {
    final directory = Directory('${temporary.path}/$folder');
    return directory.existsSync() ? [for (final f in directory.listSync()) f.uri.pathSegments.last] : const [];
  }

  List<String> waiting() => namesIn('destinova-sending');
  Future<XFile> choose([Uint8List? bytes, String name = 'clip.mp4']) async =>
      XFile((await File('${chosen.path}/$name').writeAsBytes(bytes ?? movie)).path);
  // One client for the whole file: the app keeps its own.
  Future<T> online<T>(Future<T> Function() work) =>
      http.runWithClient(work, () => MockClient((request) => _now(request)));
  void serve() => _now = server.handle;
  Future<void> until(bool Function() done) async {
    for (var i = 0; !done(); i++) {
      if (i > 2000) fail('It never happened');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('its size and length are read from its header alone, as with the whole of it', () async {
    final webm = Uint8List.fromList([0x1a, 0x45, 0xdf, 0xa3, ...List.filled(200, 0)]);
    final media = List.filled(5000, 0x74);
    for (final video in [
      movie,
      Uint8List.fromList([...ftyp, ..._moov(1080, 1920), ..._box('mdat', media)]),
      Uint8List.fromList([...ftyp, ..._box('mdat', media, long: true), ..._moov(320, 240)]),
      // The last box says "to the end", one that says more than there is, one with nothing after its media.
      Uint8List.fromList([...ftyp, ..._box('mdat', media), ..._moov(320, 240)..buffer.asByteData().setUint32(0, 0)]),
      Uint8List.fromList([...ftyp, ..._box('free', _moov(64, 48), size: 90000)]),
      Uint8List.fromList([...ftyp, ..._box('mdat', media), ..._box('junk', _moov(64, 48), size: 90000)]),
      Uint8List.fromList([...ftyp, ..._box('mdat', media)]),
      Uint8List.fromList([...ftyp, 0, 0]),
      // One that says it's 12.5 seconds long.
      Uint8List.fromList([
        ...ftyp,
        ..._box('mdat', media),
        ..._box('moov', _box('mvhd', (ByteData(40)..setUint32(12, 600)..setUint32(16, 7500)).buffer.asUint8List())),
      ]),
      webm,
      Uint8List(0),
      Uint8List(40),
    ]) {
      var read = 0;
      final size = await videoSizeIn(video.length, (from, to) async {
        read += to - from;
        return Uint8List.sublistView(video, from, to);
      });
      expect(size, videoSizeOf(video));
      expect(
        await videoLengthIn(video.length, (from, to) async => Uint8List.sublistView(video, from, to)),
        videoLengthOf(video),
      );
      if (identical(video, movie)) expect((size, read < 300), ((640, 360), true));
    }
  });

  test('a chosen video is sent from a file of the app’s own, whatever happens to it meanwhile', () async {
    final picked = await choose();
    final original = File(picked.path);
    final video = await fileToSend(picked);
    expect((video.type, video.width, video.height, video.length), ('video/mp4', 640, 360, movie.length));
    expect(waiting(), hasLength(1));
    await original.writeAsBytes([1, 2, 3]);
    expect(await video.file!.read(), movie);
    expect(await video.file!.read(100, 90000), Uint8List.sublistView(movie, 100, 90000));
    video.discard();
    await until(() => waiting().isEmpty);
    await expectLater(video.file!.read(0, 10), throwsA(isA<ApiException>()));
    expect(original.existsSync(), isTrue);
    // A picture isn't, nor is one too big to send.
    final picture = await fileToSend(await choose(img.encodePng(img.Image(width: 4, height: 4)), 'p.png'));
    expect((picture.video, picture.file, picture.bytes.isEmpty), (false, null, false));
    final long = await File('${chosen.path}/long.mp4').writeAsBytes(movie);
    (await long.open(mode: FileMode.append))
      ..truncateSync(maxVideoBytes + 1)
      ..closeSync();
    await expectLater(fileToSend(XFile(long.path)), throwsA(isA<ApiException>()));
    expect(waiting(), isEmpty);
    // With no folder to copy it to (as with a full disk), it's sent from memory as before.
    await Directory('${temporary.path}/destinova-sending').delete(recursive: true);
    await File('${temporary.path}/destinova-sending').create();
    final whole = await fileToSend(await choose());
    expect((whole.file, whole.bytes.length, whole.width), (null, movie.length, 640));
    await File('${temporary.path}/destinova-sending').delete();
    await Directory('${temporary.path}/destinova-sending').create();
  });

  test('the copy of a read-only video isn’t read-only: Windows couldn’t delete it', () async {
    final picked = await choose(null, 'read-only.mp4');
    await Process.run('chmod', ['444', picked.path]);
    final video = await fileToSend(picked);
    expect(File(video.file!.path).statSync().mode & 128, 128);
    expect(await video.file!.read(), movie);
    video.discard();
    await until(() => waiting().isEmpty);
  });

  test('the copy a phone made is moved, not copied again; what a closed app left goes', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final copy = File('${temporary.path}/0b0f6c1e-93a1-4c57-8d44-5a3cf2b0e1d7/clip.mp4');
    await copy.create(recursive: true);
    await copy.writeAsBytes(movie);
    final video = await fileToSend(XFile(copy.path));
    expect(copy.existsSync(), isFalse);
    expect(await video.file!.read(), movie);
    await dropPicked([copy.path]);
    expect(copy.parent.existsSync(), isFalse);
    final own = await fileToSend(await choose());
    expect(File('${chosen.path}/clip.mp4').existsSync(), isTrue);
    expect(waiting(), hasLength(2));
    own.discard();
    video.discard();
    await until(() => waiting().isEmpty);
  });

  test('it goes up exactly as it would from memory, also on from where it stopped and to an older server', () async {
    final picked = await choose();
    Future<List<String>> sent(OutgoingPicture video, {bool old = false}) async {
      server = _Server()..old = old;
      serve();
      if (!old) {
        server.stopsAfter = 3;
        await expectLater(online(() => api.uploadPicture('room', video)), throwsA(isA<ApiException>()));
        server.stopsAfter = null;
      }
      final got = await online(() => api.uploadPicture('room', video));
      expect(server.videos[got.id], movie);
      return server.log..sort();
    }

    final file = await fileToSend(picked), memory = await bytesToSend(movie);
    expect((file.file == null, memory.file == null), (false, true));
    final log = await sent(file);
    expect(log, await sent(memory));
    expect(log.where((line) => line.startsWith('POST /api/uploads?')), hasLength(2));
    expect(log.toSet().where((line) => line.startsWith('PUT')), hasLength(7));
    expect(await sent(file, old: true), await sent(memory, old: true));
    // A short one goes in one request.
    final short = Uint8List.fromList([...ftyp, ..._moov(64, 48)]);
    server = _Server();
    serve();
    final got = await online(() async => api.uploadPicture('room', await fileToSend(await choose(short, 's.mp4'))));
    expect(server.videos[got.id], short);
    expect(server.log, hasLength(1));
  });

  test('a story’s video goes up as it would from memory, and plays from the file it goes up from', () async {
    Future<List<String>> sent(OutgoingPicture video, {required bool official}) async {
      server = _Server()..stopsAfter = 3;
      serve();
      Future<void> post() => online(() => api.postStory(video, layers: 'abc', official: official));
      await expectLater(post(), throwsA(isA<ApiException>()));
      server.stopsAfter = null;
      await post();
      expect(server.videos.values.single, movie);
      return server.log..sort();
    }

    final file = await fileToSend(await choose()), memory = await bytesToSend(movie);
    expect((file.file == null, memory.file == null), (false, true));
    expect(sendingController(file.file!)!.dataSource, Uri.file(file.file!.path).toString());
    for (final official in [false, true]) {
      final log = await sent(file, official: official);
      expect(log, await sent(memory, official: official));
      expect(log.where((line) => line.startsWith('PUT')).toSet(), hasLength(7));
      expect(log.where((line) => line.contains('stories/videos? abc ')), hasLength(1));
    }
    file.discard();
  });

  test('scrambled from file to file it’s what older apps open, and one changed on the way is never written', () async {
    final key = SecretKey(List.generate(32, (i) => i * 3)), aad = utf8.encode('destinova:chat');
    final secret = Uint8List.fromList(await key.extractBytes());
    final from = await File('${chosen.path}/plain').writeAsBytes(movie);
    final to = '${chosen.path}/sealed', back = '${chosen.path}/back';
    expect(await compute(attachmentAesFile, (secret, aad, from.path, to, true)), isTrue);
    final packet = await File(to).readAsBytes();
    expect(packet.length, movie.length + 28);
    final box = SecretBox.fromConcatenation(packet, nonceLength: 12, macLength: 16);
    expect(await AesGcm.with256bits().decrypt(box, secretKey: key, aad: aad), movie);
    // A new nonce each time.
    expect(await attachmentAesFile((secret, aad, from.path, back, true)), isTrue);
    expect((await File(back).readAsBytes()).sublist(0, 12), isNot(packet.sublist(0, 12)));
    await File(back).delete();
    // What an older app sent.
    final older = await AesGcm.with256bits().encrypt(movie, secretKey: key, aad: aad);
    await File(to).writeAsBytes(older.concatenation());
    expect(await attachmentAesFile((secret, aad, to, back, false)), isTrue);
    expect(await File(back).readAsBytes(), movie);
    await File(back).delete();
    for (final spoiled in [
      Uint8List.fromList(packet)..[1 << 20] ^= 1,
      Uint8List.fromList(packet)..last ^= 1,
      packet.sublist(0, packet.length - 1),
      packet.sublist(0, 27),
      Uint8List(0),
    ]) {
      await File(to).writeAsBytes(spoiled);
      expect(await attachmentAesFile((secret, aad, to, back, false)), isFalse);
      expect(File(back).existsSync(), isFalse);
    }
    await File(to).writeAsBytes(packet);
    expect(await attachmentAesFile((secret, utf8.encode('destinova:other'), to, back, false)), isFalse);
    expect(File(back).existsSync(), isFalse);
    await expectLater(
      attachmentAesFile((secret, aad, to, '${chosen.path}/nowhere/back', false)),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('in an encrypted chat it goes up scrambled, and nothing of that is left', () async {
    Map<String, dynamic>? wrapped, stored;
    api.e2ee
      ..remember('private', 'chat')
      ..send = (method, path, [body]) async {
        if (path == '/api/me/keys') return {'key': method == 'PUT' ? stored = body : stored};
        if (path == '/api/me/chat-keys') return {'keys': [?wrapped]};
        if (method == 'POST') {
          final copy = (body!['keys'] as List).single as Map;
          wrapped = {'chatId': 'chat', 'version': body['version'], 'key': copy['key']};
        }
        return {
          'members': [
            {'id': 'me', 'publicKey': stored!['publicKey']},
          ],
          'version': wrapped?['version'] ?? 0,
          'keys': [?wrapped],
        };
      };
    await api.e2ee.start(password: 'a test pass phrase');
    final video = await fileToSend(await choose());
    serve();
    final up = online(() => api.uploadPicture('private', video));
    await until(() => server.videos.isNotEmpty || waiting().any((name) => name.endsWith('.sealed')));
    final first = await up;
    final second = await online(() => api.uploadPicture('private', video));
    await until(() => waiting().length == 1);
    final (a, b) = (server.videos[first.id]!, server.videos[second.id]!);
    expect(a.sublist(0, 12), isNot(b.sublist(0, 12)));
    for (final packet in [a, b]) {
      expect(packet.length, movie.length + 28);
      expect(await api.e2ee.openPicture('chat', first.enc!, packet), movie);
    }
    video.discard();
  });

  ChannelChat room() => ChannelChat(api, 'room', channelName: 'Room', myId: 'me', myName: 'me', live: _Quiet(api));

  test('sent again after it failed, then played from the same file', () async {
    serve();
    await online(() async {
      final chat = room();
      server.stopsAfter = 2;
      await chat.send('', picture: await fileToSend(await choose()));
      final failed = chat.messages.single;
      expect(failed.failed, isTrue);
      expect(waiting(), hasLength(1));
      server
        ..stopsAfter = null
        ..posts = null;
      await chat.retry(failed); // now it's up, but the message isn't taken
      expect((failed.failed, server.videos.length, waiting().length), (true, 1, 1));
      server.posts = 1;
      await chat.retry(failed);
      expect(chat.messages.single.failed, isFalse);
      expect(server.videos.values.single, movie);
      expect(await hasKeptVideo('video-0'), isTrue);
      expect(namesIn('destinova-videos'), ['video-0.mp4']);
      expect(File('${temporary.path}/destinova-videos/video-0.mp4').readAsBytesSync(), movie);
      await until(() => waiting().isEmpty);
      chat.dispose();
    });
  });

  test('two sends of the same video each have their own; a given up one leaves nothing', () async {
    serve();
    await online(() async {
      final chat = room(), picked = await choose();
      final sends = [
        for (var i = 0; i < 2; i++) chat.send('', picture: await fileToSend(picked)),
      ];
      await Future.wait(sends);
      expect(server.videos.values, [movie, movie]);
      // Each is moved among the played ones first, and gets its own name there a moment later.
      await until(() => waiting().isEmpty && !namesIn('destinova-videos').any((name) => name.endsWith('.part')));
      expect(namesIn('destinova-videos')..sort(), ['video-0.mp4', 'video-1.mp4']);
      server.stopsAfter = 0;
      await chat.send('', picture: await fileToSend(picked), morePictures: [await fileToSend(picked)]);
      expect(waiting(), hasLength(2));
      chat.discard(chat.messages.last);
      await until(() => waiting().isEmpty);
      chat.dispose();
    });
  });

  test('a chat closed in the middle still sends it; signing out stops it and takes the files away', () async {
    serve();
    await online(() async {
      final picked = await choose();
      server
        ..reached = Completer()
        ..go = Completer();
      var chat = room();
      final going = chat.send('', picture: await fileToSend(picked));
      await server.reached!.future;
      chat.dispose();
      server.go!.complete();
      await going;
      expect(server.videos.values, [movie]);
      expect(await hasKeptVideo('video-0'), isTrue);
      expect(waiting(), isEmpty);

      server
        ..reached = Completer()
        ..go = Completer();
      chat = room();
      final stopped = chat.send('', picture: await fileToSend(picked));
      final draft = await fileToSend(picked);
      await server.reached!.future;
      api.token = null;
      await Future.wait([clearSendingVideos(), clearPlaybackVideos()]);
      expect([...waiting(), ...namesIn('destinova-videos')], isEmpty);
      server.go!.complete();
      await stopped;
      expect(server.videos, hasLength(1));
      await expectLater(draft.file!.read(0, 5), throwsA(isA<ApiException>()));
      chat.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect([...waiting(), ...namesIn('destinova-videos')], isEmpty);
    });
  });
}

late Future<http.Response> Function(http.Request request) _now;
