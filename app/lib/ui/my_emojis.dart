// Your own emojis, on your account: put up here, or saved by holding (touch) or right-clicking (mouse) one in a
// message. They work anywhere, like the emojis of the servers you're in.
import 'dart:async';

import 'package:flutter/foundation.dart' show Uint8List, TargetPlatform, defaultTargetPlatform;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../avatars.dart' show emojiPicture, isGif, squarePicture;
import '../main.dart';
import '../moving_picture.dart';
import '../state.dart';
import 'custom_emoji.dart';
import 'dialogs.dart';
import 'picture_framer.dart';
import 'theme.dart';

/// Picks a picture for an emoji and frames it, as a profile picture is (a GIF goes up as it is, so it keeps moving):
/// (bytes, type, the file's name), or null when cancelled.
Future<(Uint8List, String, String)?> pickEmojiPicture(BuildContext context) async {
  XFile? file;
  try {
    file = await ImagePicker().pickImage(source: ImageSource.gallery);
  } catch (_) {
    if (context.mounted) {
      showError(context, 'Couldn’t open your pictures. Check that the app is allowed to see them.');
    }
    return null;
  }
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  try {
    if (isGif(bytes)) {
      // Framed too: every frame is cropped, so it keeps moving.
      if (!context.mounted) return null;
      final area = await framePicture(context, bytes, emoji: true);
      if (area == null) return null;
      var gif = bytes;
      try {
        gif = await cropMoving(bytes, area, width: 128, height: 128);
      } catch (_) {} // one the cropping can't read goes up as it is
      if (gif.length > 3 * 1024 * 1024) throw 'That GIF is too big. It can be up to 3 MB.';
      return (gif, 'image/gif', file.name);
    }
    final ready = await emojiPicture(bytes);
    if (!context.mounted) return null;
    final area = await framePicture(context, ready, emoji: true);
    if (area == null) return null;
    return (await squarePicture(ready, size: 128, area: area), 'image/png', file.name);
  } catch (e) {
    if (context.mounted) {
      showError(context, e is String ? e : 'That file isn’t a picture the app can read. Try a PNG, JPEG or GIF.');
    }
    return null;
  }
}

/// The list of your emojis, with Upload, Rename and Delete.
class MyEmojisList extends StatefulWidget {
  const MyEmojisList({super.key});
  static const max = 50;

  @override
  State<MyEmojisList> createState() => _MyEmojisListState();
}

class _MyEmojisListState extends State<MyEmojisList> {
  var _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    unawaited(AppScope.of(context).loadMyEmojis().catchError((Object _) {}));
  }

  static bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final mine = state.myEmojis.mine;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined),
              title: Text('Upload an emoji (${mine.length} of ${MyEmojisList.max})'),
              subtitle: Text(
                'Use it anywhere: DMs, group chats and every server. PNG, JPEG or WebP up to 1 MB, GIF up to 3 MB. '
                '${_touch ? 'Hold' : 'Right-click'} an emoji in a message to save it here.',
                style: const TextStyle(color: mutedText),
              ),
              enabled: mine.length < MyEmojisList.max,
              onTap: () => _upload(context, state),
            ),
            for (final e in mine)
              ListTile(
                leading: SizedBox.square(dimension: 36, child: Center(child: CustomEmojiImage(e, size: 32))),
                title: Text(e.code),
                subtitle: e.savedFrom == null ? null : const Text('Saved', style: TextStyle(color: mutedText)),
                trailing: PopupMenuButton<String>(
                  popUpAnimationStyle: popupMotion(context),
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (action) => action == 'rename' ? _rename(context, state, e) : _delete(context, state, e),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'rename',
                      child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Rename')),
                    ),
                    PopupMenuItem(
                      value: 'delete',
                      child: ListTile(
                        leading: Icon(Icons.delete_outline, color: danger),
                        title: Text('Delete', style: TextStyle(color: danger)),
                      ),
                    ),
                  ],
                ),
                onTap: () => _rename(context, state, e),
              ),
          ],
        );
      },
    );
  }

  /// A name made from a file's: letters, digits and _ only.
  static String _nameFrom(String file) {
    final base = file.replaceAll(RegExp(r'\.[^.]*$'), '').replaceAll(RegExp(r'[^A-Za-z0-9_]+'), '_');
    final name = base.replaceAll(RegExp(r'^_+|_+$'), '');
    return name.length > 32 ? name.substring(0, 32) : name;
  }

  Future<void> _upload(BuildContext context, AppState state) async {
    final picked = await pickEmojiPicture(context);
    if (picked == null) return;
    final (picture, type, file) = picked;
    if (!context.mounted) return;
    final name = await askText(
      context,
      title: 'Name the emoji',
      label: 'Name (letters, digits and _)',
      initial: _nameFrom(file),
      action: 'Upload',
    );
    if (name == null) return;
    try {
      state.setMyEmojis(await state.api.addMyEmoji(name, picture, type));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _rename(BuildContext context, AppState state, CustomEmoji emoji) async {
    final name = await askText(
      context,
      title: 'Rename emoji',
      label: 'Name (letters, digits and _)',
      initial: emoji.name,
      action: 'Save',
    );
    if (name == null || name == emoji.name) return;
    try {
      state.setMyEmojis(await state.api.renameMyEmoji(emoji.id, name));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _delete(BuildContext context, AppState state, CustomEmoji emoji) async {
    final sure = await confirm(
      context,
      title: 'Delete ${emoji.code}?',
      message: 'Messages and reactions that used it will show its name instead.',
      action: 'Delete',
    );
    if (!sure) return;
    try {
      state.setMyEmojis(await state.api.deleteMyEmoji(emoji.id));
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }
}
