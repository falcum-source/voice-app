// A picture (or GIF) shown big, over everything: from a chat, a GIF or picture link in a chat, or a ticket. Right-click
// it (or press and hold on a phone) for a menu to save or copy it, and the link's address when it came from one.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../picture_clipboard.dart';
import '../pictures.dart';
import 'gif_picker.dart' show favouriteGifFrom, favouriteGifPicture, isLoneGifLink;
import 'media_download.dart';
import 'theme.dart';

/// The picture over everything, as big as fits; pinch or scroll to zoom. Tap outside it, or ✕, to close. The buttons
/// (and the right-click menu) save it (on a phone, into its photos) and copy it. A GIF sent in a chat ([api] and
/// [pictureId] given) or a GIF's [link] also has a star, to favourite it (phones have no hover star); a [link] also
/// has a button to open it.
void showPictureFull(BuildContext context, Uint8List bytes, {Api? api, String? pictureId, String? link}) {
  final gif = pictureType(bytes) == 'image/gif';
  final favourite = api != null && gif && (pictureId != null || (link != null && isLoneGifLink(link)));

  Future<void> copy(BuildContext context) async {
    try {
      await copyPicture(bytes);
      if (context.mounted) showMessage(context, 'Copied');
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  void addFavourite(BuildContext context) => pictureId != null
      ? favouriteGifPicture(context, api!, bytes, pictureId: pictureId)
      : favouriteGifFrom(context, api!, link!);

  void openLink() => launchUrl(Uri.parse(link!), mode: LaunchMode.externalApplication);

  Future<void> menu(BuildContext context, Offset at) async {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    PopupMenuItem<String> item(String value, IconData icon, String label) => PopupMenuItem<String>(
      value: value,
      child: Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)]),
    );
    final picked = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        item('save', Icons.download_rounded, '$saveMediaLabel ${gif ? 'GIF' : 'image'}'),
        item('copy', Icons.copy_rounded, 'Copy image'),
        if (link != null) item('copyLink', Icons.link_rounded, 'Copy link'),
        if (link != null) item('open', Icons.open_in_new_rounded, 'Open link'),
        if (favourite) item('favourite', Icons.star_border_rounded, 'Add to favourite GIFs'),
      ],
    );
    if (!context.mounted) return;
    switch (picked) {
      case 'save':
        await downloadPicture(context, bytes);
      case 'copy':
        await copy(context);
      case 'copyLink':
        await Clipboard.setData(ClipboardData(text: link!));
        if (context.mounted) showMessage(context, 'Copied');
      case 'open':
        openLink();
      case 'favourite':
        addFavourite(context);
    }
  }

  showAppDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .92),
    builder: (context) => Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.pop(context),
            onSecondaryTapUp: (d) => menu(context, d.globalPosition),
            onLongPressStart: (d) => menu(context, d.globalPosition),
            child: InteractiveViewer(
              maxScale: 5,
              // At most twice the screen's size (sharp when zoomed in a little), not a big photo's full size.
              child: Center(
                child: Image(
                  image: ResizeImage(
                    MemoryImage(bytes),
                    width: (MediaQuery.sizeOf(context).width * 2 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                    height: (MediaQuery.sizeOf(context).height * 2 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                    policy: ResizeImagePolicy.fit,
                  ),
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 12,
          right: 12,
          child: SafeArea(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (favourite)
                  IconButton.filledTonal(
                    tooltip: 'Add to favourite GIFs',
                    onPressed: () => addFavourite(context),
                    icon: const Icon(Icons.star_border_rounded),
                  ),
                if (link != null)
                  IconButton.filledTonal(
                    tooltip: 'Open link',
                    onPressed: openLink,
                    icon: const Icon(Icons.open_in_new_rounded),
                  ),
                IconButton.filledTonal(
                  tooltip: saveMediaLabel,
                  onPressed: () => downloadPicture(context, bytes),
                  icon: const Icon(Icons.download_rounded),
                ),
                IconButton.filledTonal(
                  tooltip: 'Copy image',
                  onPressed: () => copy(context),
                  icon: const Icon(Icons.copy_rounded),
                ),
                IconButton.filledTonal(
                  tooltip: 'Close',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
