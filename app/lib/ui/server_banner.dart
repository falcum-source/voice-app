// A server's banner picture (16:9, like profile banners): across the top of its channel list and on its invites.
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../banners.dart';
import 'window_active.dart';

class ServerBanner extends StatefulWidget {
  const ServerBanner({super.key, required this.groupId, required this.version, this.height, this.placeholder});
  final String groupId;

  /// The banner's version (from the Group or InviteInfo).
  final String version;

  /// Without one, 16:9 across the width it's given.
  final double? height;

  /// Shown while it loads, or if it can't be (by default, nothing).
  final Widget? placeholder;

  @override
  State<ServerBanner> createState() => _ServerBannerState();
}

class _ServerBannerState extends State<ServerBanner> {
  Uint8List? _bytes;
  String? _for; // the banner [_bytes] is, or is being fetched for

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(ServerBanner old) {
    super.didUpdateWidget(old);
    _fetch();
  }

  void _fetch() {
    final key = '${widget.groupId}@${widget.version}';
    if (key == _for) return;
    _for = key;
    // The old banner stays until the new one is here, so it doesn't flicker.
    final ready = Banners.instance.readyServer(widget.groupId, widget.version);
    if (ready != null) {
      _bytes = ready;
      return;
    }
    Banners.instance.ofServer(widget.groupId, widget.version).then((bytes) {
      if (mounted && _for == key && bytes != null) setState(() => _bytes = bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final shown = bytes == null
        ? (widget.placeholder ?? const SizedBox())
        : LayoutBuilder(
            // Decoded about as wide as it's shown (a banner is 1920 across, shown far smaller). A moving banner only
            // moves while the app is the window you're using: each of its frames redraws the whole window, which
            // kept the app drawing ~40 frames a second behind a game.
            // Painted on a layer of its own (a moving banner's frames don't repaint what's around it), at a width
            // rounded up to a step of 32 so dragging an edge doesn't decode it anew, and restart it, at every pixel.
            builder: (context, constraints) => WhileActive(
              child: RepaintBoundary(
                child: Image.memory(
                  bytes,
                  cacheWidth: constraints.maxWidth.isFinite
                      ? (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context) / 32).ceil() * 32
                      : null,
                  width: double.infinity,
                  height: double.infinity,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, _, _) => widget.placeholder ?? const SizedBox(),
                ),
              ),
            ),
          );
    final height = widget.height;
    return height == null
        ? AspectRatio(aspectRatio: bannerAspect, child: shown)
        : SizedBox(height: height, width: double.infinity, child: shown);
  }
}
