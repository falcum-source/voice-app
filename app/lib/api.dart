// Talks to the Destinova server: accounts, groups, friends, rooms and voice passes.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class User {
  User(this.id, this.username, {this.email});
  final String id;
  final String username;
  final String? email;
  factory User.fromJson(Map<String, dynamic> json) =>
      User(json['id'] as String, json['username'] as String, email: json['email'] as String?);
}

class GroupSummary {
  GroupSummary(this.id, this.name, this.isOwner);
  final String id;
  final String name;
  final bool isOwner;
  factory GroupSummary.fromJson(Map<String, dynamic> json) =>
      GroupSummary(json['id'] as String, json['name'] as String, json['isOwner'] == true);
}

class VoiceRoom {
  VoiceRoom(this.id, this.name, this.inVoice);
  final String id;
  final String name;
  final List<User> inVoice;
  factory VoiceRoom.fromJson(Map<String, dynamic> json) => VoiceRoom(json['id'] as String, json['name'] as String, [
    for (final u in (json['inVoice'] as List? ?? [])) User.fromJson(u as Map<String, dynamic>),
  ]);
}

class Group {
  Group({
    required this.id,
    required this.name,
    required this.isOwner,
    required this.inviteCode,
    required this.rooms,
    required this.members,
  });
  final String id;
  final String name;
  final bool isOwner;
  final String inviteCode;
  final List<VoiceRoom> rooms;
  final List<User> members;
  factory Group.fromJson(Map<String, dynamic> json) => Group(
    id: json['id'] as String,
    name: json['name'] as String,
    isOwner: json['isOwner'] == true,
    inviteCode: json['inviteCode'] as String,
    rooms: [for (final r in json['rooms'] as List) VoiceRoom.fromJson(r as Map<String, dynamic>)],
    members: [for (final m in json['members'] as List) User.fromJson(m as Map<String, dynamic>)],
  );
}

/// Your friends, the requests people sent you, and the ones you sent that are still waiting.
class Friends {
  Friends(this.friends, this.incoming, this.outgoing);
  Friends.empty() : this([], [], []);
  final List<User> friends;
  final List<User> incoming;
  final List<User> outgoing;
  factory Friends.fromJson(Map<String, dynamic> json) {
    List<User> users(String key) => [for (final u in json[key] as List? ?? []) User.fromJson(u as Map<String, dynamic>)];
    return Friends(users('friends'), users('incoming'), users('outgoing'));
  }
  bool has(String id) => friends.any((u) => u.id == id);
  bool asked(String id) => outgoing.any((u) => u.id == id);
}

class VoicePass {
  VoicePass(this.url, this.token, this.roomName);
  final String url;
  final String token;
  final String roomName;
}

class Api {
  Api(this.baseUrl, {this.token, this.device = ''});

  /// Identifies this install, so the server can clear a call a closed app left behind on this device only.
  final String device;

  /// The server address. In the browser version it's the site the page came from.
  String baseUrl;
  String? token;

  /// Called when the server says the sign-in is no longer valid.
  VoidCallback? onSignedOut;

  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, dynamic>? body]) async {
    final uri = Uri.parse(baseUrl.replaceAll(RegExp(r'/$'), '') + path);
    final request = http.Request(method, uri)
      ..headers['content-type'] = 'application/json'
      ..headers.addAll({if (token != null) 'authorization': 'Bearer $token'});
    if (body != null) request.body = jsonEncode(body);
    late http.Response response;
    try {
      response = await http.Response.fromStream(await request.send().timeout(const Duration(seconds: 15)));
    } catch (_) {
      throw ApiException(0, 'Can’t reach the server. Check your connection.');
    }
    Map<String, dynamic> json = {};
    try {
      json = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {}
    if (response.statusCode >= 400) {
      if (response.statusCode == 401 && token != null && path != '/api/me' && method != 'DELETE') onSignedOut?.call();
      throw ApiException(response.statusCode, json['error'] as String? ?? 'Something went wrong (${response.statusCode}).');
    }
    return json;
  }

  /// Starts a sign-up. Returns the account straight away when the server has no email set up; otherwise null,
  /// and the emailed code goes to [verifySignUp].
  Future<(String, User)?> signUp(String email, String username, String password) async {
    final json = await _send('POST', '/api/signup', {'email': email, 'username': username, 'password': password});
    if (json['verify'] == true) return null;
    return _session(json);
  }

  Future<(String, User)> verifySignUp(String email, String code) async =>
      _session(await _send('POST', '/api/signup/verify', {'email': email, 'code': code}));

  Future<void> forgotPassword(String email) => _send('POST', '/api/password/forgot', {'email': email});

  Future<(String, User)> resetPassword(String email, String code, String password) async =>
      _session(await _send('POST', '/api/password/reset', {'email': email, 'code': code, 'password': password}));

  (String, User) _session(Map<String, dynamic> json) =>
      (json['token'] as String, User.fromJson(json['user'] as Map<String, dynamic>));

  Future<(String, User)> signIn(String login, String password) async {
    final json = await _send('POST', '/api/login', {'login': login, 'password': password});
    return (json['token'] as String, User.fromJson(json['user'] as Map<String, dynamic>));
  }

  Future<void> signOut() => _send('POST', '/api/logout');
  Future<User> me() async => User.fromJson((await _send('GET', '/api/me'))['user'] as Map<String, dynamic>);
  Future<void> deleteAccount(String password) => _send('DELETE', '/api/me', {'password': password});

  Future<List<GroupSummary>> groups() async => [
    for (final g in (await _send('GET', '/api/groups'))['groups'] as List) GroupSummary.fromJson(g as Map<String, dynamic>),
  ];
  Future<Group> group(String id) async =>
      Group.fromJson((await _send('GET', '/api/groups/$id'))['group'] as Map<String, dynamic>);
  Future<Group> createGroup(String name) async =>
      Group.fromJson((await _send('POST', '/api/groups', {'name': name}))['group'] as Map<String, dynamic>);
  Future<Group> joinGroup(String code) async =>
      Group.fromJson((await _send('POST', '/api/groups/join', {'code': code}))['group'] as Map<String, dynamic>);
  Future<void> renameGroup(String id, String name) => _send('PATCH', '/api/groups/$id', {'name': name});
  Future<void> deleteGroup(String id) => _send('DELETE', '/api/groups/$id');
  Future<void> leaveGroup(String id) => _send('POST', '/api/groups/$id/leave');
  Future<String> newInviteCode(String id) async => (await _send('POST', '/api/groups/$id/invite'))['inviteCode'] as String;
  Future<void> removeMember(String groupId, String userId, {bool ban = false}) =>
      _send('DELETE', '/api/groups/$groupId/members/$userId${ban ? '?ban=1' : ''}');

  Future<void> addRoom(String groupId, String name) => _send('POST', '/api/groups/$groupId/rooms', {'name': name});
  Future<void> renameRoom(String roomId, String name) => _send('PATCH', '/api/rooms/$roomId', {'name': name});
  Future<void> deleteRoom(String roomId) => _send('DELETE', '/api/rooms/$roomId');
  Future<VoicePass> voicePass(String roomId) async {
    final json = await _send('POST', '/api/rooms/$roomId/token', {'device': device});
    return VoicePass(json['url'] as String, json['token'] as String, json['room'] as String);
  }

  /// Takes you out of any voice room you're still shown in from this device.
  Future<void> leaveVoice() => _send('POST', '/api/voice/leave', {'device': device});

  Future<void> addToGroup(String groupId, String userId) => _send('POST', '/api/groups/$groupId/members', {'userId': userId});

  Future<Friends> friends() async => Friends.fromJson(await _send('GET', '/api/friends'));

  /// Sends a friend request; returns the updated lists and what happened, to show the user.
  Future<(Friends, String)> addFriend(String username) async {
    final json = await _send('POST', '/api/friends', {'username': username});
    return (Friends.fromJson(json), json['message'] as String? ?? 'Friend request sent.');
  }

  Future<Friends> acceptFriend(String userId) async => Friends.fromJson(await _send('POST', '/api/friends/$userId/accept'));

  /// Unfriends, declines their request, or cancels yours.
  Future<Friends> removeFriend(String userId) async => Friends.fromJson(await _send('DELETE', '/api/friends/$userId'));

  Future<List<User>> blocked() async => [
    for (final u in (await _send('GET', '/api/blocks'))['blocked'] as List) User.fromJson(u as Map<String, dynamic>),
  ];
  Future<void> block(String userId) => _send('POST', '/api/blocks/$userId');
  Future<void> unblock(String userId) => _send('DELETE', '/api/blocks/$userId');
  Future<void> report(String userId, String reason, {String? groupId}) =>
      _send('POST', '/api/reports', {'userId': userId, 'reason': reason, 'groupId': ?groupId});
}
