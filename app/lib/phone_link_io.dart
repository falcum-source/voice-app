// The parts of "Connect your phone to your PC" (phone_link.dart) that need the device itself: the connection to the
// phone (over a USB cable through Apple's device service, or over the Wi-Fi), the phone's own addresses, and playing
// the phone's sound on the PC (Windows' waveOut). The website has none of it (phone_link_stub.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'phone_link_packets.dart';
import 'phone_usb.dart';

/// This device's name, shown on your other devices (the PC's computer name).
String linkHostName() {
  try {
    return Platform.localHostname;
  } catch (_) {
    return '';
  }
}

/// The phone's addresses the PC can reach it at on the Wi-Fi (or a shared connection): IPv4, not its own loopback
/// and not the mobile network's. Wi-Fi first.
Future<List<String>> linkAddresses() async {
  try {
    final all = await NetworkInterface.list(type: InternetAddressType.IPv4);
    bool cellular(NetworkInterface i) => i.name.startsWith('pdp_ip') || i.name.startsWith('rmnet');
    final sorted = [...all.where((i) => !cellular(i))]
      ..sort((a, b) => (a.name.startsWith('en') || a.name.startsWith('wlan') ? 0 : 1)
          .compareTo(b.name.startsWith('en') || b.name.startsWith('wlan') ? 0 : 1));
    return [
      for (final i in sorted)
        for (final a in i.addresses)
          if (!a.isLoopback && !a.isLinkLocal) a.address,
    ].take(6).toList();
  } catch (_) {
    return const [];
  }
}

/// A connection to the phone: [route] is 'cable' or 'wifi'; [messages] gives each message (type, content) as it
/// comes, and ends when the connection does.
class LinkConnection {
  LinkConnection._(this._socket, this.route) {
    _socket.listen(_read, onDone: _done, onError: (Object _) => _done(), cancelOnError: true);
  }

  final Socket _socket;
  final String route;
  final _messages = StreamController<(int, Uint8List)>();
  Stream<(int, Uint8List)> get messages => _messages.stream;
  // The phone's first message came (what it sends, type 3), or the connection ended first.
  final _opened = Completer<bool>();

  late LinkPackets? _packets = LinkPackets((type, body) {
    if (!_opened.isCompleted) _opened.complete(type == 3);
    _messages.add((type, body));
  });

  void _read(Uint8List data) {
    if (_packets?.add(data) == false) close();
  }

  void _done() {
    _packets = null;
    if (!_opened.isCompleted) _opened.complete(false);
    if (!_messages.isClosed) unawaited(_messages.close());
  }

  void close() {
    _socket.destroy();
    _done();
  }
}

/// Connects to the phone that's waiting with [key] on [port]: first through a USB cable (Apple's device service,
/// which the Apple Devices app or iTunes puts on the PC), then at each of its Wi-Fi addresses [ips]. Null when none
/// answered with the key.
Future<LinkConnection?> openLink(List<String> ips, int port, Uint8List key, {bool video = false}) async {
  if (Platform.isWindows || Platform.isMacOS) {
    for (final id in (await _usbDevices() ?? const <int>[])) {
      final socket = await _usbConnect(id, port);
      if (socket == null) continue;
      final link = await _hello(socket, video ? 2 : 0, key, 'cable');
      if (link != null) return link;
    }
  }
  for (final ip in ips) {
    try {
      final socket = await Socket.connect(ip, port, timeout: const Duration(seconds: 3));
      final link = await _hello(socket, video ? 3 : 1, key, 'wifi');
      if (link != null) return link;
    } catch (_) {}
  }
  return null;
}

// Sends the hello and waits for the phone's first message (what it sends), which a phone with another key never
// sends: it closes the connection instead.
Future<LinkConnection?> _hello(Socket socket, int route, Uint8List key, String name) async {
  try {
    socket.setOption(SocketOption.tcpNoDelay, true);
    socket.add([...ascii.encode('DLK1'), route, ...key]);
    await socket.flush();
    final link = LinkConnection._(socket, name);
    final ok = await link._opened.future.timeout(const Duration(seconds: 4), onTimeout: () => false);
    if (!ok) {
      link.close();
      return null;
    }
    return link;
  } catch (_) {
    socket.destroy();
    return null;
  }
}

// Apple's device service (usbmuxd) on the PC: 127.0.0.1:27015 on Windows. Each request is a 16-byte header (length,
// version 1, type 8 for a property list, a tag), then the request as an XML property list.
Future<Socket?> _usbmux() async {
  try {
    if (Platform.isWindows) {
      return await Socket.connect(InternetAddress.loopbackIPv4, 27015, timeout: const Duration(milliseconds: 600));
    }
    return await Socket.connect(InternetAddress('/var/run/usbmuxd', type: InternetAddressType.unix), 0,
        timeout: const Duration(milliseconds: 600));
  } catch (_) {
    return null;
  }
}

Uint8List _usbmuxRequest(String body, int tag) {
  final plist = utf8.encode('<?xml version="1.0" encoding="UTF-8"?>\n'
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
      '<plist version="1.0"><dict>'
      '<key>ClientVersionString</key><string>destinova</string>'
      '<key>ProgName</key><string>Destinova</string>'
      '$body</dict></plist>');
  final header = ByteData(16)
    ..setUint32(0, 16 + plist.length, Endian.little)
    ..setUint32(4, 1, Endian.little)
    ..setUint32(8, 8, Endian.little)
    ..setUint32(12, tag, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...plist]);
}

// Reads one answer from the service off [incoming]; what follows it (after a Connect, the phone's own bytes) stays.
class _UsbmuxReader {
  _UsbmuxReader(Socket socket) {
    _sub = socket.listen((d) {
      _bytes.addAll(d);
      _check();
    }, onDone: _finish, onError: (Object _) => _finish());
  }
  late final StreamSubscription<Uint8List> _sub;
  final _bytes = <int>[];
  Completer<String?>? _waiting;

  void _finish() {
    final w = _waiting;
    if (w != null && !w.isCompleted) w.complete(null);
  }

  void _check() {
    final w = _waiting;
    if (w == null || w.isCompleted || _bytes.length < 16) return;
    final length = ByteData.sublistView(Uint8List.fromList(_bytes.sublist(0, 4))).getUint32(0, Endian.little);
    if (length < 16 || length > 1024 * 1024) return _finish();
    if (_bytes.length < length) return;
    final text = utf8.decode(_bytes.sublist(16, length), allowMalformed: true);
    _bytes.removeRange(0, length);
    w.complete(text);
  }

  Future<String?> next() {
    final w = _waiting = Completer<String?>();
    _check();
    return w.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
  }
}

final cableSetup = CableSetup(_checkCable, _installAppleDevices);

Future<CableStatus> _checkCable() async {
  if (!Platform.isWindows) return CableStatus.unavailable;
  final List<int>? ids;
  try {
    ids = await _usbDevices(diagnose: true);
  } catch (_) {
    return CableStatus.unavailable;
  }
  if (ids == null) return CableStatus.missing;
  return ids.isEmpty ? CableStatus.ready : CableStatus.detected;
}

Future<bool> _installAppleDevices() async {
  final local = Platform.environment['LOCALAPPDATA'];
  if (!Platform.isWindows || local == null) return false;
  try {
    // Use the Windows app execution alias, never an executable in the working directory.
    final result = await Process.run(
      '$local\\Microsoft\\WindowsApps\\winget.exe',
      const [
        'install', '--id', '9NP83LWLPZ9K', '--source', 'msstore', '--exact',
        '--no-upgrade', '--accept-source-agreements', '--accept-package-agreements',
        '--disable-interactivity',
      ],
      stdoutEncoding: null,
      stderrEncoding: null,
    ).timeout(const Duration(minutes: 10));
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  } on TimeoutException {
    return false;
  }
}

// Null means there was no reachable service. An empty list means no devices.
Future<List<int>?> _usbDevices({bool diagnose = false}) async {
  final socket = await _usbmux();
  if (socket == null) return null;
  try {
    final reader = _UsbmuxReader(socket);
    socket.add(_usbmuxRequest('<key>MessageType</key><string>ListDevices</string>', 1));
    final answer = await reader.next();
    await reader._sub.cancel();
    if (answer == null || !answer.contains('<key>DeviceList</key>')) throw const FormatException();
    return usbDeviceIds(answer);
  } catch (_) {
    if (diagnose) rethrow;
    return const [];
  } finally {
    socket.destroy();
  }
}

// A connection through the cable to [port] on the phone [id]: the service's own connection becomes the phone's.
Future<Socket?> _usbConnect(int id, int port) async {
  final socket = await _usbmux();
  if (socket == null) return null;
  final raw = _RawSocket(socket);
  try {
    // The port in network byte order.
    final swapped = ((port & 0xff) << 8) | ((port >> 8) & 0xff);
    socket.add(_usbmuxRequest(
        '<key>MessageType</key><string>Connect</string>'
        '<key>DeviceID</key><integer>$id</integer>'
        '<key>PortNumber</key><integer>$swapped</integer>',
        2));
    final answer = await raw.answer();
    if (answer == null || !RegExp(r'<key>Number</key>\s*<integer>0</integer>').hasMatch(answer)) {
      socket.destroy();
      return null;
    }
    return raw.asSocket();
  } catch (_) {
    socket.destroy();
    return null;
  }
}

// The service's answer to Connect, then the same connection handed on as the phone's (with any bytes that came in
// right behind the answer).
class _RawSocket {
  _RawSocket(this.socket);
  final Socket socket;
  final _bytes = <int>[];
  final _rest = StreamController<Uint8List>();
  bool _answered = false;

  Future<String?> answer() {
    final done = Completer<String?>();
    socket.listen((d) {
      if (_answered) {
        _rest.add(d);
        return;
      }
      _bytes.addAll(d);
      if (_bytes.length < 16) return;
      final length = ByteData.sublistView(Uint8List.fromList(_bytes.sublist(0, 4))).getUint32(0, Endian.little);
      if (_bytes.length < length) return;
      _answered = true;
      final text = utf8.decode(_bytes.sublist(16, length), allowMalformed: true);
      if (_bytes.length > length) _rest.add(Uint8List.fromList(_bytes.sublist(length)));
      if (!done.isCompleted) done.complete(text);
    }, onDone: () {
      if (!done.isCompleted) done.complete(null);
      unawaited(_rest.close());
    }, onError: (Object _) {
      if (!done.isCompleted) done.complete(null);
      unawaited(_rest.close());
    });
    return done.future.timeout(const Duration(seconds: 3), onTimeout: () => null);
  }

  Socket asSocket() => _PipedSocket(socket, _rest.stream);
}

// A Socket whose incoming bytes come from [_incoming] (the rest after the service's answer); writing goes straight
// to the real one.
class _PipedSocket extends StreamView<Uint8List> implements Socket {
  _PipedSocket(this._socket, Stream<Uint8List> incoming) : super(incoming);
  final Socket _socket;

  @override
  void add(List<int> data) => _socket.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) => _socket.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) => _socket.addStream(stream);
  @override
  Future<void> close() => _socket.close();
  @override
  void destroy() => _socket.destroy();
  @override
  Future<void> flush() => _socket.flush();
  @override
  Future<void> get done => _socket.done;
  @override
  bool setOption(SocketOption option, bool enabled) => _socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);
  @override
  InternetAddress get address => _socket.address;
  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;
  @override
  int get port => _socket.port;
  @override
  int get remotePort => _socket.remotePort;
  @override
  Encoding get encoding => _socket.encoding;
  @override
  set encoding(Encoding value) => _socket.encoding = value;
  @override
  void write(Object? object) => _socket.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) => _socket.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _socket.writeln(object);
}

// ---- The phone's sound on the PC: Windows' waveOut (winmm.dll), which plays plain samples on any output. ----

/// The PC's sound outputs, by waveOut's number (their names as Windows gives them, up to 31 letters).
List<String> linkSoundOutputs() {
  if (!Platform.isWindows) return const [];
  try {
    final w = _WaveOut.instance;
    final count = w.getNumDevs();
    final caps = _alloc(84);
    try {
      return [
        for (var i = 0; i < count; i++)
          if (w.getDevCaps(i, caps, 84) == 0) _wide(caps + 8, 32) else 'Output ${i + 1}',
      ];
    } finally {
      _free(caps);
    }
  } catch (_) {
    return const [];
  }
}

/// Plays the phone's sound as it comes in, a little behind (about a tenth of a second), on [output] (an index of
/// [linkSoundOutputs]; null: Windows' default).
class LinkSound {
  LinkSound(this.output);
  final int? output;

  static const _buffers = 24;
  static const _bufferBytes = 32768;
  static const _headerSize = 48;

  int _handle = 0;
  int _rate = 0;
  int _channels = 0;
  Pointer<Uint8> _headers = nullptr;
  final _data = List<Pointer<Uint8>>.filled(_buffers, nullptr);
  final _capacity = List<int>.filled(_buffers, 0);
  final _prepared = List<bool>.filled(_buffers, false);
  int _next = 0;

  /// [rate] samples a second, [channels], [samples]: 16-bit little-endian, interleaved.
  void play(int rate, int channels, Uint8List samples, {double volume = 1}) {
    if (!Platform.isWindows || samples.isEmpty || samples.length > _bufferBytes) return;
    if (rate != _rate || channels != _channels) {
      _close();
      if (!_open(rate, channels)) return;
    }
    final w = _WaveOut.instance;
    // Too much still waiting (the PC fell behind): this piece is left out, so the sound doesn't drift later.
    var waiting = 0;
    for (var i = 0; i < _buffers; i++) {
      if (_prepared[i] && (_flags(i) & 1) == 0) waiting++;
    }
    if (waiting > 8) return;
    final i = _next;
    if (_prepared[i]) {
      if ((_flags(i) & 1) == 0) return; // still playing
      if (w.unprepare(_handle, _header(i), _headerSize) != 0) return;
      _prepared[i] = false;
    }
    // waveOut owns a prepared slot. Only grow it once the driver has
    // released it, and keep the high-water mark until the format changes.
    if (_capacity[i] < samples.length) {
      final size = 1 << (samples.length - 1).bitLength;
      final Pointer<Uint8> next;
      try {
        next = _alloc(size);
      } on StateError {
        return;
      }
      if (_data[i] != nullptr) _free(_data[i]);
      _data[i] = next;
      _capacity[i] = size;
    }
    final outputBytes = _data[i].asTypedList(samples.length)..setAll(0, samples);
    if (volume != 1) {
      final pcm = Int16List.view(outputBytes.buffer, outputBytes.offsetInBytes, samples.length ~/ 2);
      for (var j = 0; j < pcm.length; j++) {
        pcm[j] = (pcm[j] * volume).round();
      }
    }
    final h = _header(i);
    for (var b = 0; b < _headerSize; b++) {
      h.cast<Uint8>()[b] = 0;
    }
    h.cast<IntPtr>().value = _data[i].address; // lpData
    (h.cast<Uint8>() + 8).cast<Uint32>().value = samples.length; // dwBufferLength
    if (w.prepare(_handle, h, _headerSize) != 0) return;
    _prepared[i] = true;
    w.write(_handle, h, _headerSize);
    _next = (i + 1) % _buffers;
  }

  Pointer<Void> _header(int i) => (_headers + i * _headerSize).cast<Void>();
  int _flags(int i) => (_headers + i * _headerSize + 24).cast<Uint32>().value; // dwFlags

  bool _open(int rate, int channels) {
    Pointer<Uint8> format = nullptr, handle = nullptr;
    try {
      final w = _WaveOut.instance;
      format = _alloc(18);
      ByteData.sublistView(format.asTypedList(18))
        ..setUint16(0, 1, Endian.little) // PCM
        ..setUint16(2, channels, Endian.little)
        ..setUint32(4, rate, Endian.little)
        ..setUint32(8, rate * channels * 2, Endian.little)
        ..setUint16(12, channels * 2, Endian.little)
        ..setUint16(14, 16, Endian.little)
        ..setUint16(16, 0, Endian.little);
      handle = _alloc(8);
      final result = w.open(handle.cast<IntPtr>(), output ?? 0xFFFFFFFF, format.cast<Void>(), 0, 0, 0);
      _handle = handle.cast<IntPtr>().value;
      if (result != 0) {
        _handle = 0;
        return false;
      }
      _headers = _alloc(_headerSize * _buffers);
      _rate = rate;
      _channels = channels;
      return true;
    } catch (_) {
      _close();
      return false;
    } finally {
      if (handle != nullptr) _free(handle);
      if (format != nullptr) _free(format);
    }
  }

  void _close() {
    if (_handle != 0) {
      final w = _WaveOut.instance;
      w.reset(_handle);
      for (var i = 0; i < _buffers; i++) {
        if (_prepared[i]) w.unprepare(_handle, _header(i), _headerSize);
        _prepared[i] = false;
      }
      w.close(_handle);
      _handle = 0;
    }
    if (_headers != nullptr) _free(_headers);
    _headers = nullptr;
    for (var i = 0; i < _buffers; i++) {
      if (_data[i] != nullptr) _free(_data[i]);
      _data[i] = nullptr;
      _capacity[i] = 0;
    }
    _rate = _channels = 0;
    _next = 0;
  }

  void dispose() {
    if (Platform.isWindows) _close();
  }
}

class _WaveOut {
  _WaveOut._(DynamicLibrary lib)
    : getNumDevs = lib.lookupFunction<Uint32 Function(), int Function()>('waveOutGetNumDevs'),
      getDevCaps = lib.lookupFunction<Uint32 Function(UintPtr, Pointer<Uint8>, Uint32), int Function(int, Pointer<Uint8>, int)>(
        'waveOutGetDevCapsW',
      ),
      open = lib.lookupFunction<
        Uint32 Function(Pointer<IntPtr>, UintPtr, Pointer<Void>, UintPtr, UintPtr, Uint32),
        int Function(Pointer<IntPtr>, int, Pointer<Void>, int, int, int)
      >('waveOutOpen'),
      prepare = lib.lookupFunction<Uint32 Function(IntPtr, Pointer<Void>, Uint32), int Function(int, Pointer<Void>, int)>(
        'waveOutPrepareHeader',
      ),
      unprepare = lib.lookupFunction<Uint32 Function(IntPtr, Pointer<Void>, Uint32), int Function(int, Pointer<Void>, int)>(
        'waveOutUnprepareHeader',
      ),
      write = lib.lookupFunction<Uint32 Function(IntPtr, Pointer<Void>, Uint32), int Function(int, Pointer<Void>, int)>(
        'waveOutWrite',
      ),
      reset = lib.lookupFunction<Uint32 Function(IntPtr), int Function(int)>('waveOutReset'),
      close = lib.lookupFunction<Uint32 Function(IntPtr), int Function(int)>('waveOutClose');

  static final instance = _WaveOut._(DynamicLibrary.open('winmm.dll'));

  final int Function() getNumDevs;
  final int Function(int, Pointer<Uint8>, int) getDevCaps;
  final int Function(Pointer<IntPtr>, int, Pointer<Void>, int, int, int) open;
  final int Function(int, Pointer<Void>, int) prepare;
  final int Function(int, Pointer<Void>, int) unprepare;
  final int Function(int, Pointer<Void>, int) write;
  final int Function(int) reset;
  final int Function(int) close;
}

// Memory for Windows (zeroed): kernel32's GlobalAlloc, so no extra package is needed.
final _kernel32 = Platform.isWindows ? DynamicLibrary.open('kernel32.dll') : null;
final _globalAlloc = _kernel32?.lookupFunction<IntPtr Function(Uint32, UintPtr), int Function(int, int)>('GlobalAlloc');
final _globalFree = _kernel32?.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GlobalFree');

Pointer<Uint8> _alloc(int bytes) {
  final address = _globalAlloc!(0x40, bytes); // GPTR: fixed, zeroed
  if (address == 0) throw StateError('out of memory');
  return Pointer<Uint8>.fromAddress(address);
}

void _free(Pointer<Uint8> p) => _globalFree!(p.address);

String _wide(Pointer<Uint8> p, int max) {
  final units = p.cast<Uint16>().asTypedList(max);
  final end = units.indexOf(0);
  return String.fromCharCodes(end < 0 ? units : units.sublist(0, end));
}
