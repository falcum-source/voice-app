import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Small animations replay from memory. For larger ones, keep only the current
/// and upcoming frames at the same resolution, decoding during the frame delay.
class FramingAnimation extends ValueNotifier<ui.Image?> {
  FramingAnimation(this._open, this._visible, {this.cacheBytes = 24 << 20}) : super(null) {
    _visible.addListener(_schedule);
  }

  final Future<ui.Codec> Function() _open;
  final ValueListenable<bool> _visible;
  final int cacheBytes;
  static const _maxFrames = 150;
  final _frames = <ui.FrameInfo>[];
  ui.Codec? _codec;
  ui.FrameInfo? _ahead;
  Timer? _timer;
  int _index = 0;
  bool _busy = false;
  bool _due = false;
  bool _closed = false;
  bool _ready = false;

  Future<void> load(ValueChanged<double> progress) async {
    _busy = true;
    try {
      final codec = _codec = await _open();
      final count = min(codec.frameCount, _maxFrames);
      for (var i = 0; i < count && !_closed; i++) {
        final frame = await codec.getNextFrame();
        if (_closed) {
          frame.image.dispose();
          return;
        }
        _frames.add(frame);
        if (i == 0) {
          value = frame.image;
          if (count > 1 && frame.image.width * frame.image.height * 4 * count > cacheBytes) return;
        }
        progress((i + 1) / count);
      }
    } catch (_) {
      // Keep any frames we could decode, or the dialog's original still.
      _releaseCodec();
    } finally {
      _busy = false;
      if (_closed || _frames.length != 1 || _codec?.frameCount == 1) _releaseCodec();
      _ready = true;
      _schedule();
    }
  }

  void _schedule() {
    if (_closed || !_ready) return;
    if (!_visible.value) {
      _timer?.cancel();
      _timer = null;
      _due = false;
      return;
    }
    if (_timer != null || _due || (_frames.length < 2 && _codec == null && !_busy)) return;
    final delay = _frames[_frames.length == 1 ? 0 : _index].duration;
    _timer = Timer(delay.inMilliseconds < 20 ? const Duration(milliseconds: 100) : delay, () {
      _timer = null;
      if (_frames.length > 1) {
        _index = (_index + 1) % _frames.length;
        value = _frames[_index].image;
        _schedule();
      } else {
        _due = true;
        _advance();
      }
    });
    if (!_busy && _ahead == null && _codec != null) unawaited(_decode());
  }

  Future<void> _decode() async {
    _busy = true;
    try {
      // Shorter codecs wrap automatically. Longer previews loop at the same
      // 150-frame boundary as the cached player.
      if (_index + 1 == _maxFrames && _codec!.frameCount > _maxFrames) {
        _releaseCodec();
        _codec = await _open();
        if (_closed) return;
      }
      final frame = await _codec!.getNextFrame();
      if (_closed) {
        frame.image.dispose();
        return;
      }
      _ahead = frame;
    } catch (_) {
      _releaseCodec();
      _timer?.cancel();
      _timer = null;
    } finally {
      _busy = false;
      if (_closed) _releaseCodec();
    }
    _advance();
  }

  void _advance() {
    if (!_due || _ahead == null || _closed) return;
    final previous = _frames.single.image;
    _frames[0] = _ahead!;
    _ahead = null;
    _due = false;
    _index = (_index + 1) % _maxFrames;
    value = _frames.single.image;
    previous.dispose();
    _schedule();
  }

  void _releaseCodec() {
    _codec?.dispose();
    _codec = null;
  }

  @override
  void dispose() {
    _closed = true;
    _visible.removeListener(_schedule);
    _timer?.cancel();
    if (!_busy) _releaseCodec();
    _ahead?.image.dispose();
    for (final frame in _frames) {
      frame.image.dispose();
    }
    super.dispose();
  }
}
