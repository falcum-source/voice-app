part of 'card_styles.dart';

/// Where the banners of the first card styles (those that are only colours or a frame) take place, the light there,
/// and which arrangement of the landscape.
const _firstPlaces = <String, (_Land, int, int)>{
  'plain': (_Land.plain, 0xffaab6d0, 1),
  'banner': (_Land.hills, 0xff9db8ff, 2),
  'custom': (_Land.plain, 0xffffb0e8, 3),
  'midnight': (_Land.peaks, 0xffa9bcff, 4),
  'sunset': (_Land.sea, 0xffffb072, 5),
  'ocean': (_Land.sea, 0xff7fe4f5, 6),
  'forest': (_Land.pines, 0xffc9ee9a, 7),
  'sakura': (_Land.boughs, 0xffffb3d2, 8),
  'gold': (_Land.rays, 0xffffd97a, 9),
  'neon': (_Land.grid, 0xffff69d2, 1),
  'holo': (_Land.lights, 0xffb9a8ff, 2),
  'ember': (_Land.pines, 0xffff9a4a, 3),
  'christmas': (_Land.lights, 0xffffd36b, 4),
  'evergreen': (_Land.pines, 0xffd8ffc4, 5),
  'candy-cane': (_Land.hills, 0xffffc9cf, 6),
  'gingerbread': (_Land.lights, 0xffffd9a0, 7),
  'snowfall': (_Land.pines, 0xffbcd4ff, 8),
  'frost': (_Land.ice, 0xffcff4ff, 9),
  'aurora': (_Land.peaks, 0xff8dffd0, 1),
  'storm': (_Land.storm, 0xffb9c8ff, 2),
  'smoke': (_Land.city, 0xffb8c4d8, 3),
  'inferno': (_Land.flames, 0xffff7a1a, 4),
  'waves': (_Land.sea, 0xff9ff0ff, 5),
  'dice': (_Land.felt, 0xffbfffcf, 6),
  'jackpot': (_Land.stage, 0xffffd76b, 7),
  'royal-flush': (_Land.felt, 0xffffe39a, 8),
  'roulette': (_Land.drapes, 0xffffb36b, 9),
  'shootout': (_Land.dunes, 0xffffc07a, 1),
  'pixel': (_Land.grid, 0xffff7fc0, 2),
  'eclipse': (_Land.peaks, 0xffffb3e6, 3),
  'ultraviolet': (_Land.ice, 0xffc39bff, 4),
  'nebula': (_Land.space, 0xffb3a0ff, 5),
  'blue-hour': (_Land.city, 0xffb9d4ff, 6),
  'night-train': (_Land.peaks, 0xffd8e2ff, 7),
  'oil-slick': (_Land.plain, 0xff8affdf, 8),
  'apricot': (_Land.hills, 0xffffc08a, 9),
  'mulberry': (_Land.boughs, 0xffff9fe0, 1),
  'terracotta': (_Land.dunes, 0xffffb98f, 2),
  'marigold': (_Land.hills, 0xffffd06a, 3),
  'rosewood': (_Land.drapes, 0xffffb0bd, 4),
  'peach-dusk': (_Land.clouds, 0xffffc3ae, 5),
  'lagoon': (_Land.sea, 0xff8ffff0, 6),
  'juniper': (_Land.pines, 0xffc8f0d8, 7),
  'moss': (_Land.fronds, 0xffd9f08a, 8),
  'glacier': (_Land.ice, 0xffd4f3ff, 1),
  'dunes': (_Land.dunes, 0xffffdca6, 3),
  'deep-sea': (_Land.deep, 0xff7fc8ff, 2),
  'pearl': (_Land.clouds, 0xffffffff, 3),
  'porcelain': (_Land.boughs, 0xffffffff, 4),
  'mint-milk': (_Land.hills, 0xfff4fff9, 5),
  'blush': (_Land.sea, 0xffffffff, 6),
  'lilac-mist': (_Land.hills, 0xffffffff, 7),
  'lemon-ice': (_Land.rays, 0xffffffff, 8),
  'copper': (_Land.tech, 0, 9),
  'moonstone': (_Land.clouds, 0, 1),
  'opal': (_Land.lights, 0, 2),
  'orchid': (_Land.fronds, 0, 3),
  'sea-glass': (_Land.sea, 0, 4),
  'solar': (_Land.space, 0, 5),
  'black-pearl': (_Land.deep, 0, 6),
  'amethyst': (_Land.bricks, 0, 7),
  'deco': (_Land.plain, 0, 8),
  'circuit': (_Land.tech, 0, 9),
  'stitch': (_Land.lights, 0, 1),
  'orbit': (_Land.space, 0, 2),
  'diamonds': (_Land.rays, 0, 3),
  'pearls': (_Land.drapes, 0, 4),
  'chain': (_Land.bricks, 0, 5),
  'rosettes': (_Land.stage, 0, 6),
  'beats': (_Land.lights, 0, 7),
  'chevron': (_Land.city, 0, 8),
  'piano': (_Land.drapes, 0, 9),
  'braid': (_Land.runes, 0, 1),
  'ivy': (_Land.bricks, 0, 2),
  'lotus': (_Land.sea, 0, 3),
  'frostleaf': (_Land.fronds, 0, 4),
  'sunburst': (_Land.hills, 0, 5),
  'glowedge-purple': (_Land.runes, 0, 6),
  'glowedge-blue': (_Land.deep, 0, 7),
  'glowedge-pink': (_Land.city, 0, 8),
  'glowedge-gold': (_Land.clouds, 0, 9),
  'glowedge-green': (_Land.fronds, 0, 1),
  'darkedge': (_Land.hall, 0, 2),
  'darkedge-red': (_Land.streaks, 0, 3),
  'darkedge-purple': (_Land.graves, 0, 4),
  'darkedge-blue': (_Land.pines, 0, 5),
  'voidedge': (_Land.space, 0, 6),
  'blazeedge': (_Land.road, 0, 7),
  'crackleedge': (_Land.storm, 0, 8),
  'tideedge': (_Land.sea, 0, 9),
  'inkedge': (_Land.peaks, 0, 1),
};

extension _FirstBanners on _BannerArt {
  /// What stands on the banner of [id], one of [_firstPlaces], in the colours of [q].
  void drawFirst(String id, _Hue q) {
    final low = q.low, light = q.light, near = q.near, pale = _mix(light, 0xffffffff, .6);
    final x = mid, bob = 3 * sin(phase);
    switch (id) {
      case 'plain':
        for (int i = 0; i < 5; i++) {
          gleam(end * (.3 + .16 * i), 40 + 60 * _strewn(i, 3), 9, pale, shift: i * 1.4);
        }
      case 'banner':
        for (int i = 0; i < 3; i++) {
          final u = x + (i - 1) * 74, h = i == 1 ? 104.0 : 84.0, color = _mix(light, i == 1 ? 0xffffffff : low, i == 1 ? .1 : .3);
          line(u, 150, u, 146 - h, near, 4);
          disc(u, 145 - h, 4, pale);
          final flag = Path()..moveTo(u + 2, 150 - h);
          for (int j = 1; j <= 8; j++) {
            flag.lineTo(u + 2 + j * 7, 150 - h + j * 2.4 + 3.4 * sin(phase * 2 - j * .8 + i));
          }
          for (int j = 8; j >= 0; j--) {
            flag.lineTo(u + 2 + j * 7, 190 - h - j * 1.6 + 3.4 * sin(phase * 2 - j * .8 + i));
          }
          c.drawPath(flag..close(), pen(color));
        }
      case 'custom':
        const colors = [0xffff5f8f, 0xffffa84f, 0xfff7e36b, 0xff5fe0a0, 0xff5fb8ff, 0xffa77bff];
        still(1, () {
          for (int i = 0; i < 6; i++) {
            c.drawPath(
              Path()
                ..moveTo(x - 150 * fit, 96.0 + i * 7)
                ..cubicTo(x - 90 * fit, 30.0 + i * 8, x - 40 * fit, 120.0 + i * 6, x + 10, 74.0 + i * 5),
              pen(colors[i], 8),
            );
          }
        });
        stand(2, x + 34, 44 + bob, 1, () => _brush(0xffff5f8f, 0xffc48a5a, 0xffd8dcea), turn: .78);
      case 'midnight':
        still(1, () {
          glow(x, 56, 110, _thin(light, .6));
          crescent(x, 56, 40, .52, pale);
        });
        line(x + 12, 0, x + 12, 46 + bob, _thin(pale, .5), .8);
        c.drawPath(spark(x + 12, 56 + bob, 11, points: 5, waist: .46), pen(0xffffe9a8));
        final t = time * 2 % 1;
        if (t < .5) line(end * (.9 - t), 12 + 90 * t, end * (.93 - t) + 18, 4 + 90 * t, _thin(pale, 1 - t * 2), 1.6);
      case 'sunset':
        still(1, () {
          glow(x, 88, 130, _thin(light, .8));
          c.save();
          c.clipRect(Rect.fromLTRB(0, 0, end, 104));
          disc(x, 92, 52, 0xffffd98a);
          for (int i = 0; i < 6; i++) {
            box(x - 60, 74.0 + i * 6, 120, 1.2 + i * .7, _mix(low, light, .5));
          }
          c.restore();
        });
        place(x + 112 * fit, 104, 1, () => _palm(-16, near, _mix(near, light, .1)));
        place(x + 146 * fit, 108, .8, () => _palm(14, near, _mix(near, light, .1)));
      case 'ocean':
        place(x, 92 + 5 * sin(phase), 1.1, () => _whaleTail(_mix(low, 0xff000820, .35), _mix(low, light, .4)), turn: .06 * sin(phase));
        for (int i = 0; i < 12; i++) {
          final t = (time * 2 + i / 12) % 1, a = -pi / 2 + (i - 5.5) * .2;
          disc(x + cos(a) * 70 * t, 128 + sin(a) * 84 * t + 60 * t * t, 3 * (1 - t), _thin(pale, .9));
        }
        c.drawPath(swell(130, phase + 2, 5), pen(near));
        c.drawPath(swell(130, phase + 2, 5), pen(_thin(light, .5), 1));
      case 'forest':
        still(1, () {
          glow(x, 100, 120, _thin(0xffffc86a, .5));
          place(x, 100, 1, () => _cabin(0xff7a4a2a, 0xff4a2c1c, 0xffffcf6a));
          land_(143, 6, 3, near);
        });
        for (int i = 0; i < 5; i++) {
          final t = (time + i / 5) % 1;
          disc(x - 21 + 12 * sin(t * 5 + i), 60 - 54 * t, 5 + 9 * t, _thin(pale, .34 * (1 - t)));
        }
      case 'sakura':
        for (final (i, u, y, s) in [(1, -.08, 60.0, .8), (2, 0.0, 74.0, 1.15), (3, .1, 54.0, .7)]) {
          final turn = .07 * sin(phase + i * 2), v = x + end * u;
          line(v, 0, v, y - 30 * s, near, 1.2);
          glow(v, y, 60 * s, _thin(0xffffd9a0, .55));
          stand(i, v, y, s, () => _paperLantern(0xffff7fa6, 0xffffe3c0, 0xff4a1a30), turn: turn);
        }
        falling((end / 24).round(), 0xffffc3da, size: 2.4, sway: 26);
      case 'gold':
        still(1, () {
          for (final (u, y) in [(-56.0, 132.0), (0.0, 132.0), (56.0, 132.0), (-28.0, 107.0), (28.0, 107.0)]) {
            _ingot(x + u, y, 0xfffff0b8, 0xffe0a83a, 0xffa8741a);
          }
        });
        stand(2, x, 58 + bob, 1, () => _goldCrown(0xffffe39a, 0xffc98a1f, 0xffe8334a));
        for (int i = 0; i < 6; i++) {
          gleam(x + (i - 2.5) * 30, 40 + 84 * _strewn(i, 4), 11, 0xffffffff, shift: i * 1.9);
        }
      case 'neon':
        final on = (time * 24).floor() % 17 == 3 ? .35 : 1.0;
        for (final (width, alpha) in [(13.0, .16), (7.0, .3), (2.6, 1.0)]) {
          disc(x, 62, 44, _thin(0xff4eeaff, alpha), width);
          c.save();
          c.translate(x, 62);
          shape(_thin(width < 3 ? 0xffffd6f4 : 0xffff3fc0, alpha * on), 'M8-32L-18 6H-2L-8 32L18-8H2Z', width);
          c.restore();
        }
      case 'holo':
        glow(x, 74, 110, 0x66ffffff);
        place(x, 74 + bob, 1.16, _discRainbow, turn: .5 * sin(phase));
        for (int i = 0; i < 5; i++) {
          gleam(x + 80 * cos(i * 1.3), 74 + 46 * sin(i * 1.3), 10, 0xffffffff, shift: i * 1.3);
        }
      case 'ember':
        glow(x, 118, 140 + 8 * sin(phase * 4), _thin(0xffff8a2a, .7));
        place(x, 104, 1.08, () => _campfire(0xffff4a1a, 0xffffa62a));
        falling((end / 30).round(), 0xffffb347, size: 1.5, up: true);
      case 'christmas':
        for (final (i, u, y, r, a, b) in [
          (1, -.2, 60.0, 15.0, 0xff2f8f5a, 0xffffe39a),
          (2, -.09, 86.0, 22.0, 0xffe0333f, 0xfffff1c4),
          (3, .12, 70.0, 18.0, 0xffd9a63a, 0xffa31a26),
          (4, .23, 52.0, 13.0, 0xff3a6fd8, 0xffffffff),
        ]) {
          place(x + end * u, 0, 1, () => still(i, () => _bauble(0, y, r, a, b), at: Rect.fromLTRB(-30, 0, 30, 130)), turn: .05 * sin(phase + i));
        }
        stand(5, x + 6, 112, 1, () => _gift(0xff1f7a4a, 0xffffd36b));
      case 'evergreen':
        still(1, () {
          for (int i = 0; i < 4; i++) {
            final w = 20.0 + i * 11, y = 44.0 + i * 24;
            poly(_mix(0xff2f8a4a, near, i * .06), [x, y - 36, x + w, y + 8, x - w, y + 8]);
            poly(0x22000000, [x, y - 36, x + w, y + 8, x + w * .2, y + 8]);
            for (double u = -w; u < w - 4; u += 10) {
              disc(x + u + 5, y + 7, 5, 0xffeaf6ff);
            }
          }
          box(x - 6, 124, 12, 20, 0xff4a2c1c);
        });
        for (int i = 0; i < 12; i++) {
          final row = i % 4, y = 40.0 + row * 24, w = 8.0 + row * 10;
          final on = .5 + .5 * sin(phase * 3 + i * 1.8), color = const [0xffff5a5a, 0xffffd36b, 0xff6bc7ff][i % 3];
          disc(x + w * (2 * _strewn(i, 6) - 1), y, 3, _thin(color, .4 + .6 * on));
        }
        glow(x, 9, 34, 0xaaffe08a);
        c.drawPath(spark(x, 9, 11, points: 5, waist: .46), pen(0xffffe27a));
        falling((end / 13).round(), 0xddffffff);
      case 'candy-cane':
        still(1, () {
          place(x - 22, 74, 1.24, () => _candyCane(0xffe8263a), turn: -.36);
          c.save();
          c.translate(x + 22, 74);
          c.scale(-1, 1);
          c.rotate(-.36);
          c.scale(1.24);
          _candyCane(0xffe8263a);
          c.restore();
          place(x, 92, .9, () => twice(() => shape(0xff2f9a5a, 'M0 0C10-20 40-24 42-8C44 6 18 14 0 0ZM0 2L22 34L12 32L6 40Z')));
          disc(x, 92, 7, 0xff1f7a44);
          land_(142, 7, 4, 0xfff4f7ff);
        });
        falling((end / 14).round(), 0xddffffff);
      case 'gingerbread':
        still(1, () {
          land_(134, 6, 2, 0xfffbf3ea);
          for (int i = 0; i < 4; i++) {
            final u = x + const [-120, -74, 78, 124][i] * fit, h = 34.0 + 12 * (i % 2);
            for (int j = 0; j < 3; j++) {
              poly(0xff3f8a5a, [u, 132 - h + j * 10, u + 8 + j * 4, 132 - h + 16 + j * 10, u - 8 - j * 4, 132 - h + 16 + j * 10]);
            }
          }
        });
        stand(2, x, 96, 1.14, _gingerHouse);
        falling((end / 18).round(), 0xddffffff);
      case 'snowfall':
        still(1, () => land_(140, 7, 5, 0xffdfeaff));
        stand(2, x, 96, 1, _snowman);
        falling((end / 9).round(), 0xeeffffff, size: 1.9);
      case 'frost':
        glow(x, 74, 120, 0x88d8f8ff);
        place(x, 74, 1, () => still(1, () => _snowflake(0xffffffff, 54), at: const Rect.fromLTRB(-60, -60, 60, 60)), turn: phase / 6);
        place(x + 96 * fit, 40, .34, () => still(2, () => _snowflake(0xffd8f4ff, 54), at: const Rect.fromLTRB(-60, -60, 60, 60)), turn: -phase / 6);
        place(x - 92 * fit, 100, .28, () => still(3, () => _snowflake(0xffd8f4ff, 54), at: const Rect.fromLTRB(-60, -60, 60, 60)), turn: phase / 6);
      case 'aurora':
        for (int i = 0; i < 3; i++) {
          final color = const [0xff3dffb0, 0xff2fc4ff, 0xffa66bff][i], path = Path(), back = <Offset>[];
          for (double u = -10; u <= end + 20; u += 12) {
            final y = 26 + i * 15 + 15 * sin(u * .013 + phase + i * 2) + 7 * sin(u * .037 - phase * 2 + i);
            u < 0 ? path.moveTo(u, y) : path.lineTo(u, y);
            back.add(Offset(u, y + 44 + 12 * sin(u * .05 + i)));
          }
          for (final p in back.reversed) {
            path.lineTo(p.dx, p.dy);
          }
          shaded(path..close(), Rect.fromLTRB(0, 14.0 + i * 14, end, 96.0 + i * 14), [_thin(color, 0), _thin(color, .62), _thin(color, 0)], begin: Alignment.topCenter, end: Alignment.bottomCenter);
        }
        still(1, () {
          land_(140, 8, 6, near);
          poly(0xffffa04a, [x - 30, 139, x, 104, x + 34, 139]);
          poly(0xffb8541a, [x, 104, x + 34, 139, x + 12, 139]);
          poly(0xff3a1a10, [x - 8, 139, x, 112, x + 6, 139]);
        });
        glow(x, 130, 70, 0x55ffb35a);
      case 'storm':
        final flash = pow(max(0, sin(phase * 2 + 1)), 8).toDouble();
        glow(x, 40, 170, _thin(pale, .2 + .5 * flash));
        c.drawPath(_bolt(x, -4, 146, 14), pen(_thin(light, .35), 10));
        c.drawPath(_bolt(x, -4, 146, 14), pen(0xfff4f6ff));
        c.drawPath(_bolt(x + 128 * fit, 8, 96, -16), pen(_thin(pale, .35 + .6 * flash)));
        c.drawPath(_bolt(x - 118 * fit, 8, 84, 12), pen(_thin(pale, .3 + .4 * flash)));
      case 'smoke':
        for (int i = 0; i < 16; i++) {
          final t = (time + i / 16) % 1, a = -.5 * pi + .9 * sin(i * 2.4);
          disc(x + cos(a) * 130 * t * fit, 92 - 78 * t, 12 + 34 * t, _thin(_mix(0xffdfe6f2, low, .5 * t), .5 * (1 - t)));
        }
        stand(1, x, 108, 1, () => _smokeCan(0xff5a6a4a, 0xffffc94a), turn: .16);
      case 'inferno':
        glow(x, 70, 130, 0xaaffb02a);
        stand(1, x, 78 + bob, 1.16, () => _oni(0xffd8261a, 0xff1c0406, 0xffffd98a));
        for (final u in [-13.0, 13.0]) {
          glow(x + u * 1.5, 66 + bob, 13, _thin(0xffffe066, .5 + .4 * sin(phase * 3)));
        }
        falling((end / 22).round(), 0xffffc93a, up: true, speed: 2);
      case 'waves':
        final tilt = .1 * sin(phase), up = 6 * sin(phase + 1);
        still(1, () {
          c.save();
          c.translate(x, 150);
          shape(_mix(low, 0xff021020, .3), 'M-190 10C-110 0-70-40-20-86C20-118 78-112 92-66C74-88 40-82 34-50C28-16 80 4 190 10Z');
          shape(light, 'M-190 10C-110 0-70-40-20-86C20-118 78-112 92-66C70-100 22-98-12-66C-60-20-110 6-190 10Z');
          for (int i = 0; i < 9; i++) {
            disc(20.0 + i * 9, -101 + i * i * .5, 6 + i % 3 * 2.0, 0xffffffff);
          }
          c.restore();
        });
        place(x - 34, 74 + up, .86, () => still(2, () => _surfer(0xfff0503a, 0xfffff0c8), at: const Rect.fromLTRB(-60, -46, 60, 44)), turn: -.5 + tilt);
      case 'dice':
        for (final (i, u, y, s, turn) in [(1, -32.0, 84.0, 1.3, -.2), (2, 40.0, 70.0, 1.05, .34)]) {
          oval(x + u, y + 44 * s, 34 * s, 7, 0x44000000);
          stand(i, x + u, y + bob * i, s, () => i == 1
              ? _die(0xfffffaf0, 0xffcfc8b8, 0xffffffff, 0xffd8263a, const [(-15.0, 0.0), (-7.0, 10.0), (1.0, 20.0), (-15.0, 14.0), (1.0, 6.0)])
              : _die(0xffd8263a, 0xff94142a, 0xfff04a5a, 0xffffffff, const [(-15.0, -1.0), (-7.0, 10.0), (1.0, 21.0)]), turn: turn + .04 * sin(phase + i));
        }
      case 'jackpot':
        glow(x, 74, 130, 0x88ffd35a);
        place(x, 78, 1.1, () {
          _slots();
          for (int i = 0; i < 3; i++) {
            words('7', -25.0 + i * 22, 2, 22, 0xffd8263a);
          }
        });
        for (int i = 0; i < 14; i++) {
          final t = (time * 2 + i / 14) % 1, side = i.isEven ? 1 : -1, u = x + side * (40 + 110 * t * fit);
          oval(u, 90 - 170 * t * (1 - t) * 1.4 + 60 * t * t, 6 * cos(phase * 4 + i).abs() + 1, 6, 0xffffd35a);
        }
      case 'royal-flush':
        for (int i = 0; i < 5; i++) {
          final a = (i - 2) * (.26 + .02 * sin(phase));
          stand(i + 1, x + sin(a) * 86, 150 - cos(a) * 82, 1.12, () => _pokerCard(0, const ['10', 'J', 'Q', 'K', 'A'][i]), turn: a, r: 32);
        }
      case 'roulette':
        glow(x, 76, 120, 0x66ffb36b);
        place(x, 76, 1.34, () => _rouletteWheel(phase));
      case 'shootout':
        still(1, () {
          for (final (u, s) in [(-150.0, 1.0), (128.0, 1.2), (176.0, .8)]) {
            place(x + u * fit, 128, s, () {
              round(-6, -46, 12, 60, 6, near);
              c.drawPath(_shapeOf('M-4-6H-22V-26'), pen(near, 8));
              c.drawPath(_shapeOf('M4-14H20V-34'), pen(near, 8));
            });
          }
        });
        place(x, 72, 1.24, () => _cylinder(0xffaeb6c4, 0xff2a2c36, 0xffe8b04a, phase / 6));
      case 'pixel':
        final beat = 1 + .07 * pow(max(0, sin(phase * 3)), 4);
        glow(x, 58, 90, 0x77ff4fa3);
        place(x, 58, beat, () => _pixelHeart(7));
        for (int i = 0; i < 7; i++) {
          final p = 4.0 + 2 * (i % 2), y = (112 - (time + i / 7) % 1 * 110) ~/ 4 * 4.0;
          box(x + (i - 3) * 34, y, p, p, const [0xffff4fa3, 0xffffe066, 0xff8a5cff][i % 3]);
        }
      case 'eclipse':
        _blackSun(x, 62, 40);
        gleam(x + 29, 34, 24, 0xffffffff, n: 1);
      case 'ultraviolet':
        glow(x, 92, 130, 0xaa8a4bff);
        still(1, () {
          for (final (u, w, h, lean) in [(-44.0, 11.0, 56.0, -24.0), (42.0, 12.0, 64.0, 24.0), (-20.0, 14.0, 92.0, -12.0), (20.0, 13.0, 84.0, 14.0), (0.0, 17.0, 122.0, 0.0)]) {
            _crystal(x + u, 148, w, h, lean, 0xff4a1ea8, 0xff8a4bff, 0xffe0c8ff);
          }
        });
        for (int i = 0; i < 6; i++) {
          gleam(x + (i - 2.5) * 22, 40 + 70 * _strewn(i, 2), 10, 0xfff4e8ff, shift: i * 2.2);
        }
      case 'nebula':
        c.save();
        c.translate(x, 74);
        c.scale(2.3, 1.15);
        still(1, () => _galaxy(0xffa07cff, 0xffd8f2ff), at: const Rect.fromLTRB(-90, -90, 90, 90));
        c.restore();
        for (int i = 0; i < 7; i++) {
          gleam(x + 90 * cos(i * 2.4) * (.4 + .1 * i), 74 + 46 * sin(i * 2.4), 7, 0xffffffff, shift: i * 1.7);
        }
      case 'blue-hour':
        still(1, () {
          _wash([_thin(_mix(low, near, .3), .0), _mix(low, near, .3), near], from: 112);
          _bridge(end * .16, end + 20, 112, _mix(near, 0xff0a1024, .5), 0xffffd98a);
        });
        for (int i = 0; i < 6; i++) {
          final t = (time * 2 + i / 6) % 1, away = i.isEven;
          disc(end * (.16 + .84 * (away ? t : 1 - t)), 110, 1.7, away ? 0xffff6a5a : 0xfffff3c0);
        }
      case 'night-train':
        still(1, () {
          box(0, 136, end, 3, 0xff6a7490);
          for (double u = 0; u < end; u += 13) {
            box(u, 139, 7, 5, 0xff1c2338);
          }
        });
        final shake = .8 * sin(phase * 8);
        c.save();
        c.translate(x, 96 + shake);
        shaded(_shapeOf('M46 2L260-28V60Z'), const Rect.fromLTRB(46, -30, 260, 60), [0x99fff0b0, 0x00fff0b0], begin: Alignment.centerLeft, end: Alignment.centerRight);
        c.restore();
        for (int i = 0; i < 9; i++) {
          final t = (time * 2 + i / 9) % 1;
          disc(x + 33 - 190 * t, 58 - 26 * t, 7 + 17 * t, _thin(0xffdfe6f6, .5 * (1 - t)));
        }
        stand(2, x, 96 + shake, 1, () => _steamTrain(0xff26304e, 0xffc9a35a, 0xffffe39a));
        for (int i = 1; i < 6; i++) {
          final u = x - 62 - i * 78.0;
          if (u < -80) break;
          still(10 + i, () {
            box(u - 8, 84, 72, 40, 0xff1c2440);
            box(u - 8, 80, 72, 5, 0xffc9a35a);
            for (int j = 0; j < 4; j++) {
              box(u - 2 + j * 17, 92, 11, 14, 0xffffd98a);
            }
            disc(u + 8, 128, 8, 0xff10162a);
            disc(u + 48, 128, 8, 0xff10162a);
          }, at: Rect.fromLTRB(u - 10, 76, u + 68, 138));
        }
      case 'oil-slick':
        const colors = [0xffff5fa8, 0xffffb35a, 0xfff2ff7a, 0xff5affc0, 0xff5ab4ff, 0xffa85aff];
        for (int i = 11; i >= 0; i--) {
          final path = Path();
          for (int j = 0; j <= 48; j++) {
            final a = j * pi / 24, r = (6 + i * 7.0) * (1 + .12 * sin(a * 3 + phase + i * .4) + .07 * sin(a * 5 - phase * 2 + i * .7));
            final p = Offset(x + cos(a) * r * 1.9, 76 + sin(a) * r * .86);
            j == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
          }
          c.drawPath(path..close(), pen(_thin(colors[i % 6], .5 - i * .022)));
        }
        oval(x - 26, 50, 26, 5, 0x66ffffff);
      case 'apricot':
        place(x, 66, 1.12, () => still(1, () => _fruitBough(0xff4a2418, 0xff5f9a5a, 0xffffa14f), at: const Rect.fromLTRB(-76, -64, 90, 44)), turn: .03 * sin(phase));
        falling((end / 40).round(), 0xffffd9b8, size: 2.6, sway: 22);
      case 'mulberry':
        glow(x, 72, 110, 0x88ffc3f0);
        c.save();
        c.translate(x, 72 + bob);
        c.scale(1.16 * (.82 + .18 * cos(phase * 2)), 1.16);
        _moth(0xffe88fd0, 0xfffff0fa, 0xff3a1030);
        c.restore();
      case 'terracotta':
        still(1, () {
          place(x - 66 * fit, 104, .8, () => _amphora(0xffb85a3a, 0xff7a3020, 0xfff2d0a8));
          place(x + 66 * fit, 108, .7, () => _amphora(0xffc87a4a, 0xff8a4424, 0xfff2d0a8));
          place(x, 84, 1.24, () => _amphora(0xffd8704a, 0xff8a3a24, 0xffffe0b8));
        });
      case 'marigold':
        for (int i = 0; i < 11; i++) {
          final u = end * (i + .5) / 11 + 14 * (_strewn(i, 2) - .5), h = 26 + 34 * _strewn(i, 5), sway = 3 * sin(phase + i), r = 13 + 9 * _strewn(i, 8);
          line(u, 150, u + sway, 150 - h, 0xff4a6a2a, 2.6);
          place(u + sway, 150 - h, r / 22, () => still(1, () => _blossom(0, 0, 22, 12, 4, 0xffff8a1a, 0xffffd34a, 0xffb84a0a), at: const Rect.fromLTRB(-24, -24, 24, 24)));
        }
        place(x, 64, 1, () => still(2, () => _blossom(0, 0, 50, 16, 5, 0xffff7a12, 0xffffdc5a, 0xffa84008), at: const Rect.fromLTRB(-54, -54, 54, 54)), turn: .05 * sin(phase));
      case 'rosewood':
        place(x, 76, 1.2, () => still(1, () => _redRose(0xffe8556e, 0xffa32a48, 0xff4a7a4a), at: const Rect.fromLTRB(-46, -42, 46, 64)), turn: .05 * sin(phase));
        falling((end / 50).round(), 0xffe8556e, size: 3, sway: 24);
      case 'peach-dusk':
        for (final (i, u, y, s, a, b) in [
          (1, -.2, 52.0, .5, 0xffb06ad0, 0xffffd6b8),
          (2, 0.0, 66.0, 1.16, 0xffff7a5a, 0xffffe0b0),
          (3, .2, 42.0, .42, 0xffffc05a, 0xffd8506a),
        ]) {
          stand(i, x + end * u, y + 4 * sin(phase + i * 2), s, () => _balloon(a, b, 0xff6a3a2a));
        }
      case 'lagoon':
        still(1, () {
          c.save();
          c.translate(x, 122);
          shape(0xfff2d9a0, 'M-92 8C-56-10-20-16 10-14C46-12 74-2 96 8Z');
          shape(0xff2f8a5a, 'M-50-6C-30-22 14-26 40-8C20-12-20-14-50-6Z');
          c.restore();
        });
        place(x - 8, 82, 1.1, () => _palm(18, 0xff4a2c1c, 0xff1f7a4a));
        place(x + 22, 88, .84, () => _palm(-14, 0xff4a2c1c, 0xff2f9a5a));
        c.drawPath(swell(130, phase + 1, 4), pen(_thin(_mix(low, light, .4), .8)));
        c.drawPath(swell(130, phase + 1, 4), pen(0xccffffff, 1.2));
      case 'juniper':
        still(1, () {
          land_(140, 8, 9, near);
          place(x, 98, 1.1, () {
            shape(_mix(near, 0xff000000, .2), 'M-34 42L-30 4C-34-8-28-22-14-24C-4-26 0-34 0-44L6-36L14-46L14-34C22-30 26-22 34-20C32-12 22-10 16-10C16 0 14 8 12 12L16 42H10L4 16L-14 14L-22 42Z');
            twice(() => c.drawPath(_shapeOf('M8-38C16-46 14-58 10-68M13-50C20-52 24-58 26-64M14-46C22-44 28-46 32-50'), pen(_mix(near, light, .5), 2.4)));
          });
        });
        for (int i = 0; i < 9; i++) {
          disc(x + 60 * fit + 11 * (i % 3) + 5 * (i ~/ 3 % 2), 128 - 9.0 * (i ~/ 3), 5, i.isEven ? 0xff5a7ac8 : 0xff7f9ae0);
        }
      case 'moss':
        glow(x, 96, 90, _thin(pale, .6));
        still(1, () {
          place(x, 100, 1.24, () => _stones(0xff5a6456, 0xff8ab04a));
          land_(146, 5, 7, near);
        });
        falling((end / 40).round(), _thin(pale, .9), up: true);
      case 'glacier':
        still(1, () {
          _wash([0xff2f6f9c, 0xff123a5c], from: 96);
          line(0, 96, end, 96, 0xccffffff, 1.2);
          place(x, 88, 1.16, () => _iceberg(0xffffffff, 0xffa8d8f0, 0xff3f86b4));
          for (final (u, s) in [(-.27, .42), (.28, .5)]) {
            place(x + end * u, 92, s, () => _iceberg(0xffffffff, 0xffa8d8f0, 0xff3f86b4));
          }
        });
        for (int i = 0; i < 6; i++) {
          final u = end * _strewn(i, 4), w = 20 + 10 * sin(phase + i);
          line(u - w, 100.0 + i * 5, u + w, 100.0 + i * 5, 0x55ffffff, 1);
        }
      case 'dunes':
        stand(1, x, 92 + bob * .4, 1.12, () => _scorpion(0xff2a1812, 0xffffb45a));
      case 'deep-sea':
        final v = 70 + 5 * sin(phase);
        glow(x - 54, v - 46, 70, 0xccbfffe0);
        stand(1, x, v, 1.16, () => _angler(0xff1a3a5c, 0xff8fd8ff, 0xffeaf6ff));
        disc(x - 54, v - 47, 6, 0xffffffff);
        falling((end / 34).round(), 0x99c8f0ff, up: true, size: 2);
      case 'pearl' || 'black-pearl':
        final black = id == 'black-pearl';
        glow(x, 84, 110, black ? 0x889fb4d8 : 0xaaffffff);
        stand(1, x, 88, 1.16, () => black ? _oyster(0xff3a4058, 0xff141626, 0xff2a2e42, 0xffdfe8ff) : _oyster(0xffffe9e0, 0xffd8b0b8, 0xffffffff, 0xffffffff));
        gleam(x - 6, 88, 20, 0xffffffff, n: 1);
        if (black) falling((end / 40).round(), 0x88b4c4d8, up: true, size: 2);
      case 'porcelain':
        stand(1, x, 82, 1.3, () => _vase(0xffffffff, 0xff2f62b8));
        falling((end / 40).round(), 0xff9fc0ea, size: 2.4, sway: 24);
      case 'mint-milk':
        stand(1, x, 84, 1.14, () => _milk(0xffe4f6f0, 0xffffffff, 0xff3fae84));
      case 'blush':
        for (final (i, u, y, s) in [(1, 0.0, 92.0, 1.2), (2, .19, 104.0, .62)]) {
          stand(i, x + end * u, y + 2 * sin(phase + i), s, () => _swan(0xffffffff, 0xfff6c9d6, 0xffff8a4a));
        }
        c.drawPath(swell(124, phase, 3), pen(0xccffd6e0));
        c.drawPath(swell(134, phase + 2, 3), pen(0xccf7bccb));
      case 'lilac-mist':
        for (int i = 0; i < end / 13; i++) {
          final u = i * 13.0 + 8 * _strewn(i, 3), h = 34 + 46 * _strewn(i, 6);
          _lavender(u, 152, h, 0xff7a9a7a, _mix(0xff9a6fe0, 0xffc9a8ff, _strewn(i, 9)), 6 * sin(phase + i * .5));
        }
      case 'lemon-ice':
        for (final (i, u, turn, a, b) in [(1, -34.0, -.2, 0xffffe35a, 0xfffff4c0), (2, 36.0, .2, 0xffffb84a, 0xffffe9a8)]) {
          stand(i, x + u, 76 + bob * (i.isEven ? 1 : -1), 1.12, () => _popsicle(a, b, 0xffd8a868), turn: turn);
        }
      case 'copper':
        // Four teeth on each loop, which is a whole number of holes too.
        for (final (u, y, r, n, holes, way, a, b) in [
          (-74.0, 104.0, 38.0, 12, 6, -1, 0xffc87a4a, 0xff6a3420),
          (0.0, 66.0, 50.0, 16, 4, 1, 0xffffb884, 0xff8a4a30),
          (74.0, 98.0, 34.0, 10, 5, -1, 0xffe0966a, 0xff7a3e28),
        ]) {
          _gear(x + u, y, r, n, a, b, way * phase / n * 4, holes: holes);
        }
      case 'moonstone':
        glow(x, 70, 120, 0xaadafcff);
        stand(1, x, 72 + bob, 1.3, () => _roundGem(const [0xffffffff, 0xffa8d8ee, 0xff6a8ac0], 0xffffffff));
        gleam(x - 18, 46 + bob, 22, 0xffffffff, n: 1);
      case 'opal':
        glow(x, 74, 120, 0x99f6ccff);
        stand(1, x, 74 + bob, 1.3, () => _roundGem(const [0xff79e5d6, 0xfff6ccff, 0xfffff2b0, 0xffff9fc0, 0xff8fb8ff], 0xfffff6d8));
        for (int i = 0; i < 4; i++) {
          gleam(x + 34 * cos(i * 1.7), 74 + 40 * sin(i * 1.7), 13, 0xffffffff, shift: i * 1.6);
        }
      case 'orchid':
        still(1, () {
          c.drawPath(
            Path()
              ..moveTo(x + 120 * fit, 154)
              ..quadraticBezierTo(x + 96 * fit, 20, x - 90 * fit, 26),
            pen(0xff4a7a4a, 3.4),
          );
          for (final (u, y, s) in [(-86.0, 38.0, .5), (88.0, 66.0, .86), (-46.0, 52.0, .84)]) {
            place(x + u * fit, y, s, () => _orchid(0xfff8a8dc, 0xfffcd0ee, 0xffb0309a));
          }
        });
        place(x + 18, 70, 1.12, () => still(2, () => _orchid(0xfff885cf, 0xffffd6f2, 0xff8a2ad0), at: const Rect.fromLTRB(-50, -50, 50, 50)), turn: .06 * sin(phase));
      case 'sea-glass':
        stand(1, x, 104 + 4 * sin(phase), 1.16, () => _bottle(0xcc4ad0b4, 0xffdffffa, 0xfffff0cf), turn: -.2 + .1 * sin(phase + 1));
        c.drawPath(swell(122, phase + 1, 5), pen(_mix(low, light, .3)));
        c.drawPath(swell(122, phase + 1, 5), pen(0xaaffffff, 1.2));
        c.drawPath(swell(136, phase + 3, 5), pen(near));
      case 'solar':
        glow(x, 74, 150, 0xaaff9849);
        place(x, 74, 1.3, () => _sun(phase / 6, 0xffff8a3a, 0xffffd86a));
        for (int i = 0; i < 3; i++) {
          final r = 96.0 + i * 38, a = phase * (i.isEven ? 1 : -1) + i * 2;
          c.drawOval(Rect.fromCenter(center: Offset(x, 74), width: r * 2, height: r * .7), pen(0x44fff2a3, 1));
          disc(x + cos(a) * r, 74 + sin(a) * r * .35, 5.0 + i * 1.6, const [0xff7fc8ff, 0xffff7f6a, 0xffb9a0ff][i]);
        }
      case 'amethyst':
        still(1, () {
          c.save();
          c.translate(x, 80);
          c.scale(1.24);
          shape(0xff3a3048, 'M-66 10C-70-30-30-60 6-56C44-54 72-22 66 14C60 48 24 58-8 56C-42 54-62 40-66 10Z');
          shape(0xffd8c8ea, 'M-56 10C-60-24-26-50 6-47C38-45 62-18 56 12C52 40 20 49-8 47C-36 46-54 36-56 10Z');
          shape(0xff2a1450, 'M-48 9C-50-18-22-42 5-39C32-37 54-14 48 11C44 32 16 40-7 39C-30 38-46 30-48 9Z');
          c.restore();
          for (int i = 0; i < 16; i++) {
            final a = i * pi / 8 + .2, l = 26 + 16 * _strewn(i, 4);
            c.save();
            c.translate(x + cos(a) * 58, 80 + sin(a) * 46);
            c.rotate(a - pi / 2);
            _crystal(0, 0, 9, l, 5 * (_strewn(i, 2) - .5), 0xff5c3ba7, 0xff9a72ee, 0xfff2ddff);
            c.restore();
          }
        });
        for (int i = 0; i < 6; i++) {
          gleam(x + 38 * cos(i * 1.2), 78 + 26 * sin(i * 1.2), 9, 0xffffffff, shift: i * 1.9);
        }
      case 'deco':
        still(1, () {
          for (int j = 0; j < 3; j++) {
            for (int i = -1; i * 92 < end + 92; i++) {
              _decoFan(i * 92.0 + (j.isOdd ? 46 : 0), 62.0 + j * 46, 1, _mix(0xffe9ba6b, near, .34 - j * .08), _mix(near, low, .5));
            }
          }
          glow(x, 100, 120, 0x77ffe9ae);
          _decoFan(x, 124, 2.1, 0xffffe9ae, _mix(near, 0xff1a1208, .4));
        });
        gleam(x, 28, 18, 0xffffffff, n: 1);
      case 'circuit':
        glow(x, 70, 110, _thin(light, .4));
        place(x, 80 + bob, 1.16, () => _robot(0xffcfe6ea, 0xff2f5a64, (time * 12).floor() == 5 ? 0xff1a3a40 : 0xff4affe0));
      case 'stitch':
        still(1, () {
          for (double u = 8; u < end; u += 16) {
            line(u, 12, u + 8, 12, _thin(pale, .8), 2);
            line(u, 138, u + 8, 138, _thin(pale, .8), 2);
          }
        });
        // Not [still]: its size changes with every frame, and a picture would be kept of each.
        place(x, 74, 1.24 + .03 * sin(phase * 2), () => _patch(0xffff7f9f, 0xfffff2e7));
      case 'orbit':
        place(x, 76, 1.2, () => still(1, () => _ringed(0xff8f8cff, 0xffd8dcff, 0xffe8ecff), at: const Rect.fromLTRB(-66, -42, 66, 42)));
        for (final (i, r, s) in [(0, 92.0, 6.0), (1, 126.0, 9.0)]) {
          final a = phase * (i == 0 ? 2 : 1) + i * 2;
          disc(x + cos(a) * r * fit, 76 + sin(a) * r * .3, s, i == 0 ? 0xffffd6a0 : 0xff7fe0ff);
        }
      case 'diamonds':
        stand(1, x, 78 + bob, 1.24, () => _diamond(0xffc8f0ff, 0xff7fcfff, 0xff3f8fd8));
        for (int i = 0; i < 6; i++) {
          gleam(x + (i - 2.5) * 34, 34 + 70 * _strewn(i, 7), 14, 0xffffffff, shift: i * 1.5);
        }
      case 'pearls':
        for (int j = 0; j < 4; j++) {
          final path = Path()
            ..moveTo(-10, -4.0 - j * 4)
            ..quadraticBezierTo(x, 130.0 - j * 34 + 4 * sin(phase + j), end + 10, -8.0 - j * 4);
          final metric = path.computeMetrics().first, r = 7.4 - j * 1.1, n = (metric.length / (r * 2)).floor();
          for (int i = 0; i <= n; i++) {
            final p = metric.getTangentForOffset(metric.length * i / n)!.position;
            disc(p.dx, p.dy, r, i % 7 == 3 ? 0xffd8c0fa : 0xfffff6fb);
            disc(p.dx + r * .24, p.dy + r * .28, r * .6, 0x33a080c8);
            disc(p.dx - r * .34, p.dy - r * .34, r * .26, 0xffffffff);
          }
        }
        stand(1, x, 98 + 2 * sin(phase), .8, () => _roundGem(const [0xfffffafc, 0xffe0c8fa, 0xffb090e0], 0xffe8c884));
      case 'chain':
        still(1, () {
          for (final (y, turn) in [(-4.0, .16), (154.0, -.16)]) {
            _links(-20, y, (end / 18).ceil() + 3, turn * 960 / end.clamp(400, 1200), 0xffffe08a, 0xffa8682a);
          }
        });
        stand(2, x, 80 + bob * .5, 1.12, () => _padlock(0xffe8ae4a, 0xffa8682a), turn: .05 * sin(phase));
      case 'rosettes':
        for (final (i, u, y, s, a, b) in [(1, -.15, 60.0, .66, 0xffffc05a, 0xffd87a1a), (2, 0.0, 62.0, 1.18, 0xffff75ad, 0xffc03a78), (3, .15, 60.0, .66, 0xff8fb8ff, 0xff4a6ac8)]) {
          stand(i, x + end * u, y, s, () => _rosette(a, b, 0xfffff4d8), turn: .06 * sin(phase + i));
        }
      case 'beats':
        place(x, 76 + bob, 1.2, () => _tape(0xff20ccaf, 0xfff4ffe0, 0xff123a38, phase), turn: -.12);
        for (int i = 0; i < 5; i++) {
          final t = (time + i / 5) % 1, side = i.isEven ? 1 : -1;
          place(x + side * (74 + 40 * t) * fit, 110 - 84 * t, .9, () {
            final color = _thin(pale, sin(t * pi));
            oval(-3, 8, 5, 3.6, color);
            line(1.6, 7, 1.6, -11, color, 1.8);
            shape(color, 'M1-12C4-6 11-6 9 2C8-2 4-3 1-4Z');
          }, turn: .2 * sin(phase + i));
        }
      case 'chevron':
        final shake = .7 * sin(phase * 9);
        still(2, () {
          box(0, 122, end, 30, near);
          line(0, 122, end, 122, light, 1.4);
        });
        for (int i = 0; i * 44 < end + 44; i++) {
          final u = i * 44.0 - 44 + 44 * (time * 24 % 1);
          box(u, 137, 24, 2.4, _thin(pale, .8));
        }
        for (int i = 0; i < 8; i++) {
          final t = (time * 3 + i / 8) % 1, u = x + 70 + 260 * t;
          line(u, 92.0 + i % 4 * 9, u + 34, 92.0 + i % 4 * 9, _thin(pale, .7 * (1 - t)), 1.6);
        }
        stand(1, x, 104 + shake, 1.24, () => _racer(0xffff5a34, 0xff7a1a10, 0xff1a2238));
        glow(x - 78, 110, 40, 0x99fff0b0);
      case 'piano':
        still(1, () {
          c.save();
          c.translate(0, 96);
          for (double u = -4; u < end; u += 26) {
            round(u + .8, -8, 24.4, 66, 3, 0xfff8f8ff);
            round(u + .8, 44, 24.4, 10, 3, 0xffd0d4ea);
          }
          for (int i = 0; i * 26 < end; i++) {
            if (i % 7 != 2 && i % 7 != 6) round(i * 26.0 + 14, -8, 16, 36, 2, 0xff181c30);
          }
          box(0, -14, end, 8, 0xff5b2038);
          c.restore();
        });
        for (int i = 0; i < 7; i++) {
          final t = (time + i / 7) % 1, u = x + (i - 3) * 38 * fit + 8 * sin(phase + i);
          final color = _thin(i.isEven ? pale : 0xffb9c4ff, sin(t * pi));
          place(u, 86 - 76 * t, 1.1, () {
            oval(-4, 10, 6, 4.2, color);
            line(1.6, 9, 1.6, -14, color, 2);
            i.isEven ? shape(color, 'M1-15C4-7 13-7 11 4C9-2 5-3 1-5Z') : line(1.6, -14, 14, -17, color, 4);
            if (i.isOdd) {
              oval(8, 7, 6, 4.2, color);
              line(13.6, 6, 13.6, -17, color, 2);
            }
          });
        }
      case 'braid':
        still(1, () {
          for (int strand = 0; strand < 3; strand++) {
            final color = const [0xff9082ff, 0xffff97cc, 0xffffe3a8][strand];
            for (int half = 0; half < (end / 40).ceil() + 1; half++) {
              final path = Path();
              for (int j = 0; j <= 10; j++) {
                final u = half * 40 + j * 4.0, v = 75 + 24 * sin(u * pi / 60 + strand * 2 * pi / 3);
                j == 0 ? path.moveTo(u, v) : path.lineTo(u, v);
              }
              c.drawPath(path, pen(_mix(color, 0xff000000, .55), 21));
              c.drawPath(path, pen(color, 17));
              c.drawPath(path.shift(const Offset(0, -4)), pen(_mix(color, 0xffffffff, .45), 3));
            }
          }
          for (int i = 0; i < 1 + end / 320; i++) {
            final u = x - 320 + i * 320.0;
            round(u - 12, 40, 24, 70, 8, 0xffd8a04a);
            round(u - 12, 40, 8, 70, 4, 0xffffe3a0);
            disc(u, 75, 6, 0xffe8405a);
          }
        });
        gleam(x, 74, 20, 0xffffffff, n: 1);
      case 'ivy':
        still(1, () {
          for (int vine = 0; vine < (end / 70).ceil(); vine++) {
            final u = vine * 70 + 20 * _strewn(vine, 3), length = 50 + 90 * _strewn(vine, 5);
            for (int i = 0; i * 11 < length; i++) {
              final y = i * 11.0, v = u + 7 * sin(y * .06 + vine);
              line(v, y, u + 7 * sin((y + 11) * .06 + vine), y + 11, 0xff3a5a2a, 2.4);
              _ivyLeaf(v + (i.isEven ? 8 : -8), y + 4, .5 + .22 * _strewn(i + vine * 9, 4), i.isEven ? -.8 : .8, i % 3 == 0 ? 0xff8ae06a : 0xff3fa868, 0xff1f5a3a);
            }
          }
          line(x, 0, x, 44, 0xff14181c, 2);
        });
        glow(x, 76, 100, 0xaaffd98a);
        place(x, 0, 1, () {
          shape(0xff14181c, 'M-18 54L0 40L18 54V58H-18ZM-18 96H18V101H-18Z');
          box(-14, 58, 28, 38, 0xffffdf9a);
          for (final u in [-15.0, -1.0, 13.0]) {
            box(u, 56, 2, 42, 0xff14181c);
          }
          shape(0xffff9a3a, 'M0 66C8 76 7 90 0 92C-7 90-8 76 0 66Z');
        });
      case 'lotus':
        glow(x, 88, 110, 0x99fee2fa);
        for (final (i, u, y, s) in [(1, -.19, 116.0, .5), (2, .2, 112.0, .56), (3, 0.0, 88.0, 1.16)]) {
          stand(i, x + end * u, y + 2 * sin(phase + i), s, () => _lotus(0xffe89afc, 0xffffd6fa, 0xffffe08a));
        }
      case 'frostleaf':
        glow(x, 70, 110, 0x88a5ffee);
        for (final (u, s, side) in [(-52.0, .9, 1.0), (56.0, .8, -1.0), (0.0, 1.5, 1.0)]) {
          c.save();
          c.translate(x + u, 80 + (s < 1 ? 26 : 4));
          c.scale(side, 1);
          _fiddlehead(0, 0, s, s < 1 ? 0xff3f8aa8 : 0xff51b8d5, 0xffc8fff4);
          c.restore();
        }
      case 'sunburst':
        for (final (i, u, y, s) in [(1, -.21, 98.0, .5), (2, -.11, 84.0, .7), (3, .13, 86.0, .66), (4, .24, 104.0, .46), (5, 0.0, 64.0, 1.16)]) {
          place(x + end * u, y, s, () => still(i, () => _sunflower(0xffffc02a, 0xff5a2c12, 0xff4a7a34), at: const Rect.fromLTRB(-50, -50, 50, 84)), turn: .05 * sin(phase + i));
        }
      case 'glowedge-purple':
        glow(x, 72, 130, 0xaab57bff);
        stand(1, x, 76, 1.24, () => _crystalBall(0xff4a1a90, 0xffb57bff, 0xff5a3a1a));
        for (int i = 0; i < 7; i++) {
          final a = phase + i * .9, r = 24 * (.4 + .6 * _strewn(i, 3));
          c.drawPath(spark(x + cos(a) * r, 70 + sin(a * (i.isEven ? 1 : -1)) * r * .8, 5, waist: .2), pen(0xfff6ecff));
        }
      case 'glowedge-blue':
        for (final (i, r, s, way) in [(0, 58.0, .8, 1), (1, 58.0, .8, 1)]) {
          final a = way * phase + i * pi, u = x + cos(a) * r * 1.5, y = 76 + sin(a) * r * .42;
          glow(u, y, 60, 0x885aa8ff);
          place(u, y, s, () => still(i + 1, () => _koi(0xffddeeff, 0xff5aa8ff), at: const Rect.fromLTRB(-56, -30, 74, 30)), turn: a - pi / 2);
        }
      case 'glowedge-pink':
        for (final (width, alpha) in [(16.0, .14), (8.0, .3), (3.0, 1.0)]) {
          c.save();
          c.translate(x, 66);
          c.scale(1.4 + .04 * sin(phase * 2));
          shape(_thin(width < 4 ? 0xffffe0f3 : 0xffff3fae, alpha), 'M0 30C-38 4-34-28-14-28C-4-28 0-18 0-12C0-18 4-28 14-28C34-28 38 4 0 30Z', width);
          shape(_thin(width < 4 ? 0xffc8f6ff : 0xff3fc8ff, alpha), 'M-52 22L52-20M52-20L40-22M52-20L44-10M-52 22L-46 10M-52 22L-40 24', width * .8);
          c.restore();
        }
      case 'glowedge-gold':
        glow(x, 68, 130, 0xaaffe08a);
        stand(1, x, 72 + bob, 1.1, () => _starShape(0xffffe9a8, 0xfff0a82a, 52), turn: .08 * sin(phase));
        for (int i = 0; i < 6; i++) {
          c.drawPath(spark(x + 96 * cos(i * 1.05) * fit, 70 + 50 * sin(i * 1.05) + bob, 7 + 3 * sin(phase + i), points: 5, waist: .46), pen(0xfffff3d2));
        }
      case 'glowedge-green':
        glow(x, 86, 120, 0x995cf0a0);
        stand(1, x, 92, 1.16, () => _jar(0xffddffec, 0xffb08a5a));
        for (int i = 0; i < 14; i++) {
          final inside = i < 8, a = phase * (1 + i % 2) + i * 1.9;
          final u = x + (inside ? 18 : 90 * fit) * cos(a), y = inside ? 98 + 22 * sin(a * (i.isEven ? 1 : -1) + i) : 60 + 44 * sin(a + i);
          final on = .4 + .6 * pow(.5 + .5 * sin(phase * 2 + i * 2.3), 2);
          glow(u, y, 13, _thin(0xffc8ff6a, .8 * on));
          disc(u, y, 2, _thin(0xffffffd0, on));
        }
      case 'darkedge':
        _darkFlames(x, 0xff0c0a10, 0xffede8de);
        stand(1, x, 78 + bob, 1.14, () => _mask(0xfff4efe4, 0xff14101a, 0xffc8263a));
      case 'darkedge-red':
        _darkFlames(x, 0xff14040a, 0xffff3030);
        stand(1, x, 74 + bob, 1.4, () => _katana(0xff2a0a12, 0xffff6a5a, 0xff14060a, 0xffff3030));
      case 'darkedge-purple':
        _darkFlames(x, 0xff10041c, 0xffa54cff);
        stand(1, x, 74, 1.2, () => _allSeeing(0xffa54cff, 0xff10041c, 0xfff0dcff));
      case 'darkedge-blue':
        _darkFlames(x, 0xff040a1c, 0xff3d8cff);
        stand(1, x, 80, 1.24, () => _wolfHead(0xff0e1a38, 0xff24406e, 0xff8fd0ff));
        for (final u in [-20.0, 20.0]) {
          glow(x + u, 76, 14, _thin(0xff6fc0ff, .5 + .4 * sin(phase * 2)));
        }
      case 'voidedge':
        glow(x, 74, 150, 0xaa8a2be2);
        for (int i = 0; i < 6; i++) {
          c.save();
          c.translate(x, 74);
          c.rotate(-.3);
          c.scale(1, .42);
          arc(0, 0, 50.0 + i * 9, phase * (1 + i % 2) + i * 1.3, 3.6, _thin(i.isEven ? 0xffd9a6ff : 0xff8a2be2, .95 - i * .12), 5 - i * .6);
          c.restore();
        }
        disc(x, 74, 36, 0xff08020f);
        disc(x, 74, 36, 0xfffbf2ff, 1.8);
        for (int i = 0; i < 12; i++) {
          final t = (time * 2 + i / 12) % 1, a = i * 2.4 + t * 3, r = 36 + 100 * (1 - t);
          disc(x + cos(a) * r, 74 + sin(a) * r * .6, 2.4 * t, _thin(0xfff0dcff, t));
        }
      case 'blazeedge':
        glow(x, 86, 130, 0xaaff6a1a);
        for (final (k, color) in [(1.0, 0xffd7193a), (.8, 0xffff6a1a), (.58, 0xffffc93a)]) {
          final path = Path();
          for (int i = 0; i <= 40; i++) {
            final a = i * pi / 20, lick = i.isEven ? 1.0 : .46;
            final r = 40 + 26 * k * lick * (.75 + .25 * sin(phase * 3 + i * 1.9)) + 26 * k * max(0, cos(a - .5));
            final p = Offset(x + cos(a - .1 * lick) * r, 86 + sin(a - .1 * lick) * r);
            i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
          }
          c.drawPath(path..close(), pen(color));
        }
        place(x, 86, 1.06, () => _tyre(0xffffb35a, phase * 2));
        falling((end / 26).round(), 0xffffc93a, up: true, speed: 2);
      case 'crackleedge':
        still(1, () {
          c.save();
          c.translate(x, 0);
          shape(0xff232a44, 'M-34 118H34L46 146H-46Z');
          shape(0xff4a5688, 'M-24 108H24L30 118H-30Z');
          c.restore();
        });
        glow(x, 64, 110, 0x884a5cff);
        disc(x, 64, 50, 0x33b9c8ff);
        c.save();
        c.translate(x, 64);
        _plasma(49, 0xff6f7fff, 0xffffffff);
        c.restore();
        disc(x, 64, 50, 0xffb9c8ff, 1.8);
        arc(x, 64, 42, 3.5, .8, 0x99ffffff, 4);
      case 'tideedge':
        for (final (u, k) in [(-1, 1.0), (1, .9)]) {
          c.save();
          c.translate(x + u * 58, 140);
          c.scale(u * k * 1.1, k * 1.1);
          shape(0xff1c6fd1, 'M60 14C40 10 8-4 0-34C-8-62 20-84 44-74C26-72 20-56 30-46C40-36 44-10 60 14Z');
          shape(0xff3fd0e0, 'M40 10C20-2 8-18 8-38C8-58 24-72 44-74C26-72 20-56 30-46C34-30 34-10 40 10Z');
          shape(0xffefffff, 'M44-74C20-84-8-62 0-34C2-54 16-72 44-74Z');
          c.restore();
        }
        stand(1, x, 74 + bob, 1.16, () => _trident(0xffd8fbff, 0xff2f86d8));
        for (int i = 0; i < 10; i++) {
          final t = (time + i / 10) % 1;
          disc(x + 60 * sin(i * 2.2), 130 - 110 * t, 1 + 2.4 * _strewn(i, 3), _thin(0xffefffff, sin(t * pi)), 1);
        }
      case 'inkedge':
        still(1, () {
          c.save();
          c.translate(x, 76);
          for (int i = 0; i < 26; i++) {
            final r = 50 + 9 * _strewn(i, 4) - i * .1;
            arc(0, 0, r, -1.1 + .1 * _strewn(i, 6), 5.4 - .9 * _strewn(i, 7), _thin(0xff16101e, .5), 1 + 2.6 * _strewn(i, 9));
          }
          c.restore();
          for (int i = 0; i < 18; i++) {
            disc(x + 74 + 60 * _strewn(i, 3), 20 + 60 * _strewn(i, 5), .6 + 3 * pow(_strewn(i, 8), 3), 0xff16101e);
          }
          disc(x + 106 * fit, 112, 13, 0xffd8343a);
        });
        stand(2, x + 44, 36 + bob, 1, () => _brush(0xff16101e, 0xff8a5a34, 0xffc9a35a), turn: .7);
    }
  }

  /// A black sun with a ring of light round it.
  void _blackSun(double x, double y, double r) {
    glow(x, y, r * 3, _thin(0xffff9fe0, .7));
    for (int i = 0; i < 24; i++) {
      final a = i * pi / 12 + phase / 12, l = r * (1.5 + .5 * sin(phase * 2 + i * 2.6));
      line(x + cos(a) * r, y + sin(a) * r, x + cos(a) * l, y + sin(a) * l, _thin(0xffffd6f4, .4), 1.6);
    }
    disc(x, y, r + 3, 0xfffff0fa);
    disc(x, y, r, 0xff0c0616);
  }

  /// Black fire behind what stands at [x], its edge in [light].
  void _darkFlames(double x, int color, int light) {
    glow(x, 90, 150, _thin(light, .5));
    for (final (k, ink) in [(1.0, light), (.9, color)]) {
      final path = Path()..moveTo(x - 96 * k, 160);
      for (int i = 0; i < 9; i++) {
        final u = x + (-96 + i * 21.4) * k, middle = 1 - ((i - 4) / 5).abs();
        final h = (44 + 88 * middle) * k * (.86 + .14 * sin(phase * (2 + i % 2) + i * 1.7)), lean = 12 * sin(phase + i * 1.3);
        path
          ..quadraticBezierTo(u - 4, 150 - h * .4, u + 8 + lean, 156 - h)
          ..quadraticBezierTo(u + 12, 150 - h * .46, u + 21.4 * k, 150 - h * .22);
      }
      c.drawPath(
        path
          ..lineTo(x + 100 * k, 160)
          ..close(),
        pen(ink),
      );
    }
  }
}
