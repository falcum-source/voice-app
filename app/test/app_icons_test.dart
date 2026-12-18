// The iPhone's home-screen icons, one for each accent colour and seasonal theme (lib/ui/app_logo.dart, iosAppIcons).
// They're drawn by the same code as the logo in the app. After changing the logo or a colour, make them again with
//   MAKE_APP_ICONS=1 flutter test test/app_icons_test.dart
// then take the alpha channel out (App Store icons have none), e.g. with Pillow: Image.open(p).convert("RGB").save(p).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:destinova/ui/app_logo.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _catalog = 'ios/Runner/Assets.xcassets';

void main() {
  final alternates = [
    for (final icon in iosAppIcons.skip(1)) 'AppIcon-${icon.$1}',
    for (final icon in iosAppIcons) 'AppIcon-${icon.$1}-Frosted',
  ];

  test('the first icon is the app\'s own (lime)', () {
    expect(iosAppIcons.first.$2, defaultAccent);
    expect(nearestAppIcon(defaultAccent), iosAppIcons.first.$1);
  });

  test('frosted has its own icons, lime included', () {
    expect(iosAppIconName(defaultAccent, frosted: false), isNull);
    expect(iosAppIconName(defaultAccent, frosted: true), 'AppIcon-Lime-Frosted');
    expect(iosAppIconName(const Color(0xFF8AA8FF), frosted: false), 'AppIcon-Blue');
  });

  test('a colour gets the nearest icon', () {
    for (final (name, colour) in iosAppIcons) {
      expect(nearestAppIcon(colour), name);
    }
    expect(nearestAppIcon(const Color(0xFF2050FF)), 'Blue');
    expect(nearestAppIcon(const Color(0xFF00C853)), anyOf('Mint', 'Lime'));
  });

  test('every icon is in the app and named in the Xcode project', () async {
    if (Platform.environment['MAKE_APP_ICONS'] == '1') {
      for (final (_, colour) in iosAppIcons) {
        for (final frosted in [false, true]) {
          final file = iosAppIconName(colour, frosted: frosted);
          if (file == null) continue; // the app's own icon
          final ink = colour.computeLuminance() > .35 ? Color.lerp(Colors.black, colour, .14)! : Colors.white;
          final look = frosted ? LogoLook.frosted : LogoLook.solid;
          final image = await appLogoImage(1024, accent: colour, ink: ink, corner: 0, look: look, opaque: true);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          final folder = Directory('$_catalog/$file.appiconset')..createSync(recursive: true);
          File('${folder.path}/icon.png').writeAsBytesSync(png!.buffer.asUint8List());
          File('${folder.path}/Contents.json').writeAsStringSync('${const JsonEncoder.withIndent('  ').convert({
            'images': [
              {'filename': 'icon.png', 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'},
            ],
            'info': {'author': 'xcode', 'version': 1},
          })}\n');
        }
      }
    }
    final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    final listed = RegExp(r'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "([^"]*)"').allMatches(project).toList();
    expect(listed, hasLength(3)); // Debug, Release, Profile
    for (final match in listed) {
      expect(match.group(1)!.split(' '), alternates);
    }
    for (final name in alternates) {
      final folder = Directory('$_catalog/$name.appiconset');
      final catalog = jsonDecode(File('${folder.path}/Contents.json').readAsStringSync());
      expect(catalog['images'], contains(allOf(
        containsPair('platform', 'ios'),
        containsPair('size', '1024x1024'),
        containsPair('filename', 'icon.png'),
      )), reason: name);
      expect(File('${folder.path}/icon.png').existsSync(), isTrue, reason: name);
    }
  });

  test('an .ico file lists its pictures', () {
    final ico = icoFile([
      (size: 16, png: Uint8List.fromList([1, 2, 3])),
      (size: 256, png: Uint8List.fromList([4, 5])),
    ]);
    final data = ByteData.sublistView(ico);
    expect(data.getUint16(2, Endian.little), 1);
    expect(data.getUint16(4, Endian.little), 2);
    expect(data.getUint8(6), 16);
    expect(data.getUint8(22), 0); // 256 is written as 0
    expect(data.getUint32(6 + 12, Endian.little), 38);
    expect(data.getUint32(22 + 12, Endian.little), 41);
    expect(ico.sublist(38), [1, 2, 3, 4, 5]);
  });
}
