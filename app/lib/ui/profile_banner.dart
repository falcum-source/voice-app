// The banner across the top of a profile card: their banner picture if they have one, else their banner colour, else
// a colour from their name (the same one their initials are shown on).
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../banners.dart';
import 'theme.dart';
import 'window_active.dart';

class ProfileBanner extends StatefulWidget {
  const ProfileBanner({
    super.key,
    required this.userId,
    required this.username,
    required this.look,
    this.picture,
    this.height = 92,
  });
  final String userId;
  final String username;

  /// Null while their profile is loading: the colour from their name until then.
  final ProfileLook? look;

  /// Shows this picture instead of fetching theirs (a preview of one being chosen).
  final Uint8List? picture;
  final double height;

  /// How tall a banner [width] wide is: always 16:9 (banners are 1920 x 1080), so every card shows the whole of what
  /// was framed when it was chosen, the same as the preview in Settings (ticket #16: a cap on wide screens cropped it).
  static double heightFor(double width) => width / bannerAspect;

  /// The banner's colour without a picture.
  static Color colorOf(String username, ProfileLook? look) =>
      look?.bannerColor == null ? Avatar.colorFor(username) : Color(look!.bannerColor!);

  @override
  State<ProfileBanner> createState() => _ProfileBannerState();
}

class _ProfileBannerState extends State<ProfileBanner> {
  Uint8List? _fetched;
  String? _for; // the version [_fetched] is, or is being fetched for

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(ProfileBanner old) {
    super.didUpdateWidget(old);
    _fetch();
  }

  void _fetch() {
    final version = widget.look?.banner;
    if (widget.picture != null || version == _for) return;
    _for = version;
    if (version == null) {
      _fetched = null;
      return;
    }
    _fetched = Banners.instance.ready(widget.userId, version);
    if (_fetched != null) return;
    Banners.instance.of(widget.userId, version).then((bytes) {
      if (mounted && _for == version) setState(() => _fetched = bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final color = ProfileBanner.colorOf(widget.username, widget.look);
    final picture = widget.picture ?? (widget.look?.banner == null ? null : _fetched);
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [color, Color.lerp(color, Colors.black, .45)!],
          ),
        ),
        child: picture == null
            ? null
            : LayoutBuilder(
                // Decoded about as wide as it's shown (a banner is 1920 across, shown far smaller). Moves only while
                // the app is the window you're using.
                // On a layer of its own, at a width rounded up to a step of 32 (see ServerBanner).
                builder: (context, constraints) => WhileActive(
                  child: RepaintBoundary(
                    child: Image.memory(
                      picture,
                      cacheWidth: constraints.maxWidth.isFinite
                          ? (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context) / 32).ceil() * 32
                          : null,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
