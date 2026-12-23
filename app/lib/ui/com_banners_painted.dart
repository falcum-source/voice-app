part of 'card_styles.dart';

/// Landscapes in thick paint.
extension _PaintedBanners on _BannerArt {
  /// A shrine gate with snow on its beams, standing on ([x], [y]).
  void _snowyGate(double x, double y, double s) => place(x, y, s, () {
    const wood = 0xff2b2c3c, woodLit = 0xff454a5e, snow = 0xffa9acdf, light = 0xffc9cbf4;
    for (final u in const [-31.0, 29.0]) {
      _lay(_ragged([u - 4.6, 4, u + 4.6, 4, u + 3.4, -76, u - 3.4, -76], .3, 5), wood);
      _lay(_ragged([u - 4.4, 4, u - 1.4, 4, u - 1, -76, u - 3.2, -76], .3, 6), woodLit);
      _lay(_ragged([u - 7, 6, u + 7, 6, u + 6.4, -8, u - 6.4, -8], .6, 7), 0xff20202e);
      _lay(_ragged([u - 7.6, -7, u + 7.6, -7, u + 6, -11, u - 5, -11.6], .9, 8, step: 1.4), snow);
    }
    _lay(_ragged([-46, -58, 44, -56, 44, -65, -46, -67], .4, 9), wood);
    _lay(_ragged([-46, -65, 44, -63, 44, -65.6, -46, -67.6], .9, 10, step: 1.4), snow);
    _lay(_ragged([-56, -93, -30, -86, 0, -83.5, 30, -84, 57, -87, 52, -75, 0, -73, -52, -78], .4, 11), wood);
    _lay(_ragged([-54, -84, 0, -77, 53, -80, 52, -75, 0, -73, -52, -78], .4, 12), woodLit);
    _lay(_ragged([-57, -96, -30, -89, 0, -86.6, 30, -87, 58, -90, 57, -86.6, 30, -83.6, 0, -83, -30, -85.6, -56, -92], .8, 13, step: 1.5), light);
    // The rope between its posts.
    final rope = Path()
      ..moveTo(-28, -58)
      ..quadraticBezierTo(0, -40, 27, -56)
      ..quadraticBezierTo(0, -49, -28, -58);
    c.drawPath(rope, pen(0xff6a4a34));
    c.drawPath(rope, pen(0xff6a4a34, 1.6));
    for (final u in const [-14.0, 0.0, 13.0]) {
      final y = -49.0 + u.abs() * .22;
      _lay(Path()..addPolygon([Offset(u - 2, y), Offset(u + 2, y), Offset(u + 3, y + 5), Offset(u + .6, y + 4.6), Offset(u + 1.6, y + 10), Offset(u - 2, y + 5.4), Offset(u - .6, y + 5)], true), light);
    }
  });

  /// A lantern of stone with snow on its hat; the fire in it is drawn apart.
  void _stoneLamp(double x, double y, double s) => place(x, y, s, () {
    const stone = 0xff232433, edge = 0xff3c4056, snow = 0xffb6b9e8;
    _lay(_ragged([-11, 3, 11, 3, 9.6, -8, -9.6, -8], .5, 3), stone);
    _lay(_ragged([-5, -7, 5, -7, 3.6, -22, -3.6, -22], .5, 4), stone);
    _lay(_ragged([-9.6, -20, 9.6, -20, 8.4, -25, -8.4, -25], .4, 5), edge);
    _lay(_ragged([-7, -24, 7, -24, 6.6, -36, -6.6, -36], .4, 6), stone);
    _lay(_ragged([-14.6, -37.4, 0, -34.6, 14.6, -37.4, 11, -41, 4, -48, -4, -48, -11, -41], .5, 7), stone);
    disc(0, -50, 2.8, edge);
    _lay(_ragged([-14.8, -39, -8, -38.4, 0, -39.6, 8, -38, 14.8, -39, 10, -43, 4, -49, -3, -49, -10, -43], .8, 8, step: 1.3), snow);
    _lay(_ragged([-10, -7.4, 10, -7.4, 8.6, -10.4, -8.6, -10.2], .7, 9, step: 1.3), snow);
    disc(0, -52.4, 2.2, snow);
    round(-4, -33.6, 8, 8, 3.4, 0xff0e0d16);
  });

  /// A log cabin with a snowy roof on ([x], [y]), its windows lit; the light they throw is drawn apart.
  void _logCabin(double x, double y, double s) => place(x, y, s, () {
    const log = 0xff4a2c2a, dark = 0xff2f1c22, edge = 0xff7a4a38, snow = 0xffdce6f8, shade = 0xff9fb6e0;
    _lay(_ragged([-34, 2, 32, 2, 32, -24, -34, -24], .4, 3), log);
    _lay(_ragged([-34, -24, -14, -50, 8, -24], .4, 4), log);
    for (int i = 0; i < 6; i++) {
      line(-34, -1.6 - i * 4.2, 32, -1.6 - i * 4.2, dark, 1);
      line(-34, -3 - i * 4.2, 32, -3 - i * 4.2, edge, .7);
    }
    for (int i = 0; i < 5; i++) {
      line(-31 + i * 3.4, -27.4 - i * 4.2, 4 - i * 3.6, -27.4 - i * 4.2, dark, .9);
    }
    _lay(_ragged([10, -24, 32, -24, 32, 2, 10, 2], .3, 5), 0x552a1626);
    // The long side of the roof, then the edge over the gable.
    _lay(_ragged([-14, -56, 24, -53, 39, -23, 9, -21], .7, 6), shade);
    _lay(_ragged([-14, -57.6, 24, -54.6, 36, -31, 6, -33], .9, 7), snow);
    _lay(_ragged([-14, -58, -10, -54, 12, -21, 8, -19, -14, -48, -36, -19, -40, -22], .7, 8, step: 1.8), snow);
    _lay(_ragged([-14, -48, 8, -19, 5, -19, -14, -44, -33, -19, -36, -19], .4, 9), 0xff241620);
    box(14, -66, 8, 14, 0xff54424e);
    box(14, -66, 3, 14, 0xff7a6470);
    _lay(_ragged([12.6, -65, 23.4, -65, 22, -69, 14, -69], .5, 10, step: 1.4), snow);
    for (final (u, v, w, h) in const [(-28.0, -20.0, 10.0, 11.0), (17.0, -20.0, 11.0, 11.0), (-18.0, -38.0, 8.0, 8.0)]) {
      box(u - 1.2, v - 1.2, w + 2.4, h + 2.4, dark);
      box(u, v, w, h, 0xffffc24a);
      box(u + 1, v + 1, w * .5, h * .5, 0xfffff0a0);
      line(u + w / 2, v, u + w / 2, v + h, dark, 1);
      line(u, v + h / 2, u + w, v + h / 2, dark, 1);
      _lay(_ragged([u - 2, v + h + 2.4, u + w + 2, v + h + 2.4, u + w + 1, v + h + .4, u - 1, v + h + .4], .4, 11, step: 1.4), snow);
    }
    box(-13, -18, 11, 20, dark);
    box(-11.6, -16.6, 8.2, 18.6, 0xff8a4a30);
    disc(-5, -7, .8, 0xffffd88a);
    // Firewood by the wall.
    for (int i = 0; i < 9; i++) {
      disc(36.0 + (i % 4) * 4.4 + (i ~/ 4) * 2.2, -1.6 - (i ~/ 4) * 4, 2.2, 0xffb07a50);
      disc(36.0 + (i % 4) * 4.4 + (i ~/ 4) * 2.2, -1.6 - (i ~/ 4) * 4, 2.2, dark, .7);
    }
    _lay(_ragged([32, -11, 54, -9, 50, -14, 36, -15], .7, 12, step: 1.4), snow);
  });

  /// A paper lantern on a little raft, seen from the side.
  void _raftLamp() {
    _lay(_ragged([-6, 1.6, 6, 1.6, 7, -.6, -7, -.6], .3, 3), 0xff3a2030);
    _lay(Path()..addPolygon(const [Offset(-4.6, -.6), Offset(4.6, -.6), Offset(5.2, -11), Offset(-5.2, -11)], true), 0xffff9a42);
    _lay(Path()..addPolygon(const [Offset(-3, -.6), Offset(3, -.6), Offset(3.2, -9.4), Offset(-3.2, -9.4)], true), 0xffffc860);
    oval(0, -4, 1.8, 3, 0xfffff4b4);
    line(0, -.6, 0, -11, 0x88a84a28, .7);
    line(-5.2, -11, 5.2, -11, 0xff8a3a28, 1.1);
  }

  bool drawPainted(String id) {
    final x = mid, seen = narrow;
    switch (id) {
      case 'lantern-steps':
        final gate = x + (seen ? 10 : 30);
        double ground(double u) => 108 - 11 * exp(-pow((u - gate) / 74, 2)) - 20 * (1 - exp(-pow((u - gate - 20) / 260, 4))) + _land(u, 5, 2);
        const flames = [(-.92, 24.0, .9), (-.74, 8.0, .62), (-.6, 34.0, 1.15), (-.42, 12.0, .7), (-.3, 30.0, 1.0), (.3, 11.0, .66), (.47, 27.0, .95), (.63, 6.0, .6), (.8, 20.0, .86), (.97, 34.0, 1.1), (1.3, 10.0, .7), (1.5, 28.0, 1.0)];
        Iterable<(int, double, double, double)> cages() sync* {
          for (final (i, (u, deep, s)) in flames.indexed) {
            final at = gate + u * (seen ? 250 : 420);
            if (at > -10 && at < end + 10) yield (i, at, ground(at) + deep, s);
          }
        }

        still(1, () {
          _heaven([0xff16275c, 0xff1a4872, 0xff2c7389], to: 116);
          _wisps((end / 110).round(), const [0x5528648a, 0x553b7f98, 0x4489b4c0], 6, y2: 90, turn: -.2, long: 170, thick: 17);
          const cloud = [0xff28607c, 0xff3b7b92, 0xff5b98a8, 0xff8fbcc2];
          _cumulus(gate - 290, 116, 300, 92, cloud, 4, sun: 1, lean: .3);
          _cumulus(gate + 220, 112, 330, 74, cloud, 9, lean: .4);
          _cumulus(gate - 10, 112, 150, 44, const [0xff2f6c86, 0xff4f8fa2, 0xff86b8bf, 0xffd2dfd8], 13);
          _cumulus(gate + 470, 116, 260, 90, cloud, 21);
          disc(x - (seen ? 120 : 250), 26, 11, 0xffa9c0cc);
          for (final (u, v, r) in const [(-3.0, -2.0, 3.0), (3.0, 2.4, 2.4), (-1.0, 5.0, 1.8), (4.0, -4.0, 1.6)]) {
            disc(x - (seen ? 120 : 250) + u, 26 + v, r, 0x66587a92);
          }
          // Boulders behind the first drifts.
          const rock = [0xff232333, 0xff343349, 0xff4a4a68, 0xff9a9dd4];
          _boulder(gate - 205, 112, 110, 46, rock, 3);
          _boulder(gate + 262, 116, 180, 74, rock, 9, sun: 1);
          _boulder(gate - 480, 120, 150, 50, rock, 12);
          _drifts(ground, 4, 12, const [0xffb4b6ea, 0xff8f92d0, 0xff5c63a0], 3);
          _brushed((u) => ground(u) + 6, 152, (end / 40).round(), 0xff33355a, 14, long: 40, thick: 6);
          _brushed((u) => ground(u) + 6, 152, (end / 60).round(), 0xff23233a, 16, long: 30, thick: 5);
          _brushed(ground, 150, (end / 14).round(), 0xffc6c8f6, 15, long: 26, thick: 2.2);
          for (final (u, y, w) in const [(-150.0, 141.0, 44.0), (150.0, 145.0, 56.0), (-330.0, 146.0, 60.0), (330.0, 136.0, 40.0)]) {
            _boulder(gate + u, y, w, w * .36, rock, (w + u).round());
          }
          // The steps up to the gate.
          for (int i = 0; i < 9; i++) {
            final t = i / 8, y = 99 + 52 * pow(t, 1.25).toDouble(), w = 25 + 36 * t, u = gate - 34 * t * t;
            _lay(_ragged([u - w, y + 1, u + w, y, u + w + 2, y + 2.4 + 3 * t, u - w - 2, y + 2.6 + 3 * t], .8, 30 + i), 0xff2a2c46);
            _lay(_ragged([u - w, y - 1.6 - 2 * t, u + w, y - 2 - 2 * t, u + w, y + .6, u - w, y + 1], .9, 50 + i, step: 1.7), i.isEven ? 0xff9da0da : 0xffb0b3e8);
          }
          _snowyGate(gate, 101, .98);
          _stoneLamp(gate - 66, 134, .98);
          _stoneLamp(gate + 60, 131, .92);
          for (final (i, u, y, s) in cages()) {
            // Its light on the snow about it.
            _brushed((_) => y - 5, y + 9, 5, 0x99e8a8a8, 60 + i, long: 26 * s, thick: 4, from: u - 18 * s, to: u + 18 * s);
            _cage(u, y, s, lean: .05 * sin(u));
          }
        });
        for (final (i, u, y, s) in cages()) {
          _cageLight(u, y, s, i);
        }
        for (final (i, (u, y, s)) in [(gate - 66, 134.0, .98), (gate + 60, 131.0, .92)].indexed) {
          final on = .85 + .15 * sin(phase * 2 + i * 2);
          glow(u, y - 29.5 * s, 26, _thin(0xffffa23a, .7 * on));
          disc(u, y - 29.4 * s, 3.2 * s, 0xffffd23e);
          disc(u, y - 29.4 * s, 1.8 * s, 0xfffff6a0);
        }
      case 'first-snow':
        double far(double u) => 100 - 26 * exp(-pow((u - x - 120) / 170, 2)) + _land(u, 5, 1);
        double left(double u) => 88 + (u - (x - 330)) * .2 + _land(u, 4, 3);
        double right(double u) => 150 - (u - (x + 30)) * (seen ? .3 : .21) + _land(u, 3, 5);
        double near(double u) => min(left(u), right(u));
        still(1, () {
          _heaven([0xff7f86c4, 0xffd69cb8, 0xffffc3a8, 0xffffdcc0], to: 112);
          _cumulus(x - 330, 92, 420, 88, const [0xffdba0b6, 0xfff0b8b2, 0xffffd0b8, 0xffffe9cf], 5, sun: 1);
          _cumulus(x - 90, 100, 260, 60, const [0xffa98fc0, 0xffcf9fbc, 0xfff0b0ac, 0xffffcdb4], 17, sun: -1, lean: .5);
          _cumulus(x + 130, 104, 250, 108, const [0xff6fa0d2, 0xff97bfe4, 0xffd5dcea, 0xfffff3e2], 8, lean: .5);
          _cumulus(x + 390, 104, 330, 96, const [0xff5a7fbc, 0xff7499cc, 0xff94b6de, 0xffbdd3ea], 23);
          _wisps((end / 160).round(), const [0x66f6b8b4, 0x559a86c4], 6, y2: 60, turn: -.24, long: 180, thick: 16);
          _slashes((end / 60).round(), 0xddfff4ee, 4, from: x - 220);
          _gulls(x - 40, 40, 6, 0xfffff4ee, 3);
          const alp = [0xff5b7fb8, 0xff93a8d6, 0xff8fb0dc, 0xfffbeef0];
          _mountain(x + 60, 112, 260, 58, alp, 3, snow: .7);
          _mountain(x - 70, 112, 190, 38, const [0xff7f8fc4, 0xffb0a6d0, 0xff9db4de, 0xfff6e4ea], 11, snow: .7);
          _mountain(x + 230, 114, 330, 74, alp, 6, snow: .8);
          _mountain(x + 470, 114, 300, 60, alp, 15, snow: .8);
          _mountain(x - 380, 112, 300, 50, const [0xff7f8fc4, 0xffb0a6d0, 0xff9db4de, 0xfff6e4ea], 14, snow: .7);
          _haze(104, 30, 0x88b9cbe8);
          _shadeDown(_under((u) => far(u) + 8), const [0xff4f78ae, 0xff335a90], 80, 140);
          _forest((u) => far(u) + 10, 10, 20, 5, 0xff3e669e, 5);
          _haze(118, 14, 0x557ba0d0);
          _forest((u) => far(u) + 24, 14, 26, 6.4, 0xff2c4f84, 6, lit: 0xff5d7a90);
          _forest((u) => far(u) + 42, 18, 32, 8, 0xff20406f, 7, lit: 0xff6b7f62);
          _forest((u) => far(u) + 56, 18, 30, 8, 0xff19345e, 9, lit: 0xff54705e);
          _haze(140, 30, 0x774f7ab4);
          final snow = _under(near, rough: .8, seed: 8);
          _shadeDown(snow, const [0xffc9d8f2, 0xff8fb0de, 0xff6a90c8], 92, 150);
          c.save();
          c.clipPath(snow);
          _brushed(near, 156, (end / 22).round(), 0xff86a9da, 21, long: 150, thick: 13);
          _brushed(near, 156, (end / 40).round(), 0xff6188c2, 22, long: 90, thick: 9);
          _brushed(near, 156, (end / 26).round(), 0xffdde8f8, 23, long: 140, thick: 8);
          _brushed(near, 156, (end / 30).round(), 0xfff4f4fb, 25, long: 90, thick: 4);
          _brushed(near, 156, (end / 40).round(), 0xffffe6d8, 24, long: 80, thick: 4, from: x + 60);
          c.restore();
          final d = _Dice(12);
          const cold = [0xff14294c, 0xff1f3f6c, 0xff2f5a8c, 0xff6f9ed4], warm = [0xff182c44, 0xff27465a, 0xffb39a3e, 0xff7fa8d8], young = [0xff2f5688, 0xff4a78ae, 0xff7fa8d6, 0xffe4eefb];
          for (int i = 0; i < end / 34; i++) {
            final u = d.between(0, end);
            if ((u - x - 20).abs() < 110) continue;
            _pine(u, near(u) + d.between(4, 26), d.between(24, 44), young, 100 + i, bare: .04, wide: .3, white: .8, lit: .4);
          }
          for (final (u, deep, h, tones, seed) in <(double, double, double, List<int>, int)>[
            (-455, 14, 128, cold, 1), (-385, 6, 104, cold, 2), (-300, 10, 122, warm, 3), (-228, 12, 98, warm, 4), (-160, 24, 128, cold, 5), //
            (150, 6, 100, warm, 6), (214, 12, 134, warm, 7), (300, 6, 120, cold, 8), (372, 14, 138, warm, 9), (-520, 4, 110, cold, 10),
          ]) {
            final at = x + u * (seen ? .62 : 1);
            if (at < -30 || at > end + 30) continue;
            _pine(at, near(at) + deep, h, tones, 40 + seed, bare: .22, wide: .22, lit: tones == warm ? .62 : .4, white: .3, barkLit: tones == warm ? 0xffc06a3c : 0xff4a4a6a, sun: u > 0 ? -1 : 1);
          }
        });
      case 'floating-lights':
        const shore = 82.0;
        const hills = [0xff1f2558, 0xff30386f, 0xff4a5594, 0xff8f97cc], pine = 0xff151c44;
        void shoreline() {
          _mountain(x + 40, shore + 2, 330, 58, hills, 7, snow: .5, sun: 1);
          _mountain(x - 230, shore + 2, 340, 46, hills, 9, snow: .42, sun: 1);
          _mountain(x + 330, shore + 2, 360, 50, hills, 13, snow: .42);
          _mountain(x - 540, shore + 2, 360, 52, hills, 4, snow: .42, sun: 1);
          _forest((u) => shore - 5 + _land(u, 4, 3), 8, 20, 5, 0xff222a5c, 5);
          _forest((u) => shore - 1 + _land(u, 2, 1), 7, 15, 4, pine, 6);
        }

        still(1, () {
          _heaven([0xff141d50, 0xff33337a, 0xff7a5a9c, 0xffc8869c], to: 88);
          _wisps((end / 170).round(), const [0x445a56a8, 0x44a86aa8], 8, y: 20, y2: 74, turn: -.06, long: 190, thick: 10);
          _cumulus(x - 330, 86, 360, 42, const [0xff4c468c, 0xff6d5a9e, 0xff9c74aa, 0xffd094b0], 6, sun: 1);
          _cumulus(x + 260, 86, 380, 50, const [0xff4c468c, 0xff6d5a9e, 0xff9c74aa, 0xffd094b0], 12);
        });
        _nightStars((end / 12).round(), 50, 0xfffff0e0, 5);
        still(4, () {
          disc(x + 126, 20, 13, 0xfff6e2c4);
          for (final (u, v, r) in const [(-4.0, -3.0, 3.4), (4.0, 3.0, 2.6), (-2.0, 6.0, 2.0)]) {
            disc(x + 126 + u, 20 + v, r, 0x55c89a9c);
          }
          shoreline();
          _shadeDown(Path()..addRect(Rect.fromLTRB(0, shore, end, 154)), const [0xffa8789c, 0xff4a4a8c, 0xff1c2458], shore, 150);
          _mirrored(shore, .74, shoreline);
          _water(shore, const [0x33404488, 0x88303a80, 0xdd141b4a], const [0x883c4288, 0x775a5aa0, 0x66b0809c, 0xaa1a2254], 21, long: 90);
          // The moon's path.
          _brushed((_) => shore + 2, 150, 26, 0xbbf6dcc0, 31, long: 22, thick: 2.4, from: x + 108, to: x + 144);
        });
        for (int i = 0; i < 16; i++) {
          final u = end * ((i + .5) * .618034 % 1), deep = _strewn(i, 8), s = .5 + .85 * deep, y = shore + 7 + 54 * deep + .7 * sin(phase + i * 1.7);
          if (u > x - 240 && u < x - 92 && deep > .25) continue;
          final sway = u + 2.4 * sin(phase + i * 2.3), on = .84 + .16 * sin(phase * 2 + i * 2.7);
          glow(sway, y - 5 * s, 25 * s, _thin(0xffff9a3a, .55 * on));
          for (int j = 0; j < 4; j++) {
            line(sway - (4 - j) * s, y + (3.4 + j * 2.6) * s, sway + (4 - j) * s, y + (3.4 + j * 2.6) * s, _thin(0xffffb050, (.62 - j * .13) * on), 1.3 * s);
          }
          sprite(2, sway, y, const Rect.fromLTRB(-8, -13, 8, 3), _raftLamp);
        }
        still(3, () {
          // A jetty, and someone sitting at its end.
          const plank = 0xff2a2142, lit = 0xff6a4a6a;
          final u = x - 120;
          for (final v in const [-70.0, -34.0, 2.0]) {
            box(u + v, 118, 4, 24, 0xff1a1634);
          }
          _lay(_ragged([u - 110, 124, u + 12, 114, u + 12, 118.4, u - 110, 131], .5, 5), plank);
          _lay(_ragged([u - 110, 124, u + 12, 114, u + 12, 115.6, u - 110, 126.6], .5, 6), lit);
          place(u - 2, 115, 1, () {
            shape(0xff141230, 'M-7 1C-9-10-6-17-1-18C4-17 6-11 6-6L13-3L14 7H11L10 1L2 2Z');
            disc(-.6, -21.6, 4.2, 0xff141230);
            line(-6, -12, -7, -3, 0xffc07a7a, .9);
            arc(-.6, -21.6, 4.2, 2.4, 1.8, 0xffd08a80, .9);
          });
        });
      case 'amber-valley':
        double back(double u) => 92 + _land(u, 7, 2) + 14 * exp(-pow((u - x - 20) / 120, 2));
        double field(double u) => 112 - 10 * (1 - exp(-pow((u - x - 10) / 210, 2))) + _land(u, 4, 5);
        const red = [0xff5c1c22, 0xffa03522, 0xffdc5f2a, 0xffffa04a], gold = [0xff844018, 0xffc6761f, 0xfff0a834, 0xffffdb74], rust = [0xff6a2c1a, 0xffb4521e, 0xffe88430, 0xffffc060];
        still(1, () {
          _heaven([0xff6f9cc0, 0xffc9cdbc, 0xffffe0a8, 0xffffc98a], to: 104);
          _wisps((end / 170).round(), const [0x55ffe8c4, 0x449ab8c8], 4, y2: 60, turn: -.1, long: 200, thick: 11);
          _cumulus(x - 260, 100, 420, 70, const [0xffc9a89a, 0xffe6c3a0, 0xfffadcae, 0xfffff4d6], 8, sun: 1);
          _cumulus(x + 340, 100, 380, 82, const [0xffc9a89a, 0xffe6c3a0, 0xfffadcae, 0xfffff4d6], 15);
          disc(x + 70, 40, 34, 0x44fff4c0);
          disc(x + 70, 40, 15, 0xfffff6cc);
          const alp = [0xff6f86a8, 0xff9aa6ba, 0xffb4c4d4, 0xfffbeed8];
          _mountain(x - 60, 104, 260, 62, alp, 5, snow: .56, sun: 1);
          _mountain(x + 180, 104, 300, 54, alp, 8, snow: .5);
          _mountain(x - 330, 104, 320, 48, alp, 12, snow: .4, sun: 1);
          _mountain(x + 460, 104, 300, 50, alp, 14, snow: .4);
          _haze(98, 24, 0x99ffdca4);
          _lay(_under(back, rough: .8), 0xff8a6a3c);
          final d = _Dice(7);
          // Woods on the far slopes.
          for (final (tone, i) in [(0xff6a4230, 0), (0xff9c4a28, 1), (0xffc87a2c, 2), (0xffe8a83c, 3)]) {
            final path = Path();
            for (double u = -6; u < end + 6; u += d.between(5, 11)) {
              for (int j = 0; j < 2; j++) {
                _leaves(path, u, back(u) - 3 + j * 7 + d.between(-2, 3) - i, d.between(4, 6.6) * (1 - i * .16), d);
              }
            }
            _lay(path, tone);
          }
          _forest((u) => back(u) + 9, 12, 24, 22, 0xff2c4038, 6, lit: 0xff5c6a3a);
          _drifts(field, 3, 15, const [0xfff6c65c, 0xffd8963a, 0xff9a5a28], 4);
          _tufts(field, 152, (end / 3).round(), 0xffffd878, 8, tall: 5);
          _tufts(field, 152, (end / 4).round(), 0xff8a4e24, 9, tall: 5);
          // The river down the valley.
          final river = _ragged([x + 6, 107, x + 26, 107, x + 14, 114, x + 40, 121, x + 8, 130, x + 46, 153, x - 74, 153, x - 44, 131, x - 10, 121, x - 14, 113], 1, 9);
          _lay(river, 0xff5f8fae);
          c.save();
          c.clipPath(river);
          _brushed((_) => 106, 152, 26, 0xffa8c8cc, 10, long: 40, thick: 2.6, from: x - 80, to: x + 60);
          _brushed((_) => 106, 152, 14, 0xffffe2a8, 11, long: 30, thick: 2.2, from: x - 60, to: x + 50);
          _brushed((_) => 112, 152, 12, 0xff3c6888, 12, long: 34, thick: 3, from: x - 80, to: x + 60);
          c.restore();
          const stone = [0xff4a3a3c, 0xff76605a, 0xffd8a878, 0];
          for (final (u, y, w) in const [(-84.0, 148.0, 26.0), (-50.0, 131.0, 16.0), (52.0, 137.0, 20.0), (40.0, 121.0, 11.0), (66.0, 149.0, 30.0)]) {
            _boulder(x + u, y, w, w * .5, stone, w.round(), sun: 1);
          }
          for (final (u, deep, h, w, tones, seed) in <(double, double, double, double, List<int>, int)>[
            (-490, 12, 100, 100, gold, 1), (-395, 6, 84, 84, red, 2), (-300, 18, 118, 110, rust, 3), (-196, 8, 86, 86, gold, 4), (-126, 20, 100, 84, red, 5), //
            (112, 10, 90, 84, gold, 6), (196, 18, 116, 108, red, 7), (298, 8, 92, 96, rust, 8), (388, 18, 120, 110, gold, 9),
          ]) {
            final at = x + u * (seen ? .62 : 1);
            if (at < -50 || at > end + 50) continue;
            _broadleaf(at, field(at) + deep, h, w, tones, 0xff3a2026, seed, sun: u < 70 ? 1 : -1);
          }
          _dabs((u) => field(u) + 10, 152, (end / 5).round(), 0xffe8602c, 14);
          _dabs((u) => field(u) + 10, 152, (end / 6).round(), 0xffffb840, 15);
        });
        _glints(14, 110, 150, 0xfffff4d0, 4, from: x - 50, to: x + 34, long: 9);
      case 'blossom-road':
        double hill(double u) => 106 - 12 * (1 - exp(-pow((u - x) / 190, 2))) + _land(u, 3, 4);
        const pink = [0xff94507e, 0xffcc78a6, 0xfff4a6c6, 0xffffdeea], pale = [0xffa8669a, 0xffdc94bc, 0xffffc4da, 0xfffff0f4];
        still(1, () {
          _heaven([0xff5f86d4, 0xffa9bdf0, 0xfff4d3e4, 0xffffe6dc], to: 106);
          _cumulus(x - 280, 104, 430, 80, const [0xffa9b4e4, 0xffcdcdf0, 0xfff2deee, 0xfffffaf6], 4, sun: 1);
          _cumulus(x + 300, 104, 420, 92, const [0xffa9b4e4, 0xffcdcdf0, 0xfff2deee, 0xfffffaf6], 9);
          _wisps((end / 200).round(), const [0x55ffffff, 0x44ffd8ea], 5, y2: 60, turn: -.08, long: 180, thick: 9);
          _mountain(x + 10, 108, 330, 74, const [0xff6f82c4, 0xff94a2da, 0xffc2ccf2, 0xfffff6f4], 21, snow: .62, sun: -1);
          _haze(102, 26, 0xaaf6d8ea);
          _forest((u) => hill(u) - 2, 8, 16, 7, 0xff7f8fc0, 3);
          for (double u = -10; u < end + 30; u += 46) {
            _broadleaf(u + 14 * sin(u), hill(u) + 2, 34, 42, const [0xffb07aae, 0xffd898c2, 0xfff6bcd6, 0xffffe4ee], 0xff6a4a6e, (u / 9).round() + 40);
          }
          _drifts(hill, 3, 15, const [0xffc8dc7c, 0xff8fb45c, 0xff56804e], 6);
          _tufts(hill, 152, (end / 3).round(), 0xffd8ea90, 8, tall: 4.4);
          _tufts(hill, 152, (end / 4).round(), 0xff4c7a4c, 9, tall: 5);
          // The road up to a small pavilion.
          _lay(_ragged([x + 2, 107, x + 16, 107, x + 12, 117, x + 32, 130, x + 70, 154, x - 62, 154, x - 20, 131, x - 4, 118], .9, 11), 0xffe8c8b0);
          _brushed((_) => 110, 152, 16, 0xfffbe4d0, 12, long: 34, thick: 3, from: x - 26, to: x + 34);
          _brushed((_) => 118, 152, 12, 0xffc49a94, 13, long: 28, thick: 2.6, from: x - 30, to: x + 40);
          place(x + 10, 108, .95, () {
            for (final u in const [-15.0, -5.0, 5.0, 15.0]) {
              box(u - 1.2, -19, 2.4, 20, 0xffa83c3c);
            }
            box(-18, -2, 36, 3.4, 0xff7a4a50);
            _lay(_ragged([-25, -17, -13, -29, 13, -29, 25, -17, 20, -18.6, -20, -18.6], .3, 5), 0xff3f5474);
            _lay(_ragged([-14, -29, -7, -37, 7, -37, 14, -29], .3, 6), 0xff4f6890);
            _lay(_ragged([-24, -17.6, -12.6, -28.6, -3, -28.6, -10, -18.6], .3, 7), 0xff6f8ab4);
            box(-.9, -42, 1.8, 6, 0xffe0b060);
          });
          // A fence along the grass.
          for (final way in const [-1, 1]) {
            for (int i = 0; i < 12; i++) {
              final u = x + way * (52 + i * 27.0) + (way > 0 ? 12 : -14), y = 130 - 1.6 * i + 9 * exp(-i / 2);
              if (u < -30 || u > end + 30) continue;
              line(u, y, u, y - 13, 0xff7a5a58, 2.6);
              line(u - .8, y, u - .8, y - 13, 0xffc89a86, .9);
              final v = 130 - 1.6 * (i + 1) + 9 * exp(-(i + 1) / 2);
              line(u, y - 10, u + way * 27, v - 10, 0xffa87c70, 1.8);
              line(u, y - 5.4, u + way * 27, v - 5.4, 0xff8a6460, 1.6);
            }
          }
          for (final (u, deep, h, w, tones, seed) in <(double, double, double, double, List<int>, int)>[
            (-470, 22, 128, 150, pink, 1), (-330, 14, 108, 126, pale, 2), (-215, 26, 124, 134, pink, 3), (-108, 12, 78, 82, pale, 4), //
            (124, 12, 82, 88, pink, 5), (240, 26, 128, 140, pale, 6), (372, 16, 112, 130, pink, 7),
          ]) {
            final at = x + u * (seen ? .66 : 1);
            if (at < -60 || at > end + 60) continue;
            _broadleaf(at, hill(at) + deep, h, w, tones, 0xff4a2c42, seed, sun: u < 0 ? 1 : -1, lean: u < 0 ? .08 : -.08);
          }
          _dabs((u) => hill(u) + 6, 152, (end / 4).round(), 0xffffc8dc, 14);
          _dabs((u) => hill(u) + 6, 152, (end / 9).round(), 0xfff48fb6, 15);
        });
      case 'warm-cabin':
        double snow(double u) => 106 + _land(u, 6, 1) - 12 * (1 - exp(-pow((u - x) / 230, 2)));
        still(1, () {
          _heaven([0xff162a5e, 0xff2f5290, 0xff7a88c0, 0xffe0a8a8], to: 104);
          _wisps((end / 170).round(), const [0x445a78b8, 0x55b48ab4], 3, y: 10, y2: 74, turn: -.14, long: 200, thick: 13);
          _cumulus(x - 300, 102, 360, 54, const [0xff4a639e, 0xff7180b8, 0xffa894bc, 0xffe6b4b4], 7, sun: 1);
          _cumulus(x + 330, 102, 360, 66, const [0xff4a639e, 0xff7180b8, 0xffa894bc, 0xffe6b4b4], 16);
          const alp = [0xff324e8a, 0xff4e6aa6, 0xff7f98cc, 0xffd8d6ee];
          _mountain(x - 150, 108, 330, 70, alp, 8, snow: .7, sun: 1);
          _mountain(x + 200, 108, 360, 78, alp, 3, snow: .7);
          _mountain(x - 450, 108, 330, 60, alp, 19, snow: .6, sun: 1);
          _haze(100, 22, 0x887f92c8);
          _forest((u) => snow(u) - 1, 14, 30, 6, 0xff223f74, 5);
          _forest((u) => snow(u) + 3, 14, 32, 8, 0xff183058, 6, lit: 0xff3a5c8c);
          _drifts(snow, 4, 12, const [0xffc4d2f0, 0xff8aa2d6, 0xff4c659e], 5);
          _brushed((u) => snow(u) + 4, 152, (end / 50).round(), 0xff3c5490, 9, long: 50, thick: 6);
          _brushed(snow, 150, (end / 16).round(), 0xffe4ebfb, 10, long: 30, thick: 2.2);
          const dark = [0xff101f40, 0xff1a3560, 0xff2f5688, 0xff9ab4e0], warm = [0xff14233e, 0xff24405a, 0xffb0803e, 0xffa4bce4];
          for (final (u, deep, h, tones, seed) in <(double, double, double, List<int>, int)>[
            (-440, 10, 110, dark, 1), (-370, 18, 130, dark, 2), (-280, 8, 92, dark, 3), (-190, 16, 112, warm, 4), (-104, 4, 84, warm, 5), //
            (96, 4, 96, warm, 6), (160, 14, 122, warm, 7), (246, 8, 96, dark, 8), (330, 18, 134, dark, 9), (408, 10, 110, dark, 10), (-520, 14, 116, dark, 11),
          ]) {
            final at = x + u * (seen ? .7 : 1);
            if (at < -30 || at > end + 30) continue;
            _pine(at, snow(at) + deep, h, tones, 70 + seed, wide: .23, bare: .12, white: .6, lit: tones == warm ? .5 : .3, sun: u < 0 ? 1 : -1);
          }
          _logCabin(x, 124, 1.02);
          // What the windows throw on the snow.
          _brushed((_) => 126, 146, 12, 0xddffc88a, 21, long: 34, thick: 4, from: x - 34, to: x + 34);
          _brushed((_) => 126, 140, 7, 0xeeffe6a8, 22, long: 24, thick: 2.6, from: x - 28, to: x + 26);
          for (int i = 0; i < 9; i++) {
            oval(x - 12 - i * 9.0 + 3 * sin(i * 2), 130 + i * 2.6, 2.2, 1, 0xff4c659e);
          }
          for (final (u, y, w) in const [(74.0, 138.0, 34.0), (-96.0, 146.0, 42.0), (140.0, 149.0, 40.0)]) {
            _boulder(x + u, y, w, w * .44, const [0xff202c50, 0xff34446e, 0xff50649a, 0xffc4d2f0], w.round());
          }
        });
        _vapour(x + 18, 56, 60, 9, 7, 0xffd4d8f0, drift: 18, thick: .85);
        final hearth = .8 + .12 * sin(phase * 2) + .08 * sin(phase * 5);
        glow(x - 23, 110, 34, _thin(0xffffa84a, .5 * hearth));
        glow(x + 23, 110, 34, _thin(0xffffa84a, .5 * hearth));
        glow(x - 14, 90, 20, _thin(0xffffa84a, .4 * hearth));
      case 'storm-light':
        const sea = 100.0;
        final tower = x + 14;
        still(1, () {
          _heaven([0xff182a3c, 0xff34505e, 0xffc98a64, 0xffffc890], stops: const [0, .5, .86, 1], to: sea + 2);
          // Thunderheads standing on both sides of the light, their rims catching the low sun.
          const back = [0xff33424e, 0xff4a545e, 0xff7a6c6c, 0xffc89478], storm = [0xff14222e, 0xff20323f, 0xff34485a, 0xff6a6e78];
          _cumulus(tower - 130, 100, 420, 64, back, 3, sun: 1);
          _cumulus(tower + 190, 100, 400, 70, back, 8);
          _cumulus(tower - 350, 100, 440, 108, storm, 5, sun: 1);
          _cumulus(tower + 350, 100, 420, 112, storm, 6);
          _cumulus(tower - 680, 100, 420, 88, storm, 12, sun: 1);
          _cumulus(tower + 660, 100, 420, 88, storm, 13);
          _wisps((end / 130).round(), const [0xaa1c303e, 0x99283c4a, 0x55ffc890], 6, y: 88, y2: 98, turn: -.03, long: 210, thick: 6);
          _wisps((end / 150).round(), const [0x88101c28, 0x66283c4a], 16, y: 0, y2: 26, turn: -.05, long: 260, thick: 14);
          _water(sea, const [0xff5a7478, 0xff274a58, 0xff10262f], const [0xff3c626c, 0xff1b3a47, 0xff86a09c, 0xffe0a880], 7, long: 80, thick: 4);
        });
        // The lamp goes round once a loop.
        final turn = sin(phase), reach = cos(phase);
        if (reach.abs() > .02) {
          final way = reach > 0 ? 1 : -1, wide = 9 + 30 * turn.abs();
          c.drawPath(
            Path()
              ..moveTo(tower, 26)
              ..lineTo(tower + way * 420 * reach.abs(), 26 - wide * .7)
              ..lineTo(tower + way * 420 * reach.abs(), 26 + wide)
              ..close(),
            pen(0xffffffff)..shader = RadialGradient(colors: [const Color(0xbbfff0b8), const Color(0x00fff0b8)]).createShader(Rect.fromCircle(center: Offset(tower, 26), radius: max(20, 400 * reach.abs()))),
          );
          ink.shader = null;
        }
        still(2, () {
          // Rows of swell with their white crests, the last one breaking on the rock.
          for (int row = 0; row < 3; row++) {
            double swell(double u) => 110 + row * 13 + (4 + row * 2) * sin(u * (.05 - row * .008) + row * 2) + _land(u, 3, row * 3.0);
            final wave = _under(swell, rough: .8, seed: 20 + row);
            _shadeDown(wave, [const [0xff3f6a72, 0xff315c68, 0xff254c5a][row], const [0xff1f4450, 0xff163844, 0xff0e2832][row]], 104 + row * 13, 130 + row * 13);
            c.save();
            c.clipPath(wave);
            _brushed(swell, 116 + row * 14, (end / 26).round(), 0xffd8e4dc, 30 + row, long: 46, thick: 3.4);
            _brushed(swell, 134 + row * 13, (end / 20).round(), 0xff6f9698, 40 + row, long: 50, thick: 3);
            _brushed((u) => swell(u) + 6, 150, (end / 22).round(), 0xff0f2c38, 50 + row, long: 54, thick: 4);
            c.restore();
          }
          const rock = [0xff10191f, 0xff223038, 0xffb07a5c, 0];
          _boulder(tower + 76, 152, 150, 40, rock, 5);
          _boulder(tower - 66, 154, 120, 30, rock, 11, sun: 1);
          _lay(_ragged([tower - 62, 154, tower - 44, 126, tower - 30, 108, tower - 20, 96, tower + 22, 94, tower + 46, 108, tower + 60, 128, tower + 96, 154], 1.6, 8), rock[0]);
          _lay(_ragged([tower - 56, 154, tower - 38, 126, tower - 24, 108, tower - 16, 97, tower + 6, 96, tower - 2, 116, tower - 12, 134, tower - 10, 154], 1.6, 9), rock[1]);
          final lit = Path(), d = _Dice(4);
          for (final (u, y, l) in const [(-30.0, 112.0, 18.0), (-40.0, 128.0, 20.0), (-20.0, 103.0, 12.0), (-24.0, 124.0, 14.0), (-48.0, 140.0, 18.0)]) {
            _stroke(lit, tower + u, y, l, 3, -1.05, d);
          }
          _lay(lit, rock[2]);
          _lay(_ragged([tower - 22, 97, tower + 24, 95, tower + 20, 91, tower - 16, 92], .8, 12, step: 1.5), 0xff4c5a44);
          // Tower, gallery, lamp and the keeper's house.
          _lay(Path()..addPolygon([Offset(tower - 9, 94), Offset(tower + 9, 94), Offset(tower + 5.8, 36), Offset(tower - 5.8, 36)], true), 0xffc8bcb0);
          for (final (y, y2) in const [(48.0, 60.0), (73.0, 85.0)]) {
            double half(double v) => 5.8 + 3.2 * (v - 36) / 58;
            _lay(Path()..addPolygon([Offset(tower - half(y), y), Offset(tower + half(y), y), Offset(tower + half(y2), y2), Offset(tower - half(y2), y2)], true), 0xffa83a34);
          }
          _lay(Path()..addPolygon([Offset(tower + 1, 94), Offset(tower + 9, 94), Offset(tower + 5.8, 36), Offset(tower + 1.6, 36)], true), 0x66201c2c);
          _lay(Path()..addPolygon([Offset(tower - 9, 94), Offset(tower - 6.6, 94), Offset(tower - 4, 36), Offset(tower - 5.8, 36)], true), 0x88ffd0a0);
          box(tower - 8.6, 33, 17.2, 3.4, 0xff1c2430);
          box(tower - 4.6, 20, 9.2, 13, 0xffffe28a);
          for (final u in const [-4.6, 0.0, 4.6]) {
            line(tower + u, 20, tower + u, 33, 0xff1c2430, 1);
          }
          _lay(Path()..addPolygon([Offset(tower - 7, 20.4), Offset(tower, 11), Offset(tower + 7, 20.4)], true), 0xffa83a34);
          line(tower, 12, tower, 7, 0xff1c2430, 1);
          for (final y in const [54.0, 78.0]) {
            box(tower - 1.4, y, 2.8, 5, 0xff2a2430);
          }
          _lay(_ragged([tower + 10, 95, tower + 34, 97, tower + 34, 84, tower + 10, 84], .3, 13), 0xffb0a49c);
          _lay(_ragged([tower + 7, 85, tower + 37, 85, tower + 31, 76, tower + 12, 76], .3, 14), 0xff54343c);
          box(tower + 16, 87.4, 4, 5, 0xffffc85a);
          box(tower + 25, 87.4, 4, 5, 0xffffc85a);
          final foam = Path();
          for (int i = 0; i < 46; i++) {
            final u = d.between(-120, 150);
            _stroke(foam, tower + u, 150 - 5 * d.roll - 5 * exp(-pow(u / 60, 2)), d.between(8, 24), d.between(1.6, 4), d.between(-.2, .2), d);
          }
          _lay(foam, 0xffdfeae4);
        });
        glow(tower, 26, 30 + 14 * (1 - reach.abs()), _thin(0xfffff0b0, .6 + .3 * (1 - reach.abs())));
        for (int i = 0; i < 12; i++) {
          final t = (time * 2 + i / 12) % 1, a = -2.2 + 1.3 * _strewn(i, 6);
          disc(tower - 64 + 60 * t * cos(a), 146 + 62 * t * sin(a) + 44 * t * t, 1.5 * (1 - t * .6), _thin(0xffeef6f0, .9 * (1 - t)));
        }
      case 'summer-field':
        double hill(double u) => 100 + _land(u, 6, 3);
        double field(double u) => 114 + _land(u, 5, 6);
        final tree = x + (seen ? 60 : 96);
        still(1, () {
          _heaven([0xff2a6cc4, 0xff5fa8e6, 0xffbfe2f2, 0xfff4f2dc], to: 104);
          _wisps((end / 220).round(), const [0x44ffffff, 0x55d8eefa], 5, y2: 50, turn: -.1, long: 200, thick: 9);
          const cloud = [0xff8fb4de, 0xffbfd8ee, 0xffeef4f6, 0xffffffff];
          _cumulus(x - 210, 106, 460, 106, cloud, 6, sun: 1);
          _cumulus(x + 250, 106, 380, 84, cloud, 11, sun: 1);
          _cumulus(x - 560, 106, 380, 90, cloud, 17, sun: 1);
          _cumulus(x + 560, 106, 320, 100, cloud, 23);
          _lay(_under((u) => hill(u) - 6, rough: .5), 0xff7fa8a0);
          _forest((u) => hill(u) - 6, 4, 10, 6, 0xff5f8f90, 4);
          _lay(_under(hill), 0xff7fae5a);
          _brushed(hill, 124, (end / 26).round(), 0xffa8cc6a, 5, long: 120, thick: 5);
          _brushed(hill, 124, (end / 34).round(), 0xff5a8c50, 6, long: 90, thick: 5);
          // A farm over there.
          place(x - (seen ? 40 : 60), hill(x - 50) + 6, .7, () {
            _lay(_ragged([-26, 2, 4, 2, 4, -16, -26, -16], .3, 1), 0xfff0e4d0);
            _lay(_ragged([-31, -15, -24, -28, 4, -28, 9, -15], .4, 2), 0xffc8503c);
            _lay(_ragged([-31, -15, -24, -28, -14, -28, -20, -15], .4, 3), 0xffe87a58);
            box(-18, -10, 5, 6, 0xff4a6a80);
            box(-7, -10, 5, 12, 0xff8a5a44);
            _lay(_ragged([12, 2, 24, 2, 24, -30, 12, -30], .3, 4), 0xffc8ccd0);
            _lay(_ragged([12, 2, 16, 2, 16, -30, 12, -30], .3, 5), 0xfff0f2f2);
            _lay(_ragged([11, -29, 18, -37, 25, -29], .3, 6), 0xff8a96a4);
          });
          _drifts(field, 3, 13, const [0xffffe07a, 0xfff0ba48, 0xffb87a30], 8);
          for (final (i, (n, color, tall)) in const [(1.6, 0xffb8782c, 11.0), (1.3, 0xffe8ac3c, 10.0), (1.6, 0xffffdc78, 9.0), (3.0, 0xfffff4b8, 7.0)].indexed) {
            _tufts(field, 156, (end / n).round(), color, 20 + i, tall: tall, thin: .9);
          }
          _dabs((u) => field(u) + 6, 150, (end / 26).round(), 0xffe8482c, 31, size: 2);
          _dabs((u) => field(u) + 6, 150, (end / 60).round(), 0xffff8a5a, 32, size: 1.4);
          _broadleaf(tree, field(tree) + 12, 104, 118, const [0xff24563e, 0xff3f8a48, 0xff7cb84a, 0xffd0e46a], 0xff4a3428, 5, sun: 1);
          _tufts((_) => field(tree) + 10, field(tree) + 20, 40, 0xffe8ac3c, 34, tall: 9, from: tree - 36, to: tree + 36);
        });
        // A swing under its lowest limb.
        c.save();
        c.translate(tree - 30, 76);
        c.rotate(.2 * sin(phase));
        line(-4, 0, -4, 36, 0xff5a4030, .9);
        line(4, 0, 4, 36, 0xff5a4030, .9);
        box(-7, 35, 14, 2.4, 0xff7a4a30);
        c.restore();
        // The nearest ears, in the wind.
        for (int i = 0; i < end / 17; i++) {
          final u = end * _strewn(i, 3), h = 18 + 14 * _strewn(i, 4), bend = 6 + 4 * sin(phase + u * .02);
          c.drawPath(
            Path()
              ..moveTo(u, 154)
              ..quadraticBezierTo(u, 154 - h * .6, u + bend, 154 - h),
            pen(0xffc88a34, 1),
          );
          c.save();
          c.translate(u + bend, 154 - h);
          c.rotate(.5);
          oval(0, -2, 1.7, 4.4, i.isEven ? 0xffffd868 : 0xfff0b444);
          c.restore();
        }
      case 'red-canyon':
        const sand = [0xffe8a068, 0xffc8683c, 0xff7a3034];
        double floor(double u) => 118 - 10 * (1 - exp(-pow((u - x) / 130, 2))) + _land(u, 4, 2);
        still(1, () {
          _heaven([0xff3a3a86, 0xff9a5a9a, 0xfff08a78, 0xffffcc8a], to: 104);
          _wisps((end / 150).round(), const [0x77ff9a80, 0x66ffc890, 0x558a5aa0], 6, y: 6, y2: 70, turn: -.08, long: 220, thick: 9);
          const cloud = [0xff8a5590, 0xffc4708c, 0xfff49a82, 0xffffd09a];
          _cumulus(x - 330, 104, 380, 66, cloud, 6, sun: 1);
          _cumulus(x + 330, 104, 340, 58, cloud, 12);
          disc(x + 4, 78, 24, 0x55fff0b0);
          disc(x + 4, 78, 15, 0xfffff0b8);
          const far = [0xff8a5088, 0xffb46a8c, 0xffe09a90, 0xff9a5a88];
          for (final (u, w, h, seed) in const [(-150.0, 70.0, 36.0, 3), (-74.0, 34.0, 28.0, 4), (92.0, 60.0, 34.0, 5), (170.0, 90.0, 26.0, 6), (-300.0, 110.0, 30.0, 7), (330.0, 90.0, 38.0, 8), (-470.0, 90.0, 36.0, 9), (460.0, 70.0, 30.0, 10)]) {
            _mesa(x + u, 106, w, h, far, seed, sun: u < 0 ? 1 : -1);
          }
          _haze(104, 14, 0x99ffb088);
          _drifts((u) => floor(u) - 8, 2, 12, const [0xfff0b080, 0xffd87c50, 0xffa04c44], 4);
          const near = [0xff5c1f30, 0xffa83e34, 0xfff08a50, 0xff7a2a32];
          for (final (u, w, h, seed) in const [(-236.0, 130.0, 74.0, 11), (-430.0, 170.0, 100.0, 12), (240.0, 120.0, 84.0, 13), (420.0, 190.0, 108.0, 14), (-120.0, 40.0, 44.0, 15), (130.0, 34.0, 52.0, 16)]) {
            final at = x + u * (seen ? .72 : 1);
            _mesa(at, floor(at) + 6, w, h, near, seed, sun: u < 0 ? 1 : -1);
          }
          _drifts((u) => floor(u) + 4, 2, 14, sand, 7);
          final river = _ragged([x - 4, 112, x + 10, 112, x + 2, 118, x + 26, 126, x + 4, 136, x + 48, 154, x - 74, 154, x - 40, 136, x - 14, 126, x - 16, 118], 1, 9);
          _lay(river, 0xffb8608a);
          c.save();
          c.clipPath(river);
          _brushed((_) => 110, 152, 22, 0xffffc48a, 10, long: 40, thick: 2.8, from: x - 70, to: x + 50);
          _brushed((_) => 116, 152, 14, 0xff6a3a78, 11, long: 40, thick: 3, from: x - 80, to: x + 60);
          c.restore();
          _tufts((u) => floor(u) + 8, 152, (end / 12).round(), 0xff8a7a3a, 12, tall: 7, thin: 1.6);
          for (final (u, y, s) in const [(-172.0, 140.0, 1.0), (108.0, 138.0, .8), (180.0, 149.0, 1.2), (-330.0, 144.0, 1.1), (330.0, 142.0, 1.0), (-90.0, 126.0, .5)]) {
            place(x + u * (seen ? .8 : 1), y, s, () {
              for (final (color, k) in const [(0xff24403a, 0.0), (0xff5a8a50, -1.3)]) {
                final wide = k == 0 ? 6.4 : 1.6;
                line(k, 0, k, -27, color, wide);
                c.drawPath(_shapeOf('M${-9 + k} -20V-14Q${-9 + k} -10 $k -10'), pen(color, wide * .74));
                c.drawPath(_shapeOf('M${9 + k} -24V-18Q${9 + k} -14 $k -14'), pen(color, wide * .74));
              }
            });
          }
          for (final (u, y, w) in const [(-60.0, 148.0, 26.0), (74.0, 146.0, 22.0), (240.0, 150.0, 40.0), (-240.0, 150.0, 44.0)]) {
            _boulder(x + u, y, w, w * .46, const [0xff4a1c2c, 0xff8a3a38, 0xfff09a60, 0], w.round(), sun: u < 0 ? 1 : -1);
          }
        });
        c.save();
        c.translate(x - 60 + 16 * sin(phase), 34 + 4 * cos(phase));
        for (final way in const [-1.0, 1.0]) {
          shape(0xff3a1c3c, way < 0 ? 'M0 0C-6-5-12-5-18-1C-12-2-6 0 0 2Z' : 'M0 0C6-5 12-5 18-1C12-2 6 0 0 2Z');
        }
        c.restore();
        _glints(12, 116, 150, 0xffffe8b8, 6, from: x - 50, to: x + 30, long: 9);
      case 'moss-temple':
        double floor(double u) => 124 + _land(u, 4, 3);
        const leaf = [0xff0f2e28, 0xff1d5038, 0xff3f8a46, 0xffa4cc5a];
        still(1, () {
          _heaven([0xff2c5a4a, 0xff6fa878, 0xffd4e29a, 0xff8fbc7c], to: 130);
          glow(x, 60, 170, 0xccfff4b8);
          final d = _Dice(3);
          for (final (tone, y, size) in const [(0xff8fbe88, 60.0, 20.0), (0xff5f9a72, 34.0, 19.0), (0xff3a7458, 14.0, 18.0)]) {
            final path = Path();
            for (double u = -10; u < end + 20; u += 13) {
              final open = 34 * exp(-pow((u - x) / 120, 2));
              _leaves(path, u, y - open + d.between(-9, 9), size * d.between(.7, 1.2), d);
              path.addRect(Rect.fromLTRB(u - 8, -20, u + 8, y - open));
            }
            _lay(path, tone);
          }
          for (int i = 0; i < end / 40; i++) {
            final u = d.between(0, end), w = d.between(2, 5);
            if ((u - x).abs() < 100) continue;
            _lay(_ragged([u - w, 130, u + w, 130, u + w * .7, -4, u - w * .7, -4], .5, 40 + i, step: 7), 0xff4a8064);
          }
          _haze(112, 34, 0x99d8e8a8);
          // The temple: four steps up to a dark door, a crown on its roof.
          const stone = [0xff2f4440, 0xff5a7264, 0xffc4cc94];
          for (final (i, (w, h)) in const [(84.0, 20.0), (66.0, 19.0), (49.0, 18.0), (34.0, 22.0)].indexed) {
            final y = 128.0 - const [0, 20, 39, 57][i];
            _lay(_ragged([x - w, y + 1, x + w, y + 1, x + w - 6, y - h, x - w + 6, y - h], .8, 10 + i), stone[1]);
            _lay(_ragged([x + w * .25, y + 1, x + w, y + 1, x + w - 6, y - h, x + w * .25, y - h], .8, 20 + i), stone[0]);
            final rows = Path(), light = Path();
            for (int j = 0; j < w / 7; j++) {
              final u = x + d.between(-w + 8, w - 12), v = y - h * d.between(.15, .8);
              _stroke(rows, u, v, d.between(8, 18), 1.2, 0, d);
              if (u < x + w * .2) _stroke(light, u, v - 3, d.between(6, 14), 2.4, 0, d);
            }
            _lay(rows, 0xff26383a);
            _lay(light, _mix(stone[1], stone[2], .5));
            _stroke(light, x - w * .2, y - h + 1, w * 1.4, 2.6, 0, d);
            _lay(light, _mix(stone[1], stone[2], .6));
            // Moss over the edge of each step.
            final moss = Path();
            for (double u = x - w + 4; u < x + w - 4; u += 6) {
              if (d.chance(.72)) _leaves(moss, u, y - h + d.between(-1, 2), d.between(2.4, 5), d, flat: .7);
            }
            _lay(moss, i.isEven ? 0xff4f8a44 : 0xff3a7440);
          }
          for (int i = 0; i < 13; i++) {
            final v = 128 - i * 4.4, w = 15 - i * .5;
            box(x - w, v - 4.4, w * 2, 2.6, 0xff93a884);
            box(x - w, v - 1.8, w * 2, 1.8, 0xff3a4c48);
          }
          _lay(_ragged([x - 11, 71, x - 11, 58, x - 7, 52, x + 7, 52, x + 11, 58, x + 11, 71], .4, 31), 0xff0c1a1c);
          _lay(_ragged([x - 26, 50, x - 18, 38, x - 9, 44, x, 32, x + 9, 44, x + 18, 38, x + 26, 50], .8, 32), stone[1]);
          _lay(_ragged([x, 50, x, 32, x + 9, 44, x + 18, 38, x + 26, 50], .8, 33), stone[0]);
          disc(x, 45, 3.4, 0xffffd86a);
          _drifts(floor, 2, 14, const [0xff9cc458, 0xff4f8a48, 0xff20503c], 5);
          _tufts(floor, 152, (end / 4).round(), 0xffbcd86a, 8, tall: 6);
          _tufts(floor, 152, (end / 5).round(), 0xff1c4a36, 9, tall: 9, thin: 1.8);
          for (final (u, y, w) in const [(-104.0, 140.0, 40.0), (112.0, 144.0, 46.0), (190.0, 150.0, 34.0), (-210.0, 148.0, 44.0)]) {
            _boulder(x + u, y, w, w * .6, const [0xff223634, 0xff4a6258, 0xffb8c890, 0xff5c9a48], w.round());
          }
          // Great trees at both sides, with what hangs from them.
          for (final (u, w, seed) in const [(-430.0, 24.0, 1), (-270.0, 17.0, 2), (-168.0, 12.0, 3), (176.0, 14.0, 4), (300.0, 22.0, 5), (420.0, 17.0, 6)]) {
            final at = x + u * (seen ? .72 : 1);
            _lay(_ragged([at - w * 1.7, 150, at + w * 1.7, 150, at + w * .7, 122, at + w * .6, -6, at - w * .6, -6, at - w * .7, 122], .7, seed, step: 6), 0xff12261f);
            final way = u < 0 ? 1 : -1;
            _lay(_ragged([at + way * w * 1.5, 150, at + way * w * .66, 122, at + way * w * .56, -6, at + way * w * .24, -6, at + way * w * .3, 122], .7, seed + 9, step: 6), 0xff3a6a48);
            _lay(_ragged([at + way * w * .7, 120, at + way * w * .56, -6, at + way * w * .42, -6, at + way * w * .5, 120], .6, seed + 19, step: 6), 0xff9cc06a);
          }
          for (final (i, tone) in leaf.indexed) {
            final path = Path();
            for (double u = -10; u < end + 20; u += 15) {
              final open = 30 * exp(-pow((u - x) / 150, 2));
              if (i > 1 && !d.chance(.6)) continue;
              _leaves(path, u - i * 2, 7 - open - i * 3 + d.between(-5, 7), d.between(9, 15) * (1 - i * .2), d);
            }
            _lay(path, tone);
          }
          for (int i = 0; i < end / 22; i++) {
            final u = d.between(0, end), l = d.between(16, 58);
            if ((u - x).abs() < 60) continue;
            c.drawPath(
              Path()
                ..moveTo(u, 0)
                ..quadraticBezierTo(u + d.between(-6, 6), l * .6, u + d.between(-3, 3), l),
              pen(i.isEven ? leaf[0] : leaf[1], 1.3),
            );
            for (double v = 14; v < l; v += 6) {
              oval(u + d.between(-2, 2), v, 2, 1.2, i.isEven ? leaf[1] : leaf[2]);
            }
          }
        });
        for (int i = 0; i < 5; i++) {
          final u = x - 130 + i * 52.0, w = 12 + 9 * _strewn(i, 3), on = .5 + .5 * sin(phase + i * 2.2);
          c.drawPath(
            _points([u, -4, u + w, -4, u - 44 + w * 1.9, 140, u - 58, 140]),
            pen(0xffffffff)
              ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(_thin(0xfffff8c0, .16 + .3 * on)), const Color(0x00fff8c0)]).createShader(Rect.fromLTRB(u - 60, -4, u + 40, 140)),
          );
        }
        ink.shader = null;
      case 'ash-mountain':
        double floor(double u) => 116 + _land(u, 5, 3);
        final top = Offset(x + 6, 46);
        still(1, () {
          _heaven([0xff1c1426, 0xff4a1c30, 0xffa83a2c, 0xfff08a3c], to: 112);
          _wisps((end / 150).round(), const [0x88301a30, 0x66e0602c, 0x55ffb050], 4, y: 10, y2: 100, turn: -.06, long: 210, thick: 9);
          const ash = [0xff1c1524, 0xff352232, 0xff5c3440, 0xffa8544a];
          _cumulus(x - 330, 112, 380, 44, const [0xff4a2230, 0xff8a3832, 0xffc85a38, 0xfff09a50], 7, sun: 1);
          _cumulus(x + 340, 112, 380, 50, const [0xff4a2230, 0xff8a3832, 0xffc85a38, 0xfff09a50], 14);
          // The plume leans away with the wind.
          _cumulus(x + 250, 46, 460, 58, ash, 5, lean: .5);
          _cumulus(x + 90, 48, 250, 64, ash, 9, lean: .6);
          _cumulus(x + 24, 52, 90, 58, const [0xff2c1a26, 0xff5c2c34, 0xffa84a38, 0xffff9a4a], 12, lean: .3);
          const rock = [0xff1a121e, 0xff37222e];
          _mountain(x - 260, 124, 330, 44, const [0xff241826, 0xff4a2a34, 0, 0], 8, snow: 0, sun: 1);
          _mountain(x + 290, 124, 360, 48, const [0xff241826, 0xff4a2a34, 0, 0], 4, snow: 0);
          final cone = _ragged([x - 190, 128, x - 116, 104, x - 60, 76, x - 24, 50, x - 14, 45, x - 4, 49, x + 10, 47, x + 24, 44, x + 34, 50, x + 72, 78, x + 128, 104, x + 214, 128], 1.6, 3);
          _lay(cone, rock[0]);
          c.save();
          c.clipPath(cone);
          _lay(_ragged([x - 200, 130, x - 116, 100, x - 24, 46, x - 4, 48, x - 14, 74, x + 4, 96, x - 20, 130], 2.4, 4), rock[1]);
          final d = _Dice(6), light = Path(), dark = Path();
          for (int i = 0; i < 30; i++) {
            final t = d.roll, v = 52 + 74 * t;
            _stroke(light, x - 20 - 100 * t * d.roll - 8, v, d.between(10, 26), d.between(1.6, 4), 2.45, d);
            _stroke(dark, x + 16 + 130 * t * d.roll, v, d.between(12, 30), d.between(2, 5), .62, d);
          }
          _lay(light, 0xff7a3c3c);
          _lay(dark, 0xff0e0a14);
          c.restore();
          _haze(120, 16, 0x77e0602c);
          _drifts(floor, 3, 12, const [0xff6a3438, 0xff382030, 0xff160e1a], 6);
          for (int i = 0; i < end / 38; i++) {
            final u = d.between(0, end), v = d.between(124, 150);
            _boulder(u, v, d.between(14, 40), d.between(5, 12), const [0xff100b16, 0xff2a1a26, 0xffd0603c, 0], i + 20, sun: u < x ? 1 : -1);
          }
          // Burnt trees.
          for (final (u, h, _) in const [(-150.0, 56.0, 1), (-262.0, 74.0, 2), (-380.0, 60.0, 3), (176.0, 60.0, 4), (290.0, 78.0, 5), (400.0, 64.0, 6)]) {
            final at = x + u * (seen ? .74 : 1), foot = floor(at) + 16;
            _lay(Path()..addPolygon([Offset(at - 3, foot), Offset(at + 3, foot), Offset(at + 1, foot - h), Offset(at - .4, foot - h * 1.04)], true), 0xff0e0912);
            for (int j = 0; j < 7; j++) {
              final v = foot - h * (.34 + j * .09), way = j.isEven ? 1 : -1, l = h * .26 * (1 - j * .09);
              c.drawPath(
                Path()
                  ..moveTo(at, v)
                  ..quadraticBezierTo(at + way * l * .6, v - 2, at + way * l, v - l * .7),
                pen(0xff0e0912, 1.5 - j * .13),
              );
            }
          }
        });
        // The mountain's fire: down its sides, over its rim, and in the cracks at its foot.
        final heat = .82 + .12 * sin(phase * 2) + .06 * sin(phase * 5);
        glow(top.dx, top.dy, 58, _thin(0xffff6a2a, .75 * heat));
        for (final (i, path) in [
          'M4 0C2 10 8 16 2 26C-4 38 4 44-6 58C-10 66-4 74-12 82', 'M14 0C18 12 14 18 22 30C30 42 26 50 40 62C48 70 50 74 62 80', 'M-6 2C-10 12-16 14-20 26C-26 38-36 42-42 54C-50 62-60 66-70 78', //
        ].indexed) {
          c.save();
          c.translate(top.dx - 4, top.dy);
          for (final (w, color) in [(6.4 - i, _thin(0xffff4a1c, .5 * heat)), (3.4 - i * .5, _mix(0xffe8481c, 0xffff7a2a, heat)), (1.3, _mix(0xffffb03a, 0xfffff0a0, heat))]) {
            c.drawPath(_shapeOf(path), pen(color, w));
          }
          c.restore();
        }
        oval(top.dx + 4, top.dy + 2, 19, 3, 0xffff7a2a);
        oval(top.dx + 4, top.dy + 2, 13, 1.7, 0xffffe08a);
        for (int i = 0; i < 16; i++) {
          final t = (time * 2 + i / 16) % 1, a = -pi / 2 + 1.3 * (_strewn(i, 4) - .5), v = 34 + 34 * _strewn(i, 5);
          disc(top.dx + 4 + v * t * cos(a) * 1.5, top.dy + v * t * sin(a) + 40 * t * t, 1.5 * (1 - .6 * t), _thin(0xffffc05a, 1 - t));
        }
        still(2, () {
          final d = _Dice(17), crack = Path();
          for (int i = 0; i < end / 34; i++) {
            final u = d.between(0, end), v = d.between(128, 150);
            var p = Offset(u, v);
            crack.moveTo(p.dx, p.dy);
            for (int j = 0; j < 4; j++) {
              p += Offset(d.between(4, 12), d.between(-3, 4));
              crack.lineTo(p.dx, p.dy);
            }
          }
          c.drawPath(crack, pen(0x88ff4a1c, 3.4));
          c.drawPath(crack, pen(0xffff8a3a, 1.4));
          c.drawPath(crack, pen(0xffffe08a, .5));
        });
      case 'rope-bridge':
        final left = x - (seen ? 92 : 140), right = x + (seen ? 92 : 140);
        const cliff = [0xff1c3a40, 0xff3a6260, 0xffc4b884, 0xff6a9a5a];
        still(1, () {
          _heaven([0xff5a94a8, 0xffa8cabc, 0xfff6e4b4, 0xffe8d8b0], to: 130);
          _cumulus(x - 60, 90, 300, 62, const [0xff9fc0ba, 0xffc8d6bc, 0xfff0e2bc, 0xfffff8dc], 7, sun: 1);
          _cumulus(x + 340, 90, 300, 50, const [0xff9fc0ba, 0xffc8d6bc, 0xfff0e2bc, 0xfffff8dc], 13);
          disc(x + 40, 34, 13, 0xfffffbe0);
          _mountain(x - 60, 150, 240, 96, const [0xff8ab0ac, 0xffa8c4b4, 0xffb8d0c8, 0xfffaf0d4], 4, snow: .3, sun: 1);
          _mountain(x + 80, 150, 220, 82, const [0xff7ca4a4, 0xff9cbcae, 0xffb8d0c8, 0xfffaf0d4], 9, snow: .26, sun: -1);
          _haze(120, 40, 0xbbf0e4c0);
          _forest((u) => 128 + _land(u, 7, 2), 14, 30, 7, 0xff7aa49c, 3, from: left - 30, to: right + 30);
          _haze(140, 26, 0xccf0e8cc);
          _forest((u) => 146 + _land(u, 5, 5), 16, 34, 9, 0xff4f8480, 4, from: left - 30, to: right + 30);
          _haze(150, 20, 0x99f0e8cc);
          // The two sides of the gorge.
          for (final way in const [-1, 1]) {
            final edge = way < 0 ? left : right, far = way < 0 ? -40.0 : end + 40;
            double u(double v) => edge + way * v;
            final whole = _ragged([far, 156, far, 74, u(190), 78, u(110), 84, u(44), 88, u(4), 91, u(0), 98, u(10), 112, u(6), 124, u(18), 138, u(14), 156], 1.6, 20 + way);
            _lay(whole, cliff[1]);
            c.save();
            c.clipPath(whole);
            // Tall faces side by side, each in its own light, paler where they go down into the mist.
            final d = _Dice(30 + way);
            for (double v = -6; v < 480;) {
              final wide = d.between(9, 26), top = d.between(84, 104), tone = d.roll;
              _lay(
                _ragged([u(v), top, u(v + wide), top + d.between(-6, 10), u(v + wide * d.between(.8, 1.2)), 158, u(v + wide * d.between(-.1, .2)), 158], .8, 60 + v.round()),
                tone < .4 ? cliff[0] : tone < .72 ? _mix(cliff[1], cliff[2], way < 0 ? .3 : .12) : _mix(cliff[0], cliff[1], .5),
              );
              if (tone > .5) {
                _lay(_ragged([u(v), top + 4, u(v + 2.4), top + 4, u(v + 1.8), top + d.between(18, 44), u(v + .4), top + 12], .5, 90 + v.round()), _mix(cliff[1], cliff[2], way < 0 ? .75 : .4));
              }
              v += wide * d.between(.6, 1);
            }
            if (way < 0) _lay(_ragged([u(0), 92, u(9), 92, u(17), 112, u(12), 124, u(24), 140, u(20), 156, u(10), 156, u(12), 138, u(2), 124, u(6), 112], 1, 40), cliff[2]);
            c.restore();
            final turf = Path();
            for (double v = -2; v < 460; v += 5) {
              final y = v < 44 ? 90 - v * .06 : v < 110 ? 87 - (v - 44) * .06 : v < 190 ? 83 - (v - 110) * .07 : 77 - (v - 190) * .012;
              _leaves(turf, u(v), y + d.between(-1, 3), d.between(3, 6), d, flat: .7);
            }
            _lay(turf, cliff[3]);
            _tufts((k) => 90 - min(14, (k - edge).abs() * .07), 90, 110, 0xffb8cc74, 50 + way, tall: 9, from: min(edge, far), to: max(edge, far));
          }
          const pine = [0xff14302f, 0xff23524a, 0xffa8a84a, 0];
          _forest((u) => u < x ? 90 - min(14, (left - u) * .07) : 90 - min(14, (u - right) * .07), 26, 46, 11, 0xff3f726c, 41, to: left - 20);
          _forest((u) => 90 - min(14, (u - right) * .07), 26, 46, 11, 0xff3f726c, 42, from: right + 26);
          for (final (u, h, seed) in const [(-58.0, 78.0, 1), (-104.0, 96.0, 2), (-170.0, 84.0, 3), (-236.0, 104.0, 4), (-318.0, 90.0, 5), (-400.0, 100.0, 6), (56.0, 90.0, 7), (112.0, 74.0, 8), (170.0, 102.0, 9), (240.0, 88.0, 10), (300.0, 100.0, 11)]) {
            final at = (u < 0 ? left : right) + u;
            if (at < -30 || at > end + 30) continue;
            _pine(at, 92 - min(14, u.abs() * .07), h, pine, seed, sun: u < 0 ? 1 : -1, wide: .22, lit: .56, barkLit: 0xffa8744a);
          }
          _haze(156, 40, 0xccd8e4cc);
          // Out of the rock on the right, far down.
          _fall(right + 34, 108, 156, 13, const [0xff9cc8c4, 0xffd4ece0, 0xffffffff], 6);
          _heapRow(right + 34, 154, 34, 0xffeef4e4, 8);
        });
        _fallRuns(right + 34, 108, 156, 12, 0xffffffff, 9);
        // The bridge, hanging in the wind.
        final sway = 1.6 * sin(phase), sag = 25 + .8 * sin(phase * 2);
        Offset deck(double s) => Offset(left - 6 + (right - left + 12) * s, 90 + sag * 4 * s * (1 - s) + sway * sin(pi * s) * .4);
        Offset rail(double s) => Offset(left - 6 + (right - left + 12) * s + sway * sin(pi * s), 74 + (sag - 1) * 4 * s * (1 - s));
        for (final u in [left - 6, right + 6]) {
          line(u - 1.6, 92, u - 1.6, 70, 0xff3a2a28, 4);
          line(u - 2.6, 92, u - 2.6, 70, 0xffa87c54, 1.2);
        }
        const planks = 34;
        for (int i = 0; i <= planks; i++) {
          final p = deck(i / planks), q = rail(i / planks), next = deck(min(1, (i + .72) / planks));
          if (i % 2 == 0) line(p.dx, p.dy, q.dx, q.dy, 0xff5a4434, .8);
          if (i == planks) break;
          line(p.dx, p.dy + 1.8, next.dx, next.dy + 1.8, 0xff3a2a28, 2.6);
          line(p.dx, p.dy, next.dx, next.dy, i % 7 == 3 ? 0xff8a6444 : 0xffc89a68, 1.8);
        }
        for (int i = 0; i < planks; i++) {
          final a = rail(i / planks), b = rail((i + 1) / planks);
          line(a.dx, a.dy, b.dx, b.dy, 0xff4a362c, 1.7);
          line(a.dx, a.dy - .6, b.dx, b.dy - .6, 0xffd0a878, .6);
        }
        _gulls(x - 20, 52 + 2 * sin(phase), 5, 0xff3a5a5c, 5);
      case 'lavender-hour':
        double hill(double u) => 96 + _land(u, 6, 5);
        final house = x + (seen ? 34 : 60);
        still(1, () {
          _heaven([0xff5a4a9c, 0xffb87ab4, 0xffffab92, 0xffffd9a0], to: 100);
          _wisps((end / 170).round(), const [0x66ff9a98, 0x55ffd0a0, 0x44705ab0], 6, y: 6, y2: 70, turn: -.08, long: 220, thick: 10);
          const cloud = [0xff9a6cae, 0xffd08aa8, 0xffffb79a, 0xffffe0b4];
          _cumulus(x - 300, 98, 400, 60, cloud, 5, sun: 1);
          _cumulus(x + 340, 98, 380, 70, cloud, 11);
          disc(x - 66, 74, 26, 0x55fff0b8);
          disc(x - 66, 74, 13, 0xfffff0c0);
          _lay(_under((u) => 86 + _land(u, 9, 1)), 0xff9a72a8);
          _lay(_under((u) => 92 + _land(u, 7, 3)), 0xff7c5c98);
          _forest((u) => 93 + _land(u, 7, 3), 5, 11, 9, 0xff644a86, 4);
          _lay(_under(hill), 0xff6a5a7a);
          _brushed(hill, 108, (end / 30).round(), 0xffa87a88, 5, long: 100, thick: 4);
          _brushed(hill, 108, (end / 40).round(), 0xffe0a088, 6, long: 70, thick: 3);
          // The rows run together in the distance.
          final d = _Dice(9), eye = Offset(x - 40, 92), field = Path()..addRect(Rect.fromLTRB(0, 105, end, 156));
          c.save();
          c.clipPath(_under((u) => 105 + _land(u, 2, 4), rough: .8));
          _lay(field, 0xff35265c);
          Offset row(double i, double y) => Offset(eye.dx + i * (y - eye.dy) * 1.5, y);
          final n = (end / 50).round() + 6;
          for (int i = -n; i <= n; i++) {
            for (final (tone, l, r) in const [(0xff4f3a86, -.38, .36), (0xff7a58b8, -.34, .2), (0xffa884dc, -.3, .02)]) {
              final a = row(i + l, 104), b = row(i + r, 104), e = row(i + l, 157), f = row(i + r, 157);
              _lay(_ragged([a.dx, a.dy, b.dx, b.dy, f.dx, f.dy, e.dx, e.dy], .9, 40 + i * 3), tone);
            }
          }
          for (final (tone, k) in const [(0xff5a4296, 1), (0xff8f6cd0, 2), (0xffc8a4f0, 2), (0xfff0c4e0, 1)]) {
            final path = Path();
            for (int j = 0; j < end * k * .5; j++) {
              final y = 105 + 50 * pow(d.roll, 1.5), p = row(d.between(-n.toDouble(), n.toDouble()).roundToDouble() + d.between(-.36, .3), y.toDouble()), s = .5 + (y - 105) / 24;
              if (p.dx < -5 || p.dx > end + 5) continue;
              path
                ..moveTo(p.dx - s * .8, p.dy + 1)
                ..lineTo(p.dx + s * .3, p.dy - s * 3.2)
                ..lineTo(p.dx + s, p.dy + 1)
                ..close();
            }
            _lay(path, tone);
          }
          c.restore();
          // The farmhouse and its cypresses.
          place(house, 108, 1.02, () {
            _lay(_ragged([-30, 3, 30, 3, 30, -20, -30, -20], .3, 1), 0xffd8a08a);
            _lay(_ragged([8, 3, 30, 3, 30, -20, 8, -20], .3, 2), 0xff94688a);
            _lay(_ragged([-35, -18, -27, -32, 27, -32, 35, -18], .4, 3), 0xffb8584c);
            _lay(_ragged([-35, -18, -27, -32, 4, -32, 0, -18], .4, 4), 0xffe88a64);
            _lay(_ragged([26, 3, 48, 3, 48, -13, 26, -13], .3, 5), 0xff845c86);
            _lay(_ragged([23, -12, 30, -21, 46, -21, 52, -12], .3, 6), 0xff8a4450);
            box(12, -42, 7, 14, 0xffa8748a);
            final stones = Path(), dice = _Dice(8);
            for (int i = 0; i < 24; i++) {
              _stroke(stones, dice.between(-27, 27), dice.between(-17, 1), dice.between(3, 6), 1.4, 0, dice);
            }
            _lay(stones, 0x558a5a78);
            for (final u in const [-23.0, -9.0, 15.0]) {
              box(u - 2.2, -14, 9.4, 8.4, 0xff4a5a86);
              box(u, -14, 5, 8.4, 0xffffd078);
            }
            box(2, -12, 6, 15, 0xff5a3850);
          });
          for (final (u, h) in const [(-62.0, 58.0), (-48.0, 70.0), (62.0, 66.0), (78.0, 52.0), (-250.0, 46.0), (-264.0, 38.0), (270.0, 50.0), (-420.0, 52.0)]) {
            final at = house + u, foot = hill(at) + 12;
            for (final (tone, dx, k) in const [(0xff241c48, 0.0, 1.0), (0xff3c3a66, -1.2, .7), (0xffa87a78, -2.6, .3)]) {
              final path = Path()..moveTo(at + dx, foot - h * (k == 1 ? 1 : .94));
              for (int i = 1; i <= 12; i++) {
                path.lineTo(at + dx + h * .11 * k * sin(pi * (.08 + .86 * i / 12)) + d.between(-.7, .7), foot - h + h * i / 12);
              }
              for (int i = 12; i > 0; i--) {
                path.lineTo(at + dx - h * .11 * k * sin(pi * (.08 + .86 * i / 12)) + d.between(-.7, .7), foot - h + h * i / 12);
              }
              _lay(path..close(), tone);
            }
          }
        });
        for (int i = 0; i < 7; i++) {
          final u = x - 230 + i * 78.0 + 12 * sin(phase + i * 2), y = 112 + 16 * _strewn(i, 4) + 6 * sin(phase * 2 + i), flap = .3 + .7 * sin(phase * 8 + i).abs();
          c.save();
          c.translate(u, y);
          c.scale(flap, 1);
          shape(i.isEven ? 0xffffe2a0 : 0xffffffff, 'M0 0C-5-6-7-1-3 1C-6 3-3 6 0 1C3 6 6 3 3 1C7-1 5-6 0 0Z');
          c.restore();
        }
      case 'lamplit-cove':
        const quay = 112.0;
        final foot = x - (seen ? 70 : 90);
        double slope(double u) => u < foot ? quay : quay - 62 * (1 - exp(-pow((u - foot) / 210, 1.3))) + _land(u, 4, 2) * min(1, (u - foot) / 60);
        final d = _Dice(12), homes = <(double, double, double, double, int, int, int)>[];
        const walls = [0xffd8a890, 0xffb8c0d0, 0xffe0c49a, 0xffb07a80, 0xff8fa4c4, 0xffe8d4c0], roofs = [0xff8a3a44, 0xff4a4470, 0xffa8544a, 0xff5c3a5c];
        for (int row = 0; row < 4; row++) {
          for (double u = foot + 6 + row * 26 + d.between(0, 12); u < end + 20; u += d.between(24, 34)) {
            final y = slope(u) + (quay - slope(u)) * row / 3.2, w = d.between(17, 25);
            homes.add((u, y + 3, w, d.between(13, 20), walls[(d.roll * 6).floor()], roofs[(d.roll * 4).floor()], homes.length));
          }
        }
        homes.sort((a, b) => a.$2.compareTo(b.$2));
        still(1, () {
          _heaven([0xff1c2560, 0xff4a4a94, 0xffc8788c, 0xffffb87a], to: 104);
          _wisps((end / 170).round(), const [0x55c87090, 0x66ffa878, 0x445a5aa8], 5, y: 10, y2: 90, turn: -.06, long: 220, thick: 9);
          _cumulus(x - 420, 104, 420, 56, const [0xff5a4a88, 0xff90608e, 0xffd8848a, 0xffffba8a], 7, sun: 1);
          _cumulus(x - 90, 104, 300, 38, const [0xff5a4a88, 0xff90608e, 0xffd8848a, 0xffffba8a], 13, sun: -1);
          _mountain(x - 330, 106, 380, 34, const [0xff3c3f7c, 0xff5a5490, 0, 0], 5, snow: 0, sun: 1);
          _mountain(x - 560, 106, 320, 44, const [0xff343874, 0xff4f4c8a, 0, 0], 6, snow: 0, sun: 1);
          _shadeDown(Path()..addRect(Rect.fromLTRB(-4, 104, end + 4, 154)), const [0xffd88a84, 0xff5a5494, 0xff1c2458], 104, 152);
          _water(104, const [0x00ffffff, 0x221c2458], const [0x88ffb888, 0xaa3c3f80, 0x99242c68, 0x779a6a9a], 20, long: 80, thick: 3.6);
          // The hillside, its trees, and house over house.
          _lay(_under((u) => u < foot - 10 ? quay + 6 : slope(u) - 2, rough: 1.4, foot: quay + 6), 0xff2c3058);
          _forest((u) => slope(u), 12, 26, 9, 0xff242a54, 9, from: foot + 20, lit: 0xff5a4a72);
          for (final (u, y, w, h, wall, roof, seed) in homes) {
            _cottage(u, y, w, h, _mix(wall, 0xff3a3468, .34), roof, seed);
            if (seed % 4 == 1) {
              final bush = Path(), dice = _Dice(seed);
              _leaves(bush, u + w * .7, y - 3, 6, dice);
              _lay(bush, 0xff28345a);
            }
          }
          // The quay with its lamps.
          _lay(_ragged([foot - 34, quay + 13, foot - 28, quay + 2, end + 10, quay + 2, end + 10, quay + 13], .6, 4), 0xff3a3458);
          _lay(_ragged([foot - 28, quay + 3.4, foot - 28, quay + 1, end + 10, quay + 1, end + 10, quay + 3.4], .5, 5), 0xff9a7088);
          for (double u = foot - 22; u < end; u += 52) {
            box(u - .8, quay - 15, 1.6, 17, 0xff1c1c40);
            box(u - 2, quay - 19, 4, 4.4, 0xffffe09a);
            // Its light down the water.
            _brushed((_) => quay + 14, 150, 9, 0xccffb45a, 30 + u.round(), long: 13, thick: 2.2, from: u - 5, to: u + 5);
          }
          for (double u = foot - 10; u < end; u += 17) {
            _brushed((_) => quay + 13, 138, 3, 0x88ffd890, 70 + u.round(), long: 9, thick: 1.6, from: u - 3, to: u + 3);
          }
        });
        _nightStars((end / 20).round(), 27, 0xffffeedc, 8);
        for (double u = foot - 22; u < end; u += 52) {
          glow(u, quay - 17, 17, _thin(0xffffb04a, .6 + .1 * sin(phase * 2 + u)));
        }
        for (final (i, (u, y, s, hull)) in [(foot - 74, 128.0, 1.0, 0xffb8483c), (foot - 160, 118.0, .66, 0xff3f8aa8), (foot + 74, 142.0, 1.2, 0xff2f6a70), (foot + 210, 138.0, 1.05, 0xffc88a3c), (foot - 290, 134.0, 1.1, 0xffc85a50)].indexed) {
          place(u, y + sin(phase + i * 1.7), s, () => still(4 + i, () {
            _lay(_ragged([-20, -6, 21, -8, 15, 2, -15, 2], .3, 2), hull);
            _lay(_ragged([-20, -6, 21, -8, 20, -5.6, -19, -3.6], .3, 3), 0xffe8d8c4);
            _lay(_ragged([-9, -6, 4, -6.6, 4, -15, -8, -15], .3, 4), 0xffd8c0b0);
            box(-6, -13, 4, 4, 0xffffd070);
            line(8, -7, 8, -34, 0xff2a2040, 1.3);
            line(8, -33, 20, -8, 0xff2a2040, .6);
            line(8, -33, -18, -6, 0xff2a2040, .6);
            for (int j = 0; j < 4; j++) {
              line(-14 + j * 1.0, 3.6 + j * 2.0, 14 - j * 1.0, 3.6 + j * 2.0, _thin(hull, .6 - j * .13), 1.2);
            }
          }, at: const Rect.fromLTRB(-24, -36, 24, 12)), turn: .03 * sin(phase + i * 2.6));
        }
      case 'hot-spring':
        double bank(double u) => 98 + _land(u, 5, 4) - 8 * (1 - exp(-pow((u - x) / 200, 2)));
        final bath = x + (seen ? 86 : 190);
        const rock = [0xff262a44, 0xff454a6c, 0xff7a7e9e, 0xffdfe6f8];
        still(1, () {
          _heaven([0xff24386e, 0xff5a72aa, 0xffb8a4c4, 0xffffc8ac], to: 98);
          _wisps((end / 180).round(), const [0x55ffc0b0, 0x44809ad0], 4, y: 6, y2: 60, turn: -.1, long: 210, thick: 10);
          _cumulus(x - 260, 98, 380, 58, const [0xff7284b8, 0xffa09ac4, 0xffdcb0be, 0xffffd8c4], 5, sun: 1);
          _cumulus(x + 350, 98, 320, 62, const [0xff7284b8, 0xffa09ac4, 0xffdcb0be, 0xffffd8c4], 12);
          _mountain(x - 60, 104, 320, 70, const [0xff4a6098, 0xff7c86b8, 0xff9cb0dc, 0xfff6e6ee], 6, snow: .72, sun: 1);
          _mountain(x - 330, 104, 320, 54, const [0xff4a6098, 0xff7c86b8, 0xff9cb0dc, 0xfff6e6ee], 9, snow: .7, sun: 1);
          _mountain(x + 240, 104, 340, 60, const [0xff4a6098, 0xff7c86b8, 0xff9cb0dc, 0xfff6e6ee], 14, snow: .7);
          _haze(96, 18, 0x88c8b4d0);
          _forest((u) => bank(u) + 1, 16, 34, 7, 0xff3a5488, 5);
          _forest((u) => bank(u) + 4, 16, 34, 10, 0xff24396a, 7, lit: 0xff6a6a94);
          _drifts(bank, 3, 14, const [0xffeef2fc, 0xffbccaea, 0xff7f94c8], 5);
          for (final (u, h, seed) in const [(-390.0, 112.0, 1), (-310.0, 88.0, 2), (-226.0, 104.0, 3), (-150.0, 74.0, 4), (110.0, 82.0, 5), (330.0, 116.0, 6), (400.0, 96.0, 7), (-470.0, 100.0, 8)]) {
            final at = x + u * (seen ? .74 : 1);
            if (at < -30 || at > end + 30) continue;
            _pine(at, bank(at) + 10, h, const [0xff16264a, 0xff26406e, 0xffa8806a, 0xffe4ecfa], seed, white: .95, lit: .3, wide: .23, sun: u < 0 ? 1 : -1);
          }
          // The bath house.
          place(bath, 113, 1, () {
            _lay(_ragged([-42, 3, 44, 3, 44, -26, -42, -26], .3, 1), 0xff5a3636);
            for (final u in const [-36.0, -18.0, 0.0, 18.0]) {
              box(u, -21, 14, 19, 0xffffcf82);
              for (final k in const [4.6, 9.2]) {
                line(u + k, -21, u + k, -2, 0xff8a5040, .8);
              }
              line(u, -12, u + 14, -12, 0xff8a5040, .8);
            }
            for (final u in const [-41.0, -20.0, -2.0, 16.0, 38.0]) {
              box(u, -27, 3, 30, 0xff321c26);
            }
            box(-46, 1, 94, 4, 0xff3c2430);
            _lay(_ragged([-56, -23, -30, -44, 32, -44, 58, -23, 50, -25, -48, -25], .4, 3), 0xff2a2238);
            _lay(_ragged([-57, -25, -31, -47, 33, -47, 59, -25, 40, -30, 18, -28, -8, -31, -34, -28], .9, 4, step: 1.8), 0xffe8eefb);
            _lay(_ragged([4, -46, 33, -47, 59, -25, 40, -30, 18, -28], .8, 5), 0xffb4c4e8);
          });
          // The pool, stones round it.
          final pool = _ragged([x - 118, 131, x - 92, 121, x - 40, 116, x + 30, 116, x + 84, 121, x + 104, 131, x + 88, 144, x + 30, 152, x - 60, 152, x - 104, 143], 1.4, 7);
          _lay(pool, 0xff3f9aa8);
          c.save();
          c.clipPath(pool);
          _brushed((_) => 114, 152, 22, 0xff7accc8, 8, long: 60, thick: 4, from: x - 120, to: x + 110);
          _brushed((_) => 114, 152, 16, 0xff256a84, 9, long: 60, thick: 4, from: x - 120, to: x + 110);
          _brushed((_) => 114, 134, 12, 0xffffd4a8, 10, long: 40, thick: 2.6, from: x + 6, to: x + 100);
          c.restore();
          for (int i = 0; i < 25; i++) {
            final a = i / 25 * 2 * pi, u = x - 7 + 112 * cos(a), v = 134 + 18 * sin(a);
            if (v > 150) continue;
            _boulder(u, v + 5, 15 + 9 * any(i, 3), 8 + 5 * any(i, 5) + (v - 116) * .08, rock, i + 3, sun: u < x ? 1 : -1);
          }
        });
        // Two capybaras having the time of their lives.
        for (final (i, (u, y, way)) in [(x - 34, 134.0, 1.0), (x + 22, 139.0, -1.0)].indexed) {
          c.save();
          c.translate(u, y + .7 * sin(phase + i * 2));
          c.scale(way * 1.06, 1.06);
          oval(-5, 2, 22, 3.4, 0xffa8e4dc, 1);
          still(3, () {
            shape(0xff7a4e3a, 'M-22 2C-23-7-16-13-6-13C0-13 3-12 5-10L9 2Z');
            shape(0xff9c6a48, 'M-19-4C-16-10-10-12-4-12C1-12 4-10 5-8C-3-10-12-8-19-4Z');
            shape(0xff8a5a40, 'M2 2C1-9 4-20 12-21C18-22 23-20 25-17C27-14 26-9 24-7.6C20-5 15-5 12-2C10 0 9 1 8 2Z');
            shape(0xffb88058, 'M4-8C5-15 8-19.6 13-20C17-20.4 21-19 22-17.6C17-18 13-17 11-14C9-11 7-9 4-8Z');
            shape(0xff54342e, 'M21-19.4C25-18.4 27-14 25.4-9C24-7.4 21-7.6 20.4-10C20-13 20-17 21-19.4Z');
            disc(23.6, -16.4, .7, 0xff241418);
            oval(7.4, -20.6, 1.8, 2.4, 0xff54342e);
            arc(16, -16.4, 1.7, .3, 2.5, 0xff241418, 1);
            for (final (u, v) in const [(-14.0, -5.0), (-8.0, -8.0), (-6.0, -4.0), (-1.0, -7.0), (6.0, -6.0)]) {
              line(u, v, u - 3, v + 1.6, 0xff5c3a30, .8);
            }
            disc(12, -23, 3.4, 0xffff9a3a);
            disc(11, -24, 1.1, 0xffffd088);
            line(12, -26, 13.4, -27.6, 0xff4a8a4a, 1.2);
          }, at: const Rect.fromLTRB(-24, -30, 24, 5));
          c.restore();
        }
        for (int i = 0; i < 5; i++) {
          _vapour(x - 84 + i * 40.0, 128 + 8 * _strewn(i, 2), 84, 5, 14, 0xfff4f4fc, drift: 18 - 6.0 * i, thick: .5);
        }
        for (final (i, u) in const [-41.0, 40.0].indexed) {
          final v = bath + u + 1.5 * sin(phase + i);
          glow(v, 95, 24, _thin(0xffffa040, .6 + .1 * sin(phase * 3 + i)));
          oval(v, 95, 4.4, 5.4, 0xffff8a42);
          oval(v, 95, 2.4, 4, 0xffffe08a);
          box(v - 2, 89, 4, 1.4, 0xff2a1c28);
          box(v - 2, 99.6, 4, 1.4, 0xff2a1c28);
        }
      case 'above-clouds':
        const cloud = [0xff8a74b8, 0xffbf94c0, 0xfff6bcb4, 0xfffff0d8], rock = [0xff2e2850, 0xff5a4674, 0xffe8a48c];
        // A pillar of rock standing in the clouds.
        void crag(double u, double top, double w, int seed, {double sun = -1}) {
          final d = _Dice(seed);
          final whole = _ragged([u - w * 1.1, 156, u - w * .8, top + 46, u - w * .56, top + 16, u - w * .4, top, u + w * .42, top + 1, u + w * .6, top + 20, u + w * .78, top + 52, u + w * 1.1, 156], 1.8, seed);
          _lay(whole, rock[1]);
          c.save();
          c.clipPath(whole);
          _lay(_ragged([u - sun * w * .06, top - 4, u - sun * w * 1.4, top - 4, u - sun * w * 1.4, 158, u + sun * w * .1, 158, u - sun * w * .12, top + 40], 2.4, seed + 1), rock[0]);
          final light = Path(), dark = Path();
          for (int i = 0; i < 16; i++) {
            _stroke(light, u + sun * w * d.between(.16, .8), top + d.between(6, 80), d.between(10, 26), d.between(1.6, 4), pi / 2 - sun * .14, d);
            _stroke(dark, u + w * d.between(-.8, .8), top + d.between(6, 80), d.between(8, 22), d.between(1.4, 3), pi / 2 + d.between(-.2, .2), d);
          }
          _lay(dark, _mix(rock[0], rock[1], .4));
          _lay(light, _mix(rock[1], rock[2], .7));
          c.restore();
          final turf = Path();
          for (double v = -w * .44; v < w * .46; v += 4) {
            _leaves(turf, u + v, top + d.between(-1, 2), d.between(2.6, 5), d, flat: .7);
          }
          _lay(turf, 0xff5a6a5c);
        }

        void temple(double u, double y, double s, int tiers) => place(u, y, s, () {
          for (int i = 0; i < tiers; i++) {
            final w = 17.0 - i * 3.4, v = -i * 15.0;
            box(-w * .72, v - 11, w * 1.44, 12, 0xffa8443c);
            box(0, v - 11, w * .72, 12, 0xff6c2c44);
            for (double k = -w * .5; k < w * .5; k += 5) {
              box(k, v - 8, 2.6, 5.6, 0xffffd88a);
            }
            _lay(_ragged([-w - 4, v - 9, -w * .5, v - 17, w * .5, v - 17, w + 4, v - 9, w * .8, v - 11, -w * .8, v - 11], .3, i + 1), 0xff33305c);
            _lay(_ragged([-w - 4, v - 9.4, -w * .5, v - 17, -w * .1, v - 17, -w * .5, v - 11.4], .3, i + 5), 0xffc8848c);
          }
          box(-.8, -tiers * 15.0 - 10, 1.6, 9, 0xffffcf7a);
        });

        still(1, () {
          _heaven([0xff4a4a9a, 0xff9a78bc, 0xffffa890, 0xffffe0a8], to: 120);
          _shadeDown(Path()..addRect(Rect.fromLTRB(-4, 118, end + 4, 156)), const [0xffffdcb0, 0xffe0a8c0], 118, 150);
          _wisps((end / 170).round(), const [0x55ffb0a0, 0x447a68b8, 0x44ffe0b8], 6, y: 4, y2: 70, turn: -.07, long: 230, thick: 10);
          disc(x - 96, 70, 40, 0x44fff4c8);
          disc(x - 96, 70, 17, 0xfffff8d8);
          for (final (u, h, w, seed) in const [(-330.0, 40.0, 200.0, 3), (-180.0, 26.0, 160.0, 4), (290.0, 46.0, 220.0, 5), (460.0, 34.0, 180.0, 6), (-520.0, 44.0, 200.0, 7)]) {
            _mountain(x + u, 118, w, h, const [0xff8f7cc0, 0xffc89ac0, 0xffc4b0de, 0xffffe4d4], seed, snow: .5, sun: u < -96 ? 1 : -1);
          }
          _haze(134, 40, 0xddffdcb8);
          _cumulus(x - 300, 156, 520, 74, cloud, 8, sun: 1);
          _cumulus(x + 70, 156, 420, 62, cloud, 9);
          _cumulus(x + 400, 156, 520, 80, cloud, 10);
          _cumulus(x - 640, 156, 480, 80, cloud, 14, sun: 1);
          crag(x - 178, 70, 17, 3, sun: 1);
          crag(x + 176, 62, 24, 4);
          crag(x + 330, 84, 20, 5);
          crag(x - 340, 82, 24, 6, sun: 1);
          crag(x + 34, 56, 78, 7);
          temple(x + 34, 56, 1, 3);
          temple(x + 10, 57, .56, 1);
          temple(x + 57, 58, .5, 1);
          temple(x + 176, 62, .7, 2);
          for (final (u, y, h, seed) in const [(1.0, 57.0, 24.0, 1), (66.0, 58.0, 20.0, 2), (20.0, 58.0, 14.0, 3), (-178.0, 70.0, 22.0, 4), (-172.0, 71.0, 15.0, 5), (185.0, 63.0, 18.0, 6), (330.0, 84.0, 22.0, 7), (-346.0, 82.0, 24.0, 8), (-332.0, 83.0, 16.0, 9)]) {
            _pine(x + u, y + 2, h, const [0xff26284a, 0xff3c4a5c, 0xffc89a78, 0], seed, wide: .3, bare: .14, lit: .6);
          }
          // A chain bridge from rock to rock, flags along it.
          final chain = Path()
            ..moveTo(x + 68, 58)
            ..quadraticBezierTo(x + 116, 80, x + 166, 63);
          c.drawPath(chain, pen(0xff2e2850, 1.6));
          for (int i = 1; i < 9; i++) {
            final t = i / 9, u = x + 68 + 98 * t, v = 58 * (1 - t) * (1 - t) + 160 * t * (1 - t) + 63 * t * t;
            _lay(Path()..addPolygon([Offset(u - 1.6, v), Offset(u + 1.6, v), Offset(u, v + 5)], true), const [0xffff7a6a, 0xffffd07a, 0xff8fd0d8, 0xfffff0e0][i % 4]);
          }
        });
        // The sea of clouds, its nearest rows drifting to and fro.
        for (int row = 0; row < 2; row++) {
          c.save();
          c.translate((row == 0 ? 7 : -9) * sin(phase), 0);
          still(2 + row, () {
            for (int i = -1; i * 210 < end + 210; i++) {
              _cumulus(i * 210.0 + row * 90, 190 + row * 22.0, 430, 84 + row * 6, [cloud, const [0xffa888c4, 0xffdca8c4, 0xffffd0bc, 0xfffff6e4]][row], 20 + i + row * 11, sun: i * 210 < x - 96 ? 1 : -1);
            }
            if (row == 1) _haze(156, 18, 0xaafff0dc);
          }, slide: 10, top: 90);
          c.restore();
        }
        for (int i = 0; i < 5; i++) {
          final u = x - 210 + i * 17 + 10 * sin(phase), y = 34 + (i - 2).abs() * 5.0 + 3 * cos(phase), flap = 3.4 * sin(phase * 4 + i);
          c.drawPath(
            Path()
              ..moveTo(u - 7, y - flap)
              ..quadraticBezierTo(u - 3, y - 2, u, y)
              ..quadraticBezierTo(u + 3, y - 2, u + 7, y - flap),
            pen(0xffffffff, 1.5),
          );
        }
      case 'starry-camp':
        double floor(double u) => 118 + _land(u, 4, 3) - 8 * (1 - exp(-pow((u - x) / 220, 2)));
        still(1, () {
          _heaven([0xff0c1440, 0xff1c2a6c, 0xff3d5a9c, 0xff7a94bc], to: 116);
          // The Milky Way, from the left edge up over the tent.
          c.save();
          c.translate(x - 60, 40);
          c.rotate(-.24);
          for (final (color, thick, n, seed) in const [(0x334a5ab0, 26.0, 9, 1), (0x3a8a7ac8, 16.0, 11, 2), (0x44c8a4dc, 9.0, 12, 3), (0x55ffe4e0, 4.0, 12, 4)]) {
            final d = _Dice(seed), path = Path();
            for (int i = 0; i < n * 2; i++) {
              _stroke(path, d.between(-end, end), d.between(-9, 9), d.between(80, 220), thick * d.between(.5, 1), d.between(-.05, .05), d);
            }
            _lay(path, color);
          }
          final d = _Dice(8), dust = Path();
          for (int i = 0; i < end * .7; i++) {
            final u = d.between(-end, end), v = (d.roll + d.roll + d.roll - 1.5) * 28;
            dust.addOval(Rect.fromCircle(center: Offset(u, v), radius: d.between(.2, .6)));
          }
          _lay(dust, 0xccfff4f0);
          c.restore();
        });
        _nightStars((end / 5).round(), 92, 0xfff4f4ff, 12);
        // One falling star a loop.
        final fall = (time * 3).clamp(0, 1).toDouble();
        if (fall < 1) {
          final u = x - 90 + 130 * fall, v = 12 + 34 * fall;
          line(u - 32 * sin(pi * fall), v - 8 * sin(pi * fall), u, v, _thin(0xffffffff, sin(pi * fall)), 1.2);
        }
        still(2, () {
          const alp = [0xff1e2f66, 0xff31477f, 0xff4f69a4, 0xff9fb4dc];
          _mountain(x + 60, 120, 340, 60, alp, 7, snow: .5, sun: -1);
          _mountain(x - 230, 120, 330, 48, alp, 11, snow: .44, sun: -1);
          _mountain(x + 370, 120, 330, 52, alp, 16, snow: .44, sun: -1);
          _mountain(x - 500, 120, 330, 54, alp, 21, snow: .44, sun: -1);
          _haze(114, 24, 0x99708cc0);
          _forest((u) => floor(u) - 1, 14, 30, 7, 0xff1f3a68, 5);
          _forest((u) => floor(u) + 2, 18, 38, 9, 0xff152a52, 6);
          _drifts(floor, 3, 11, const [0xff3a5a5e, 0xff26424e, 0xff14263a], 5);
          _tufts(floor, 152, (end / 5).round(), 0xff5a7a68, 8, tall: 5);
          _tufts(floor, 152, (end / 4).round(), 0xff102034, 9, tall: 6);
          const dark = [0xff0a1430, 0xff13274a, 0xff27466e, 0], warm = [0xff0e1a34, 0xff1c3448, 0xffb06a3a, 0];
          for (final (u, deep, h, tones, seed) in <(double, double, double, List<int>, int)>[
            (-450, 16, 150, dark, 1), (-360, 8, 122, dark, 2), (-268, 18, 158, dark, 3), (-190, 6, 116, dark, 4), (-120, 12, 134, warm, 5), //
            (104, 10, 128, warm, 6), (176, 18, 156, dark, 7), (262, 8, 120, dark, 8), (350, 18, 154, dark, 9), (440, 10, 130, dark, 10),
          ]) {
            final at = x + u * (seen ? .74 : 1);
            if (at < -36 || at > end + 36) continue;
            _pine(at, floor(at) + deep, h, tones, 30 + seed, wide: .22, bare: .16, lit: tones == warm ? .44 : .3, sun: u < 0 ? 1 : -1, barkLit: tones == warm ? 0xffc87a44 : 0xff2f4666);
          }
          // What the fire lights on the ground.
          _brushed((_) => 126, 148, 22, 0xccb8703a, 21, long: 60, thick: 4, from: x - 84, to: x + 76);
          _brushed((_) => 130, 144, 12, 0xffeca050, 22, long: 40, thick: 3, from: x - 40, to: x + 30);
          // The tent.
          place(x + 38, 134, 1.1, () {
            _lay(_ragged([-30, 2, -8, -34, 26, -30, 46, 1], .4, 1), 0xff8a4a30);
            _lay(_ragged([-8, -34, 26, -30, 46, 1, 14, 3], .4, 2), 0xff5a3038);
            _lay(_ragged([-30, 2, -8, -34, 14, 3], .4, 3), 0xffe8a04a);
            _lay(_ragged([-24, 2, -8, -28, 0, -12, -10, 3], .4, 4), 0xffffd07a);
            _lay(Path()..addPolygon(const [Offset(-14, 2.6), Offset(-8, -26), Offset(2, 2.8)], true), 0xff6a3a2c);
            _lay(Path()..addPolygon(const [Offset(-11, 2.6), Offset(-7.6, -19), Offset(-1.6, 2.7)], true), 0xffffe8a8);
            line(-8, -34, 26, -30, 0xffffc070, 1);
            line(-8, -34, 14, 3, 0xff8a4a30, 1);
            line(-8, -34, -40, 4, 0xff20263e, .7);
            line(26, -30, 58, 3, 0xff20263e, .7);
          });
          // Someone by the fire, seen from behind, on a log.
          _lay(_ragged([x - 62, 139, x - 26, 139, x - 25, 133, x - 61, 133], .5, 6), 0xff2e1c28);
          _lay(_ragged([x - 61, 134.6, x - 25, 134.6, x - 25, 132.6, x - 61, 132.6], .4, 7), 0xffa8643c);
          shape(0xff141a34, 'M${x - 50} 133C${x - 53} 122 ${x - 49} 114 ${x - 43} 114C${x - 37} 114 ${x - 34} 122 ${x - 35} 133Z');
          disc(x - 43, 110, 4.4, 0xff141a34);
          line(x - 35.6, 130, x - 38, 117, 0xffffa04a, 1);
          arc(x - 43, 110, 4.4, -.6, 1.6, 0xffffb060, 1);
          for (final (a, b) in const [(-9.0, 4.0), (-5.0, 9.0), (-8.0, 8.0)]) {
            line(x - 12 + a, 142, x - 12 + b, 137, 0xff2a1a24, 2.6);
          }
          for (int i = 0; i < 9; i++) {
            final a = i / 9 * 2 * pi;
            _boulder(x - 12 + 13 * cos(a), 143.4 + 3 * sin(a), 7, 4, const [0xff1a2036, 0xff3a3a50, 0xffc8803f, 0], i + 3, sun: cos(a) > 0 ? -1 : 1);
          }
        });
        final burn = .84 + .1 * sin(phase * 3) + .06 * sin(phase * 7);
        glow(x - 12, 134, 78, _thin(0xffff8a36, .5 * burn));
        for (final (color, w, h, k) in const [(0xffff5a22, 8.0, 25.0, 0.0), (0xffff9a32, 5.6, 18.0, 1.4), (0xffffe482, 3.0, 11.0, 2.6)]) {
          final lean = 2.4 * sin(phase * 2 + k), tall = h * (1 + .12 * sin(phase * 3 + k));
          c.drawPath(
            Path()
              ..moveTo(x - 12 - w, 140)
              ..cubicTo(x - 12 - w * 1.3, 140 - tall * .5, x - 12 - w * .1, 140 - tall * .55, x - 12 + lean, 140 - tall)
              ..cubicTo(x - 12 + w * .4, 140 - tall * .6, x - 12 + w * 1.3, 140 - tall * .45, x - 12 + w, 140)
              ..close(),
            pen(color),
          );
        }
        for (int i = 0; i < 10; i++) {
          final t = (time * 2 + i / 10) % 1;
          disc(x - 12 + 9 * sin(phase * 2 + i * 2.1) * t + 14 * (_strewn(i, 3) - .5), 122 - 74 * t, 1 - .5 * t, _thin(0xffffb858, 1 - t));
        }
      case 'rice-terraces':
        still(1, () {
          _heaven([0xff5a86c0, 0xffb0c4d4, 0xffffdcae, 0xffffc48c], to: 100);
          _wisps((end / 180).round(), const [0x66ffe8c8, 0x55ffc8a0], 4, y: 6, y2: 60, turn: -.08, long: 210, thick: 10);
          const cloud = [0xffa8a4b8, 0xffd8bcb0, 0xffffd8b0, 0xfffff6dc];
          _cumulus(x - 330, 100, 420, 64, cloud, 6, sun: 1);
          _cumulus(x + 330, 100, 420, 56, cloud, 13);
          disc(x - 30, 58, 36, 0x55fff2c4);
          disc(x - 30, 58, 15, 0xfffffbe0);
          for (final (u, w, h, tone, light, seed) in const [
            (-120.0, 300.0, 44.0, 0xff8fa4b8, 0xffd8c4b0, 3), (110.0, 300.0, 52.0, 0xff86a0b4, 0xffd0c0b0, 4), (-420.0, 330.0, 56.0, 0xff86a0b4, 0xffd0c0b0, 5), (410.0, 330.0, 56.0, 0xff8fa4b8, 0xffd8c4b0, 6), //
          ]) {
            _mountain(x + u, 104, w, h, [tone, light, 0, 0], seed, snow: 0, sun: u < 0 ? 1 : -1);
          }
          _haze(100, 26, 0xbbffe4bc);
          _forest((u) => 100 + _land(u, 5, 2), 6, 14, 6, 0xff6f907c, 8);
          // Paddies stepping down on both sides into the valley: each a pool of sky inside a green bank.
          const bank = [0xff1f4a38, 0xff3f7a3c, 0xff8ab84a, 0xffe0e07a];
          double rim(int row, double u) {
            final near = row / 5, out = (u - x + 10).abs();
            return 103 + row * 9.4 + near * 3 - (40 - 12 * near) * (1 - exp(-pow(out / (seen ? 165 : 270), 1.7))) + 3.4 * sin(u * .019 + row * .5) + 1.7 * sin(u * .051 + row * .8);
          }

          for (int row = 0; row < 6; row++) {
            final near = row / 5, deep = 4.6 + 3 * near;
            double top(double u) => rim(row, u);
            final below = _under(top, rough: .3, seed: row);
            _lay(below, bank[1]);
            // Its water, with the sun in the middle of the valley.
            Path along(double Function(double u) a, double Function(double u) b) {
              final path = Path();
              for (double u = -6; u <= end + 6; u += 5) {
                u == -6 ? path.moveTo(u, a(u)) : path.lineTo(u, a(u));
              }
              for (double u = end + 6; u >= -6; u -= 5) {
                path.lineTo(u, b(u));
              }
              return path..close();
            }

            double foot(double u) => top(u) + deep + 1.3 * sin(u * .06 + row * 3);
            final pool = along(top, foot);
            c.drawPath(
              pool,
              pen(0xffffffff)..shader = LinearGradient(colors: const [Color(0xff7aa6cc), Color(0xffb4c4cc), Color(0xffffe4b4), Color(0xfffff6d4), Color(0xffffdca8), Color(0xffb4c4cc), Color(0xff7aa6cc)], stops: const [0, .22, .4, .5, .6, .78, 1]).createShader(Rect.fromLTRB(x - 30 - (seen ? 290 : 460), 0, x - 30 + (seen ? 290 : 460), 1)),
            );
            ink.shader = null;
            c.save();
            c.clipPath(pool);
            final d = _Dice(60 + row), glints = Path(), shade = Path();
            for (int i = 0; i < end / 30; i++) {
              final u = d.between(0, end), v = d.between(0, end);
              _stroke(glints, u, top(u) + deep * .5, d.between(10, 30), .9, 0, d);
              _stroke(shade, v, top(v) + 1, d.between(20, 60), 1.8, 0, d);
            }
            _lay(shade, 0x885a84a4);
            _lay(glints, 0xddfffbe8);
            // Low walls between one paddy and the next, and rice coming up in some of them.
            for (double u = d.between(10, 60); u < end; u += d.between(56, 130)) {
              _lay(_ragged([u, top(u) - 1, u + 2.6 + near, top(u) - 1, u + 6 + 3 * near, foot(u) + 2, u + 2, foot(u) + 2], .4, u.round()), bank[2]);
              if (d.chance(.45)) _tufts((k) => top(k) + 2, foot(u + 20) + 1, 34, bank[1], u.round(), tall: 3.4 + near, thin: .5, from: u + 6, to: u + 52);
            }
            c.restore();
            // The bank below it: lit along its edge, grass hanging into its shade.
            c.save();
            c.clipPath(along(foot, (u) => rim(row + 1, u) + 1));
            _shadeDown(Path()..addRect(Rect.fromLTRB(-4, 50, end + 4, 160)), [bank[2], bank[1]], 80, 150);
            _tufts((u) => rim(row + 1, u) - 1, 156, (end / 1.6).round(), bank[0], 50 + row, tall: 4 + near, thin: 1, near: .02);
            for (final (tone, seed) in [(bank[1], 80), (bank[0], 90)]) {
              final path = Path(), dice = _Dice(seed + row);
              for (int i = 0; i < end / 5; i++) {
                final u = dice.between(0, end), v = foot(u), t = dice.between(.4, 1);
                _stroke(path, u, v + (rim(row + 1, u) - v) * t, dice.between(5, 16), dice.between(.8, 2), 0, dice);
              }
              _lay(path, tone);
            }
            c.restore();
            final edge = Path();
            for (double u = -6; u <= end + 6; u += 5) {
              u == -6 ? edge.moveTo(u, foot(u)) : edge.lineTo(u, foot(u));
            }
            c.drawPath(edge, pen(bank[3], 1.2 + .5 * near));
            if (row == 1) {
              for (final (u, s) in const [(-190.0, .62), (150.0, .7), (184.0, .5)]) {
                place(x + u, foot(x + u) + 2, s, () {
                  _lay(_ragged([-16, 1, 16, 1, 16, -14, -16, -14], .3, 1), 0xff8a5a40);
                  _lay(_ragged([-23, -12, 0, -33, 23, -12], .7, 2), 0xffc89a54);
                  _lay(_ragged([0, -33, 23, -12, 3, -12], .7, 3), 0xff8a6440);
                  box(-5, -9, 8, 10, 0xff40281f);
                });
              }
            }
          }
          for (final (u, h, w, seed) in const [(-250.0, 62.0, 66.0, 1), (268.0, 74.0, 78.0, 2), (-420.0, 78.0, 84.0, 3), (430.0, 66.0, 72.0, 4)]) {
            final at = x + u * (seen ? .74 : 1);
            _broadleaf(at, rim(1, at) + 8, h, w, const [0xff173e32, 0xff2f6a3a, 0xff7aa848, 0xffe0d470], 0xff3a2a26, seed + 20, sun: u < 0 ? 1 : -1);
          }
        });
        // A farmer in a straw hat with an ox, wading along the paddy.
        c.save();
        c.translate(x + 70 + 5 * sin(phase), 129);
        still(2, () {
          _lay(_ragged([-26, -4, -25, -13, -14, -16, 2, -15, 6, -12, 5, -5], .4, 1), 0xff3a2c34);
          _lay(_ragged([-34, -10, -32, -16, -24, -15, -24, -9, -31, -7], .4, 2), 0xff3a2c34);
          c.drawPath(_shapeOf('M-32-16C-36-19-34-23-29-23M-26-15C-24-20-20-20-19-23'), pen(0xffd8c8b0, 1.5));
          for (final u in const [-22.0, -17.0, -2.0, 3.0]) {
            box(u, -6, 3, 7, 0xff2c2028);
          }
          line(-24, -14, 3, -14.4, 0xff8a6a64, 1);
          line(8, -6, 12, -20, 0xff3a5a8a, 6);
          box(6, -7, 3, 8, 0xff2c2838);
          box(10, -7, 3, 8, 0xff2c2838);
          line(10, -16, 1, -13, 0xffc88a64, 1.6);
          shape(0xffe8c078, 'M4-21L12-28L20-21Z');
          shape(0xffa87a44, 'M12-28L20-21L12-21Z');
        }, at: const Rect.fromLTRB(-40, -32, 24, 4));
        c.restore();
        _gulls(x - 90, 34 + 2 * sin(phase), 6, 0xff5a6a80, 3);
      case 'aurora-lake':
        const shore = 92.0;
        void peaks() {
          const alp = [0xff13294e, 0xff20466c, 0xff3c7a94, 0xffc0e8e4];
          _mountain(x - 10, shore + 3, 280, 62, alp, 7, snow: .62, sun: -1);
          _mountain(x - 230, shore + 3, 320, 50, alp, 14, snow: .56, sun: 1);
          _mountain(x + 220, shore + 3, 320, 56, alp, 9, snow: .56);
          _mountain(x - 490, shore + 3, 330, 58, alp, 23, snow: .56, sun: 1);
          _mountain(x + 480, shore + 3, 330, 52, alp, 26, snow: .56);
          _forest((u) => shore + _land(u, 2, 3), 7, 16, 5, 0xff143250, 5);
        }

        still(1, () => _heaven([0xff081434, 0xff10305a, 0xff1f6478, 0xff62a89c], to: shore));
        _nightStars((end / 7).round(), 78, 0xffeafcff, 4);
        // Curtains of light, folding slowly; the lake has them once more.
        void lights(double thick) {
          for (final (i, (base, high, low, top, seed)) in const [(66.0, 50.0, 0xff4affb0, 0xff3a8ad8, 1.0), (54.0, 52.0, 0xff6affc8, 0xffa05ae0, 2.6), (74.0, 30.0, 0xff8affc0, 0xff3ac8c8, 4.4)].indexed) {
            final path = Path(), crest = Path();
            double foot(double u) => base + 13 * sin(u * .011 + seed + .5 * sin(phase)) + 6 * sin(u * .027 + seed * 2 + phase);
            for (double u = -8; u <= end + 8; u += 9) {
              u == -8 ? path.moveTo(u, foot(u)) : path.lineTo(u, foot(u));
              u == -8 ? crest.moveTo(u, foot(u)) : crest.lineTo(u, foot(u));
            }
            path
              ..lineTo(end + 8, base - high - 8)
              ..lineTo(-8, base - high - 8);
            c.drawPath(
              path..close(),
              pen(0xffffffff)..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(_thin(low, .62 * thick)), Color(_thin(low, .34 * thick)), Color(_thin(top, .2 * thick)), Color(_thin(top, 0))], stops: const [0, .3, .66, 1]).createShader(Rect.fromLTRB(0, base - high - 8, end, base + 14)),
            );
            ink.shader = null;
            // The brush strokes in them.
            for (int j = 0; j < end / 22; j++) {
              final u = end * _strewn(j, 5 + i), h = high * (.3 + .5 * _strewn(j, 9 + i)), v = foot(u);
              line(u, v - 1, u + 3, v - h, _thin(i == 1 ? 0xffd0ffe8 : low, (.12 + .2 * _strewn(j, 12 + i)) * thick * (.7 + .3 * sin(phase + j))), 1.6 + 3 * _strewn(j, 14 + i));
            }
            c.drawPath(crest, pen(_thin(0xffd8fff0, .55 * thick), 1.3));
          }
        }

        lights(1);
        still(2, () {
          peaks();
          final ice = Rect.fromLTRB(-4, shore, end + 4, 156);
          _shadeDown(Path()..addRect(ice), const [0xff4a9c9c, 0xff24607c, 0xff102c50], shore, 150);
        }, top: 20);
        c.save();
        c.clipRect(Rect.fromLTRB(0, shore, end, 152));
        c.translate(0, shore);
        c.scale(1, -.8);
        c.translate(0, -shore);
        lights(.8);
        c.restore();
        still(3, () {
          c.save();
          c.clipRect(Rect.fromLTRB(0, shore, end, 156));
          _mirrored(shore, .7, peaks);
          _shadeDown(Path()..addRect(Rect.fromLTRB(-4, shore, end + 4, 156)), const [0x332a7a8c, 0x661a4a70, 0xaa102c50], shore, 150);
          _brushed((_) => shore + 1, 152, (end / 26).round(), 0x669ae8dc, 7, long: 90, thick: 3.2);
          _brushed((_) => shore + 1, 152, (end / 26).round(), 0x88143a60, 8, long: 90, thick: 4);
          // Cracks through the ice.
          final d = _Dice(11), cracks = Path();
          for (int i = 0; i < end / 60; i++) {
            var p = Offset(d.between(0, end), d.between(shore + 12, 150));
            for (int k = 0; k < 2; k++) {
              var q = p, a = d.between(-.5, .5) + k * pi;
              cracks.moveTo(q.dx, q.dy);
              for (int j = 0; j < 5; j++) {
                q += Offset(cos(a) * d.between(10, 24), sin(a) * d.between(3, 8));
                a += d.between(-.6, .6);
                cracks.lineTo(q.dx, q.dy);
              }
            }
          }
          c.drawPath(cracks, pen(0x55d8fff8, 2.2));
          c.drawPath(cracks, pen(0xccd8fff8, .7));
          c.restore();
          // The near shore under snow, pines on it.
          double snow(double u) => 146 - 30 * exp(-pow((u - x + (seen ? 230 : 330)) / 150, 2)) - 26 * exp(-pow((u - x - (seen ? 220 : 330)) / 140, 2)) + _land(u, 3, 4);
          _drifts(snow, 2, 12, const [0xffc8f0ec, 0xff7fb4c4, 0xff3a6a90], 6);
          for (final (u, h, seed) in const [(-400.0, 116.0, 1), (-330.0, 94.0, 2), (-262.0, 108.0, 3), (-206.0, 72.0, 4), (236.0, 80.0, 5), (296.0, 112.0, 6), (364.0, 96.0, 7), (430.0, 114.0, 8)]) {
            final at = x + u * (seen ? .72 : 1);
            if (at < -30 || at > end + 30) continue;
            _pine(at, min(150, snow(at) + 8), h, const [0xff0a1c38, 0xff143a54, 0xff3c9a90, 0xffc4ece8], 60 + seed, wide: .23, bare: .13, white: .7, lit: .36, sun: u < 0 ? 1 : -1);
          }
          // Someone with a sledge, stopped to look up.
          place(x + 20, 134, 1, () {
            oval(8, 1, 40, 3, 0x66102c50);
            shape(0xff0c1e38, 'M-6 0L-5-14C-6-20-1-23 2-20C5-17 5-10 5 0H1L0-7L-2 0Z');
            disc(-.4, -25, 3.8, 0xffc8483c);
            disc(-1.2, -29.4, 1.4, 0xfff0f8f8);
            arc(-.4, -25, 3.8, 3, 1.4, 0xff8affd0, .8);
            line(5, -12, 20, -4, 0xff0c1e38, .8);
            line(19, -1, 42, -1, 0xff6a3a2c, 1.8);
            c.drawPath(_shapeOf('M42-1Q47-2 46-7'), pen(0xff6a3a2c, 1.6));
            box(22, -5, 20, 2, 0xffa8643c);
            box(25, -12, 13, 7, 0xff3a5a8a);
            line(25, -9, 38, -9, 0xffe8c078, 1);
          });
        }, top: shore - 86);
      case 'shipwreck-bay':
        const sea = 88.0;
        double sand(double u) => 116 + 7 * sin((u - x) * .008 + .6) + _land(u, 2, 3);
        still(1, () {
          _heaven([0xff3c4a94, 0xffa86aa0, 0xffff8f74, 0xffffd08c], to: sea + 1);
          _wisps((end / 150).round(), const [0x77ff9a80, 0x66ffc890, 0x558060a8], 6, y: 4, y2: 60, turn: -.07, long: 230, thick: 10);
          const cloud = [0xff8a5a98, 0xffc87890, 0xffff9f80, 0xffffdca0];
          _cumulus(x - 370, sea + 2, 460, 70, cloud, 7, sun: 1);
          _cumulus(x + 360, sea + 2, 420, 60, cloud, 12);
          disc(x - 150, 76, 40, 0x44fff0b8);
          disc(x - 150, 76, 19, 0xfffff2c0);
          _water(sea, const [0xffffb888, 0xffb8708c, 0xff4a4a8a], const [0xffffd8a0, 0xffa8648c, 0xffff9f80, 0xff5a5494], 9, foot: 128, long: 80, thick: 3.4);
          _brushed((_) => sea + 1, 122, 26, 0xfffff4cc, 10, long: 26, thick: 2.4, from: x - 178, to: x - 122);
          // Rocks standing in the bay.
          for (final (u, y, w, h, seed) in const [(-330.0, 100.0, 50.0, 40.0, 3), (-286.0, 102.0, 26.0, 22.0, 4), (250.0, 104.0, 70.0, 56.0, 5), (318.0, 108.0, 44.0, 32.0, 6), (-470.0, 104.0, 70.0, 56.0, 7), (440.0, 104.0, 80.0, 46.0, 8)]) {
            _boulder(x + u * (seen ? .74 : 1), y, w, h, const [0xff3a2a50, 0xff6a4464, 0xfff09a78, 0xff5a7a5a], seed, sun: u < -150 ? 1 : -1);
          }
          _lay(_under((u) => sand(u) - 5, rough: .7), 0xffd8a090);
          _lay(_under((u) => sand(u) - 3.4, rough: .7, seed: 4), 0xfffff0d8);
          _drifts(sand, 3, 12, const [0xffffd89a, 0xffe8a878, 0xffa86a70], 5);
          _dabs((u) => sand(u) + 6, 152, (end / 12).round(), 0xffa8686c, 14, size: 1);
        });
        // The surf coming in.
        final wash = .5 + .5 * sin(phase);
        for (final (k, color) in const [(0.0, 0xccfff4dc), (3.4, 0x77ffe8d0)]) {
          final path = Path();
          for (double u = -6; u <= end + 6; u += 7) {
            final v = sand(u) - 6 + k - 5 * (1 - wash) + 1.5 * sin(u * .09 + k);
            u == -6 ? path.moveTo(u, v) : path.lineTo(u, v);
          }
          c.drawPath(path, pen(color, 2.2 - k * .3));
        }
        still(2, () {
          // The wreck lies over on its side, bow to the sunset, ribs showing where the planks are gone.
          place(x + 34, 138, 1.06, () {
            const dark = 0xff2c1a34, wood = 0xff5c3440, plank = 0xff8a5044, lit = 0xfff0a070;
            _lay(_ragged([-104, 6, 96, 9, 112, 4, 60, -2, -60, -2], 1, 1), 0x88502a50);
            c.save();
            c.rotate(-.07);
            // Far ribs.
            for (int i = 0; i < 8; i++) {
              c.drawPath(_shapeOf('M${14 + i * 11} 2C${22 + i * 11} -14 ${20 + i * 11} -30 ${13 + i * 11} -${40 - (i - 4).abs() * 1.6}'), pen(dark, 2.6));
            }
            final hull = _ragged([-108, -50, -92, -46, -60, -36, -20, -30, 12, -30, 20, -22, 34, -24, 44, -14, 62, -16, 70, -8, 90, -10, 98, 4, 60, 9, -40, 9, -72, 2, -92, -18], 1.1, 2);
            _lay(hull, wood);
            c.save();
            c.clipPath(hull);
            final d = _Dice(5);
            for (int i = 0; i < 7; i++) {
              final v = -40 + i * 7.6;
              c.drawPath(_shapeOf('M-112 ${v - 8}C-70 ${v + 10} -20 ${v + 13} 104 ${v + 9}'), pen(i.isEven ? plank : _mix(plank, wood, .5), 5));
              c.drawPath(_shapeOf('M-112 ${v - 4.6}C-70 ${v + 13.4} -20 ${v + 16.4} 104 ${v + 12.4}'), pen(dark, 1.1));
            }
            final light = Path(), nails = Path();
            for (int i = 0; i < 22; i++) {
              final u = d.between(-104, -10), v = d.between(-44, 0);
              _stroke(light, u, v + (u + 104) * .1, d.between(8, 24), d.between(1.2, 2.6), .2, d);
              nails.addOval(Rect.fromCircle(center: Offset(d.between(-80, 90), d.between(-24, 6)), radius: .7));
            }
            _lay(light, lit);
            _lay(nails, dark);
            _lay(_ragged([-34, -16, -20, -20, -8, -14, -10, -4, -26, -2, -36, -8], 1.4, 7), dark);
            _lay(_ragged([26, -8, 40, -10, 46, -2, 34, 3, 24, 0], 1.2, 8), dark);
            _shadeDown(Path()..addRect(const Rect.fromLTRB(-120, -14, 120, 12)), const [0x00301838, 0x99301838], -14, 10);
            c.restore();
            // Near ribs, the rail, the stem.
            for (int i = 0; i < 6; i++) {
              c.drawPath(_shapeOf('M${20 + i * 13} 6C${30 + i * 13} -10 ${29 + i * 13} -26 ${21 + i * 13} -${37 - i * 2.6}'), pen(wood, 3.4));
              c.drawPath(_shapeOf('M${19 + i * 13} 4C${28.6 + i * 13} -10 ${27.6 + i * 13} -26 ${19.8 + i * 13} -${36.4 - i * 2.6}'), pen(lit, .9));
            }
            c.drawPath(_shapeOf('M-112-53C-70-38-30-32 14-32'), pen(plank, 3.4));
            c.drawPath(_shapeOf('M-112-54.6C-70-39.6-30-33.6 14-33.6'), pen(lit, 1.1));
            line(-106, -50, -142, -68, dark, 3.4);
            line(-106, -51.4, -142, -69.4, lit, .9);
            for (int i = 0; i < 9; i++) {
              final t = i / 9;
              line(-88 + t * 90, -44 + t * 13, -89 + t * 90, -51 + t * 13, plank, 1.6);
            }
            c.drawPath(_shapeOf('M-90-51C-60-40-30-37 -6-37'), pen(plank, 1.8));
            // Masts, one broken off.
            line(-48, -32, -34, -110, dark, 5);
            line(-49.6, -32, -35.4, -110, lit, 1.2);
            line(8, -26, 14, -62, dark, 5);
            _lay(_ragged([11, -58, 17, -58, 18, -68, 15, -63, 12.6, -70], .4, 9), dark);
            line(6.6, -26, 12.4, -62, lit, 1.1);
            line(-68, -80, -10, -70, dark, 2.8);
            line(-68, -81, -10, -71, lit, .8);
            for (final (u, v) in const [(-104.0, -50.0), (-70.0, -41.0), (12.0, -30.0)]) {
              line(-35, -104, u, v, dark, .7);
            }
            line(14, -60, -36, -90, dark, .7);
            c.restore();
          });
          // Half in the sand: an anchor, a barrel, a crate, planks.
          place(x - 118, 146, .9, () {
            c.rotate(.5);
            line(0, 0, 0, -26, 0xff30304c, 3);
            c.drawPath(_shapeOf('M-13-6C-11 4 11 4 13-6M-6-21H6'), pen(0xff30304c, 3));
            disc(0, -29, 3, 0xff30304c, 2);
            line(-1, -2, -1, -26, 0xffc88a84, .9);
          });
          _lay(_ragged([x - 140, 153, x - 116, 145, x - 92, 153], .8, 21), 0xffe8a878);
          place(x + 168, 146, 1, () {
            _lay(_ragged([-11, 4, -9, -14, 7, -16, 10, 3], .5, 2), 0xff7a4a40);
            _lay(_ragged([-11, 4, -9, -14, -3, -15, -4, 4], .5, 3), 0xffc88060);
            line(-10.4, -3, 9, -5, 0xff3a2438, 1.8);
            line(-9.6, -10, 8, -12, 0xff3a2438, 1.8);
          });
          line(x - 60, 149, x - 24, 145, 0xff6a3c40, 3);
          line(x - 60, 148, x - 24, 144, 0xfff0a070, .9);
          _tufts((u) => sand(u) + 10, 154, (end / 14).round(), 0xff8a8a50, 22, tall: 11, thin: 1);
        });
        // What's left of a sail, moving in the wind.
        c.save();
        c.translate(x + 34, 138);
        c.scale(1.06);
        c.rotate(-.07);
        final wind = 2.4 * sin(phase), snap = 2 * sin(phase * 2 + 1);
        shape(0xffe8c4a4, 'M-66-79L-14-70.6L${-16 + wind}-54L${-24 + wind}-58L${-30 + snap}-46L${-40 + wind}-56L${-48 + snap}-40L${-58 + wind}-58Z');
        shape(0xffb8848c, 'M-34-74L-14-70.6L${-16 + wind}-54L${-24 + wind}-58L${-28 + snap}-50Z');
        c.restore();
        _glints(16, sea + 3, 112, 0xfffff8dc, 6, from: x - 230, to: x - 70, long: 10);
        _gulls(x - 20 + 6 * sin(phase), 30, 5, 0xff4a3a6a, 9);
      default:
        return false;
    }
    return true;
  }
}
