import 'dart:collection';

import 'api.dart';

// The timeline needs the previous list until the next frame. On long chats,
// give both lists the same complete blocks of older rows, never a reference
// back to the previous list or to a replaced tail. Short chats stay ordinary
// growable Dart lists.
const _blockSize = 128;

List<ChatMessage> replaceMessageTail(List<ChatMessage> old, int keep, List<ChatMessage> tail) {
  RangeError.checkValueInInterval(keep, 0, old.length, 'keep');
  if (keep < 4 * _blockSize) {
    return old.sublist(0, keep)..addAll(tail);
  }
  final blocks = <List<ChatMessage>>[];
  if (old is _History) {
    final full = keep ~/ _blockSize;
    blocks.addAll(old._blocks.take(full));
  }
  var start = blocks.length * _blockSize;
  while (start + _blockSize <= keep) {
    blocks.add(old.sublist(start, start + _blockSize));
    start += _blockSize;
  }
  return _History(blocks, old.sublist(start, keep)..addAll(tail));
}

// Only skip rows whose entire block is shared. In particular two refreshes
// can land between frames and can replace different numbers of rows.
int sharedMessagePrefix(List<ChatMessage> old, List<ChatMessage> next) {
  if (old is! _History || next is! _History) return 0;
  var i = 0;
  while (i < old._blocks.length && i < next._blocks.length && identical(old._blocks[i], next._blocks[i])) {
    i++;
  }
  return i * _blockSize;
}

class _History extends ListBase<ChatMessage> {
  _History(this._blocks, this._tail);
  final List<List<ChatMessage>> _blocks;
  List<ChatMessage> _tail;

  int get _start => _blocks.length * _blockSize;

  @override
  int get length => _start + _tail.length;

  @override
  ChatMessage operator [](int index) {
    if (index >= _start) return _tail[index - _start];
    if (index < 0) throw RangeError.index(index, this);
    return _blocks[index ~/ _blockSize][index % _blockSize];
  }

  // Existing callers can still edit the list. A structural edit of an older
  // row gets its own buffer, preserving the previous frame's list.
  List<ChatMessage> get _writable {
    if (_blocks.isNotEmpty) {
      _tail = [for (final block in _blocks) ...block, ..._tail];
      _blocks.clear();
    }
    return _tail;
  }

  @override
  void operator []=(int index, ChatMessage value) => _writable[index] = value;

  @override
  set length(int value) => _writable.length = value;

  @override
  void add(ChatMessage element) => _tail.add(element);

  @override
  void addAll(Iterable<ChatMessage> iterable) => _tail.addAll(iterable);

  @override
  void insert(int index, ChatMessage element) => _writable.insert(index, element);

  @override
  void insertAll(int index, Iterable<ChatMessage> iterable) => _writable.insertAll(index, iterable);

  @override
  void replaceRange(int start, int end, Iterable<ChatMessage> replacements) =>
      _writable.replaceRange(start, end, replacements);
}
