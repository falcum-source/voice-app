import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const _folder = 'destinova-sounds';

/// Call before the first player is made. By itself the player package copies each sound into a new folder in every run
/// of the app, and never takes the old ones away.
void keepSoundFiles() => AudioCache.instance = SoundFiles();

/// The app's sounds as files (what a player plays from), always in the same folder.
class SoundFiles extends AudioCache {
  SoundFiles() : super(cacheId: _folder);

  final _coming = <String, Future<Uri>>{};

  @override
  Future<Uri> fetchToMemory(String fileName) => _coming[fileName] ??= _fetch(fileName).whenComplete(() {
    _coming.remove(fileName); // (not given back: this would wait for itself)
  });

  Future<Uri> _fetch(String fileName) async {
    final data = await rootBundle.load('$prefix$fileName');
    final sound = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    final file = File('${(await getTemporaryDirectory()).path}/$cacheId/$fileName');
    try {
      // The bytes too, not only the length: mute and unmute are equally long.
      if (await file.exists() && await file.length() == sound.length && listEquals(await file.readAsBytes(), sound)) {
        return file.uri;
      }
      // Under another name until it's whole: the app can be closed meanwhile, and a computer's test and live app share
      // the folder.
      final part = File('${file.path}.$pid.part');
      await part.create(recursive: true);
      await part.writeAsBytes(sound);
      await part.rename(file.path);
      return file.uri;
    } catch (_) {
      // Playing in the other app, perhaps: a copy for this run only, in a folder of its own.
      return AudioCache(prefix: prefix).fetchToMemory(fileName);
    }
  }
}

final _runFolder = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
final _part = RegExp(r'\.\d+\.part$');

/// Deletes the folders with sounds that single runs of the app left among the temporary files, when nothing in them has
/// changed since [before]. Other apps use that folder too: only one with nothing but this app's own sounds goes.
Future<void> sweepSoundFiles(DateTime before) async {
  final temporary = await getTemporaryDirectory();
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final ours = {
    for (final asset in manifest.listAssets())
      if (asset.startsWith('assets/sounds/')) asset.substring('assets/sounds/'.length),
  };
  await for (final folder in temporary.list(followLinks: false)) {
    if (folder is! Directory) continue;
    try {
      if (_nameOf(folder) == _folder) {
        // A sound that was being written when the app was closed.
        await for (final file in Directory('${folder.path}/sounds').list(followLinks: false)) {
          if (file is File && _part.hasMatch(_nameOf(file)) && await _old(file, before)) await file.delete();
        }
      } else if (_runFolder.hasMatch(_nameOf(folder)) && await _onlySounds(folder, ours, before)) {
        await folder.delete(recursive: true);
      }
    } catch (_) {}
  }
}

Future<bool> _onlySounds(Directory folder, Set<String> ours, DateTime before) async {
  final inside = await folder.list(followLinks: false).take(2).toList();
  if (inside.length != 1 || inside.single is! Directory || _nameOf(inside.single) != 'sounds') return false;
  if (!await _old(folder, before) || !await _old(inside.single, before)) return false;
  await for (final file in (inside.single as Directory).list(followLinks: false)) {
    if (file is! File || !ours.contains(_nameOf(file)) || !await _old(file, before)) return false;
  }
  return true;
}

Future<bool> _old(FileSystemEntity entry, DateTime before) async => (await entry.stat()).modified.isBefore(before);

String _nameOf(FileSystemEntity entry) => entry.path.split(Platform.isWindows ? RegExp(r'[\\/]') : '/').last;
