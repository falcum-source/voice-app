// The iPhone's and Android's home-screen icons, one for each accent colour and seasonal theme (lib/ui/app_logo.dart,
// homeIcons).
// They're drawn by the same code as the logo in the app. After changing the logo or a colour, make them again with
//   MAKE_APP_ICONS=1 flutter test test/app_icons_test.dart
// then take the alpha channel out (App Store icons have none), e.g. with Pillow: Image.open(p).convert("RGB").save(p).
// Android's (ic_launcher_*.png under android/app/src/main/res) are kept as WebP: save each as .webp (quality=90) and
// delete the .png.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:destinova/ui/app_logo.dart';
import 'package:destinova/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _catalog = 'ios/Runner/Assets.xcassets';
const _res = 'android/app/src/main/res';

Color _ink(Color colour) => colour.computeLuminance() > .35 ? Color.lerp(Colors.black, colour, .14)! : Colors.white;

void main() {
  final alternates = [
    for (final icon in homeIcons.skip(1)) 'AppIcon-${icon.$1}',
    for (final icon in homeIcons) 'AppIcon-${icon.$1}-Frosted',
  ];

  test('the first icon is the app\'s own (lime)', () {
    expect(homeIcons.first.$2, defaultAccent);
    expect(nearestAppIcon(defaultAccent), homeIcons.first.$1);
  });

  test('frosted has its own icons, lime included', () {
    expect(iosAppIconName(defaultAccent, frosted: false), isNull);
    expect(iosAppIconName(defaultAccent, frosted: true), 'AppIcon-Lime-Frosted');
    expect(iosAppIconName(const Color(0xFF8AA8FF), frosted: false), 'AppIcon-Blue');
  });

  test('a colour gets the nearest icon', () {
    for (final (name, colour) in homeIcons) {
      expect(nearestAppIcon(colour), name);
    }
    expect(nearestAppIcon(const Color(0xFF2050FF)), 'Blue');
    expect(nearestAppIcon(const Color(0xFF00C853)), anyOf('Mint', 'Lime'));
  });

  test('every icon is in the app and named in the Xcode project', () async {
    if (Platform.environment['MAKE_APP_ICONS'] == '1') {
      for (final (_, colour) in homeIcons) {
        for (final frosted in [false, true]) {
          final file = iosAppIconName(colour, frosted: frosted);
          if (file == null) continue; // the app's own icon
          final look = frosted ? LogoLook.frosted : LogoLook.solid;
          final image = await appLogoImage(1024, accent: colour, ink: _ink(colour), corner: 0, look: look, opaque: true);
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

  test('every Android icon is in the app, with one launcher entry shown', () async {
    // 'ic_launcher_blue_frosted' for BlueFrosted; solid lime is the app's own ic_launcher.
    String resource(String colour, bool frosted) =>
        colour == homeIcons.first.$1 && !frosted ? 'ic_launcher' : 'ic_launcher_${colour.toLowerCase()}${frosted ? '_frosted' : ''}';
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final aliases = {
      for (final m in RegExp(r'<activity-alias\b[\s\S]*?</activity-alias>').allMatches(manifest))
        RegExp(r'android:name="\.Icon(\w+)"').firstMatch(m[0]!)![1]!: m[0]!,
    };
    expect(aliases.keys, unorderedEquals([
      for (final (_, colour) in homeIcons)
        for (final frosted in [false, true]) androidAppIconName(colour, frosted: frosted),
    ]));
    for (final (name, colour) in homeIcons) {
      for (final frosted in [false, true]) {
        final icon = resource(name, frosted);
        final alias = aliases[androidAppIconName(colour, frosted: frosted)]!;
        expect(alias, contains('android:icon="@mipmap/$icon"'));
        expect(alias, contains('android:targetActivity=".MainActivity"'));
        expect(alias, contains('android.intent.category.LAUNCHER'));
        // Only the app's own icon is shown until the app switches it.
        expect(alias, contains('android:enabled="${icon == 'ic_launcher'}"'));
        if (icon == 'ic_launcher') continue;
        if (Platform.environment['MAKE_APP_ICONS'] == '1') {
          final look = frosted ? LogoLook.frosted : LogoLook.solid;
          Future<void> save(String path, Future<ui.Image> drawing) async {
            final png = await (await drawing).toByteData(format: ui.ImageByteFormat.png);
            File(path)
              ..createSync(recursive: true)
              ..writeAsBytesSync(png!.buffer.asUint8List());
          }

          // Android 8 and newer: 108 dp, of which the phone shows about the middle 72 in its own shape.
          await save(
            '$_res/drawable-xxxhdpi/${icon}_layer.png',
            appLogoImage(432, accent: colour, ink: _ink(colour), corner: 0, look: look, opaque: true, mark: .68),
          );
          // Android 7.
          await save(
            '$_res/mipmap-xxxhdpi/$icon.png',
            appLogoImage(192, accent: colour, ink: _ink(colour), look: look, opaque: true),
          );
          File('$_res/mipmap-anydpi-v26/$icon.xml').writeAsStringSync('''
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@drawable/${icon}_layer"/>
  <foreground android:drawable="@android:color/transparent"/>
</adaptive-icon>
''');
          continue;
        }
        expect(File('$_res/drawable-xxxhdpi/${icon}_layer.webp').existsSync(), isTrue, reason: icon);
        expect(File('$_res/mipmap-xxxhdpi/$icon.webp').existsSync(), isTrue, reason: icon);
        expect(File('$_res/mipmap-anydpi-v26/$icon.xml').existsSync(), isTrue, reason: icon);
      }
    }
    // The aliases are the launcher entries, so MainActivity isn't one as well (two icons).
    final main = RegExp(r'<activity\s[\s\S]*?</activity>').firstMatch(manifest)![0]!;
    expect(main, isNot(contains('android.intent.category.LAUNCHER')));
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
