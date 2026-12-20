import 'package:destinova/activity.dart';
import 'package:destinova/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('games are found by name or by a game store folder, and helpers are left out', () {
    expect(gameName(r'C:\Riot Games\VALORANT\live\ShooterGame\Binaries\Win64\VALORANT-Win64-Shipping.exe', 'VALORANT'),
        'VALORANT');
    expect(gameName(r'D:\SteamLibrary\steamapps\common\Baldurs Gate 3\bin\bg3.exe', "Baldur's Gate 3"),
        "Baldur's Gate 3");
    expect(gameName(r'D:\SteamLibrary\steamapps\common\星の旅\play.exe', '個人情報'), '星の旅');
    expect(gameName(r'D:\SteamLibrary\steamapps\common\星の旅\play.exe', '星の旅！'), '星の旅！');
    expect(gameName(r'C:\Program Files (x86)\Steam\steamapps\common\Hollow Knight\hollow_knight.exe', 'UnityWndClass'),
        'Hollow Knight');
    expect(gameName(r'C:\XboxGames\Forza Horizon 5\Content\ForzaHorizon5.exe', 'Forza Horizon 5'), 'Forza Horizon 5');
    expect(gameName(r'C:\Program Files\Java\bin\javaw.exe', 'Minecraft 1.21.4'), 'Minecraft');
    expect(gameName(r'C:\Program Files (x86)\Steam\steam.exe', 'Steam'), isNull);
    expect(gameName(r'C:\Program Files (x86)\Steam\steamapps\common\SteamVR\bin\vrmonitor.exe', 'SteamVR'), isNull);
    expect(gameName(r'C:\Program Files\Epic Games\Launcher\Portal\Binaries\Win64\EpicGamesLauncher.exe', 'Epic'), isNull);
    expect(gameName(r'C:\Riot Games\Riot Client\RiotClientServices.exe', 'Riot Client'), isNull);
    expect(gameName(r'C:\Program Files\Google\Chrome\Application\chrome.exe', 'YouTube'), isNull);
    expect(gameName(r'D:\SteamLibrary\steamapps\common\Some Game\UnityCrashHandler64.exe', ''), isNull);
  });

  test('a game Windows knows of is found wherever it is installed, by a good name', () {
    expect(gameName(r'C:\Games\Critical Ops\Critical Ops.exe', 'Critical Ops'), isNull);
    expect(gameName(r'C:\Games\Critical Ops\Critical Ops.exe', 'Critical Ops', windowsSaysGame: true), 'Critical Ops');
    expect(gameName(r'D:\Stuff\MyGame\MyGame-Win64-Shipping.exe', 'UnityWndClass', windowsSaysGame: true), 'My Game');
    expect(gameName(r'D:\Games\ZZZ\ZenlessZoneZero.exe', 'ZenlessZoneZero'), 'Zenless Zone Zero');
    expect(gameName(r'D:\Stuff\HollowKnight.exe', 'HollowKnight', windowsSaysGame: true), 'Hollow Knight');
    expect(gameName(r'D:\Stuff\x\game.exe', 'Window', windowsSaysGame: true, ownName: 'Cool Game'), 'Cool Game');
    expect(gameName(r'C:\Program Files\Google\Chrome\Application\chrome.exe', 'YouTube', windowsSaysGame: true),
        isNull);
    expect(gameName(r'C:\Games\Thing\Launcher.exe', 'Thing', windowsSaysGame: true), isNull);
  });

  test('a phone game in Google Play Games is named by its window, whatever game it is', () {
    const emulator = r'C:\Program Files\Google\Play Games\current\emulator\crosvm.exe';
    expect(isEmulator(emulator), true);
    expect(gameName(emulator, 'Critical Ops'), 'Critical Ops');
    expect(gameName(emulator, 'Critical Ops: Multiplayer FPS - FarthestMoonlight133'), 'Critical Ops: Multiplayer FPS');
    expect(gameName(emulator, 'Clash Royale'), 'Clash Royale');
    expect(gameName(emulator, ''), isNull);
    expect(gameName(emulator, 'Google Play Games'), isNull);
    expect(isEmulator(r'D:\Tools\crosvm.exe'), false);
  });

  test('added apps are saved and found again by their file name', () {
    const apps = [ActivityApp(r'C:\Users\me\AppData\Roaming\Spotify\Spotify.exe', 'Vibing')];
    final back = ActivityApp.listFrom(ActivityApp.listToJson(apps));
    expect(back.single.label, 'Vibing');
    expect(back.single.exe, 'spotify.exe');
    expect(ActivityApp.listFrom('not json'), isEmpty);
    expect(exeOf(r'C:\Program Files\App\App.EXE'), 'app.exe');
  });

  test('names written without spaces get them back', () {
    expect(spacedName('ZenlessZoneZero'), 'Zenless Zone Zero');
    expect(spacedName('VALORANT'), 'VALORANT');
    expect(spacedName('iRacing'), 'iRacing');
    expect(spacedName('Hollow Knight'), 'Hollow Knight');
    expect(spacedName('Payday2'), 'Payday2');
  });

  test('a game back within a few minutes counts on from its start; later, or another one, starts over', () {
    final recent = RecentActivities();
    final start = DateTime(2026, 12, 11, 20);
    DateTime at(int minutes) => start.add(Duration(minutes: minutes));
    expect(recent.sinceFor('Hollow Knight', 'playing', start), start);
    recent.ended(Activity('Hollow Knight', start), at(25));
    expect(recent.sinceFor('Celeste', 'playing', at(26)), at(26));
    expect(recent.sinceFor('Hollow Knight', 'using', at(26)), at(26));
    expect(recent.sinceFor('Hollow Knight', 'playing', at(27)), start);
    // Stopped for longer: a new session.
    recent.ended(Activity('Hollow Knight', start), at(40));
    expect(recent.sinceFor('Hollow Knight', 'playing', at(46)), at(46));
    // Signed out in between: nothing is kept for the next account.
    recent.ended(Activity('Hollow Knight', start), at(50));
    recent.clear();
    expect(recent.sinceFor('Hollow Knight', 'playing', at(51)), at(51));
  });

  test('streaming now: where it is only when the server says, and a room you can’t join can’t be watched', () {
    final room = User.fromJson({
      'id': 'u1',
      'username': 'ana#0001',
      'streaming': {'since': 1765400000000, 'server': 's1', 'serverName': 'Squad', 'room': 'r1', 'roomName': 'General'},
    }).streaming!;
    expect(room.since, DateTime.fromMillisecondsSinceEpoch(1765400000000));
    expect((room.serverName, room.roomName, room.canWatch), ('Squad', 'General', true));
    expect(Streaming.fromJson({...room.toJson(), 'canJoin': false})!.canWatch, false);
    expect(Streaming.fromJson({'since': 1765400000000, 'call': 'c1'})!.canWatch, true);
    // Someone who can't get into the call isn't told; an older server says nothing either.
    expect(User.fromJson({'id': 'u1', 'username': 'ana#0001'}).streaming, isNull);
  });

  test('live on Twitch or YouTube: read with its link, and only links to those sites are taken', () {
    final live = User.fromJson({
      'id': 'u1',
      'username': 'ana#0001',
      'live': [
        {'on': 'twitch', 'channel': 'ana', 'url': 'https://www.twitch.tv/ana', 'title': 'Ranked', 'game': 'Critical Ops', 'since': 1765400000000},
        {'on': 'youtube', 'channel': '@ana', 'url': 'https://www.youtube.com/watch?v=abcdefghijk'},
        {'on': 'twitch', 'channel': 'ana', 'url': 'https://evil.example/ana'},
        {'on': 'kick', 'channel': 'ana', 'url': 'https://www.twitch.tv/ana'},
      ],
    }).live;
    expect([for (final l in live) (l.site, l.url, l.title)], [
      ('Twitch', 'https://www.twitch.tv/ana', 'Ranked'),
      ('YouTube', 'https://www.youtube.com/watch?v=abcdefghijk', null),
    ]);
    expect(live.first.since, DateTime.fromMillisecondsSinceEpoch(1765400000000));
    expect((live.first.game, live.last.game), ('Critical Ops', null));
    expect(User.fromJson({'id': 'u1', 'username': 'ana#0001'}).live, isEmpty);
  });

  test('linked channels on a profile card: only Twitch and YouTube links, named as people know them', () {
    final channels = LinkedChannel.listFrom([
      {'on': 'twitch', 'channel': 'ana', 'url': 'https://www.twitch.tv/ana'},
      {'on': 'youtube', 'channel': '@ana', 'url': 'https://www.youtube.com/@ana'},
      {'on': 'youtube', 'channel': 'c/AnaPlays', 'url': 'https://www.youtube.com/c/AnaPlays'},
      {'on': 'youtube', 'channel': 'channel/UCoMdktPbSTixAyNGwb-UYkQ', 'url': 'https://www.youtube.com/channel/UCoMdktPbSTixAyNGwb-UYkQ'},
      {'on': 'twitch', 'channel': 'ana', 'url': 'https://www.youtube.com/@ana'},
      {'on': 'youtube', 'channel': '@ana', 'url': 'http://www.youtube.com/@ana'},
      {'on': 'twitch', 'channel': 'ana', 'url': 'https://evil.example/ana'},
    ]);
    expect([for (final c in channels) (c.site, c.name)], [('Twitch', 'ana'), ('YouTube', '@ana'), ('YouTube', 'AnaPlays'), ('YouTube', '')]);
    expect(LinkedChannel.listFrom(null), isEmpty);
    // Your own, for Settings: shown on your card unless you turned that off.
    final mine = MyChannels.fromJson({'channels': {'twitch': 'ana', 'youtube': null}, 'show': false, 'live': []});
    expect((mine.twitch, mine.youtube, mine.show), ('ana', null, false));
    expect(MyChannels.fromJson({'channels': {'twitch': 'ana'}}).show, true);
  });
}
