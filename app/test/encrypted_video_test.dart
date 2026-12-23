@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:destinova/api.dart';
import 'package:destinova/video_source_io.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps count of the ones that go through memory.
class _Api extends Api {
  _Api(super.baseUrl) : super(token: 'me');
  final inMemory = <String>[];

  @override
  Future<Uint8List?> picture(ChatPicture picture) {
    inMemory.add(picture.id);
    return super.picture(picture);
  }
}

// The app keeps its client: what answers changes per test.
late Future<http.StreamedResponse> Function(http.BaseRequest request) _answer;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  // 3 MB, a QuickTime one.
  final movie = Uint8List.fromList([0, 0, 0, 16, ...'ftypqt  0000'.codeUnits, ...List.generate(3 << 20, (i) => (i * 7 + (i >> 12)) & 255)]);
  late Directory temporary;
  late _Api api;
  late Uint8List packet;
  late List<String> asked;
  var servers = 0;

  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('encrypted-video-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => temporary.path);
  });
  tearDownAll(() => temporary.delete(recursive: true));
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    asked = [];
    api = _Api('https://encrypted-${servers++}.invalid');
    Map<String, dynamic>? wrapped, stored;
    api.e2ee.send = (method, path, [body]) async {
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
    packet = await api.e2ee.encryptBytes('chat', (await api.e2ee.keyToSend('chat'))!, movie);
  });
  tearDown(clearPlaybackVideos);

  ChatPicture video(String id) => ChatPicture(id, 640, 360, enc: 1, chatId: 'chat', video: true);
  List<String> files() => [
    for (final f in Directory('${temporary.path}/destinova-videos').listSync()) f.uri.pathSegments.last,
  ]..sort();
  File kept(String id) => File('${temporary.path}/destinova-videos/$id.mov');
  Future<bool> play(ChatPicture sent) async {
    final player = await videoController(sent.id, () => api.picture(sent), sealed: api.sealedVideo(sent));
    await player?.dispose();
    return player != null;
  }

  Stream<List<int>> parts(Uint8List bytes) async* {
    for (var at = 0; at < bytes.length; at += 60000) {
      yield Uint8List.sublistView(bytes, at, at + 60000 > bytes.length ? bytes.length : at + 60000);
    }
  }

  http.StreamedResponse json(Object body, int status) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  /// The server gives [bytes] for every video.
  Future<T> online<T>(Future<T> Function() work, {Uint8List? bytes, bool cut = false, http.StreamedResponse? instead}) {
    _answer = (request) async {
      if (request.url.path == '/api/probe') {
        if (!cut) return json({}, 404);
        return request.headers.containsKey('range')
            ? http.StreamedResponse(Stream.value(Uint8List(1024)), 206)
            : json({}, 500);
      }
      asked.add(request.url.pathSegments.last);
      expect(request.headers['authorization'], 'Bearer me');
      expect(request.headers['x-e2ee'], '1');
      if (instead != null) return instead;
      final all = bytes ?? packet;
      final range = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(request.headers['range'] ?? '');
      if (range == null) return http.StreamedResponse(parts(all), 200, contentLength: all.length);
      final from = int.parse(range[1]!), to = int.parse(range[2]!) + 1;
      final part = Uint8List.sublistView(all, from, to > all.length ? all.length : to);
      return http.StreamedResponse(
        Stream.value(part),
        206,
        contentLength: part.length,
        headers: {'content-range': 'bytes $from-${from + part.length - 1}/${all.length}'},
      );
    };
    return http.runWithClient(work, () => MockClient.streaming((request, _) => _answer(request)));
  }

  test('it comes through files, checked before it’s there, and plays from the same one again', () => online(() async {
    expect(await play(video('a')), isTrue);
    expect(kept('a').readAsBytesSync(), movie);
    expect(await play(video('a')), isTrue);
    // A tap while it's downloaded ahead waits for that one.
    prefetchVideo('b', () => api.picture(video('b')), sealed: api.sealedVideo(video('b')), stillWanted: () => true);
    expect(await play(video('b')), isTrue);
    expect(files(), ['a.mov', 'b.mov']);
    expect(asked, ['a', 'b']);
    expect(api.inMemory, isEmpty);
    // What isn't encrypted has no use for it.
    expect(api.sealedVideo(ChatPicture('c', 1, 1, video: true)), isNull);
  }));

  test('one that was changed, cut short or has no key never gets a file', () async {
    final changed = Uint8List.fromList(packet)..[2 << 20] ^= 1;
    expect(await online(() => play(video('a')), bytes: changed), isFalse);
    expect(await online(() => play(video('b')), bytes: Uint8List(20)), isFalse);
    expect(await online(() => play(ChatPicture('c', 1, 1, enc: 9, chatId: 'chat', video: true))), isFalse);
    expect(await online(() => play(ChatPicture('d', 1, 1, enc: 1, chatId: 'other', video: true))), isFalse);
    final short = http.StreamedResponse(parts(packet.sublist(0, 2 << 20)), 200, contentLength: packet.length);
    await expectLater(online(() => play(video('e')), instead: short), throwsA(isA<ApiException>()));
    expect(files(), isEmpty);
    expect(api.inMemory, isEmpty);
  });

  test('one that’s gone and a refusal are told as before', () async {
    expect(await online(() => play(video('a')), instead: json({'error': 'No'}, 404)), isFalse);
    await expectLater(
      online(() => play(video('b')), instead: json({'error': 'You can’t see this.'}, 403)),
      throwsA(isA<ApiException>().having((e) => (e.status, e.message), 'refusal', (403, 'You can’t see this.'))),
    );
    expect(files(), isEmpty);
    expect(asked, ['a', 'b']);
  });

  test('signing out in the middle ends it at once and leaves nothing', () async {
    final hanging = StreamController<List<int>>();
    hanging.add(packet.sublist(0, 1 << 20));
    final playing = online(
      () => play(video('a')).then<Object>((played) => played, onError: (Object e) => e),
      instead: http.StreamedResponse(hanging.stream, 200, contentLength: packet.length),
    );
    final sealed = File('${temporary.path}/destinova-videos/a.sealed.part');
    while (!sealed.existsSync() || sealed.lengthSync() < 1 << 20) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    api.token = null;
    await clearPlaybackVideos().timeout(const Duration(seconds: 5));
    expect(files(), isEmpty);
    expect(await playing, isNot(true));
    expect(hanging.hasListener, isFalse);
    expect(files(), isEmpty);
  });

  test('signing out while it waits for its key ends it at once too', () async {
    await online(() => play(video('seen')));
    final asking = Completer<void>(), answer = Completer<Map<String, dynamic>>();
    api.e2ee.send = (method, path, [body]) {
      asking.complete();
      return answer.future;
    };
    addTearDown(() => answer.isCompleted ? null : answer.complete({'members': [], 'version': 0, 'keys': []}));
    // One made with a newer key than this device has.
    final playing = online(() => play(ChatPicture('a', 1, 1, enc: 2, chatId: 'chat', video: true)));
    await asking.future;
    expect(files(), ['a.sealed.part', 'seen.mov']);
    await clearPlaybackVideos().timeout(const Duration(seconds: 5));
    expect(files(), isEmpty);
    expect(await playing, isFalse);
    answer.complete({'members': [], 'version': 0, 'keys': []});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(files(), isEmpty);
  });

  test('without room for it, or on a network that cuts connections, it comes through memory as before', () async {
    final taken = Directory('${temporary.path}/destinova-videos/a.sealed.part');
    await online(() => play(video('warm')));
    await taken.create();
    expect(await online(() => play(video('a'))), isTrue);
    expect(kept('a').readAsBytesSync(), movie);
    expect(api.inMemory, ['a']);
    await taken.delete();
    api = _Api('https://cut.invalid')..e2ee.send = api.e2ee.send;
    await api.e2ee.start(password: 'a test pass phrase');
    expect(await online(() => play(video('b')), cut: true), isTrue);
    expect(kept('b').readAsBytesSync(), movie);
    expect(api.inMemory, ['b']);
    expect(files(), ['a.mov', 'b.mov', 'warm.mov']);
  });

  test('what a server says is its length doesn’t matter to what comes', () async {
    for (final said in [movie.length, movie.length - 100000, movie.length + 5, 70000, null]) {
      final got = await online(
        () => api.storyVideo('s'),
        instead: http.StreamedResponse(parts(movie), 200, contentLength: said),
      );
      expect(got, movie);
    }
  });
}
