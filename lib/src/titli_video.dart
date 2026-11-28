import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'quick/identity.dart';
import 'quick/quick_client.dart';
import 'quick/titli_video_error.dart';
import 'titli_call.dart';
import 'titli_gifts.dart';
import 'titli_live.dart';

/// Audio or video.
enum TitliCallType {
  audio,
  video;

  /// `audio` / `video`, as the API spells it.
  String get wire => name;

  static TitliCallType parse(Object? v) => v == 'audio' ? audio : video;
}

/// The role a participant joins a call with. The first `user` is the payer when the call names none.
enum TitliRole {
  user,
  host;

  String get wire => name;
}

/// Opens the media connection. Defaults to [TitliCall.connect]; tests replace it.
typedef TitliCallConnector = Future<TitliCall> Function({
  required String url,
  required String token,
  required bool video,
  required String callId,
  TitliCallMode? mode,
  bool startWithMicrophone,
  bool startWithCamera,
  void Function(TitliLiveEvent event)? onLiveEvent,
});

Future<TitliCall> _defaultConnector({
  required String url,
  required String token,
  required bool video,
  required String callId,
  TitliCallMode? mode,
  bool startWithMicrophone = true,
  bool startWithCamera = true,
  void Function(TitliLiveEvent event)? onLiveEvent,
}) =>
    TitliCall.connect(
      url: url,
      token: token,
      video: video,
      callId: callId,
      mode: mode,
      startWithMicrophone: startWithMicrophone,
      startWithCamera: startWithCamera,
      onLiveEvent: onLiveEvent,
    );

String _enc(String v) => Uri.encodeComponent(v);

String _str(Map<String, dynamic> m, String key, String what) {
  final v = m[key];
  if (v is String && v.isNotEmpty) return v;
  throw TitliVideoError.badResponse(200, '$what has no "$key"');
}

/// Quick mode: the whole client side of the Titli Video SDK with only a publishable App Key, no backend.
///
/// ```dart
/// await TitliVideo.init(appKey: 'tak_…', userId: 'user-42', userName: 'Asha');
/// final call = await TitliVideo.startCall(type: TitliCallType.video);
/// share(call.callId);                                    // your own way: push, your chat, Titli Chat
/// // on the other phone:
/// final call = await TitliVideo.joinCall(callId);
/// Navigator.push(context, MaterialPageRoute(builder: (_) => TitliCallScreen(call: call)));
/// ```
///
/// The App Key is publishable, not a secret. It only reaches the `/v1/client/*` routes, it is bound to your package
/// name / bundle ID / web origin (a deterrent, not a lock) and fenced by the spend and usage caps you set in the
/// console. For strict control use Secure mode: your backend mints tokens and the app calls [TitliCall.connect].
/// A server-minted token keeps working after [init].
class TitliVideo {
  TitliVideo._();

  static TitliQuickClient? _client;

  /// Replaces how calls connect (tests).
  @visibleForTesting
  static TitliCallConnector connector = _defaultConnector;

  /// Sets up Quick mode for [userId] (your app's own id of the signed-in user, 1 to 128 of
  /// `A-Z a-z 0-9 _ . : @ -`). [userName] is shown to the other side of a call. [apiBase] is the production API
  /// unless you pass another (`https://dev-api-videosdk.titliapp.com` for DEV). [deviceId] replaces the random id
  /// the SDK keeps per install.
  ///
  /// Reads the package name / bundle ID (and on Android the signing certificate) once; nothing is sent to the API
  /// until the first request. Calling it again replaces the previous setup. Throws [TitliVideoError]
  /// (`INVALID_USER_ID`).
  static Future<void> init({
    required String appKey,
    required String userId,
    String? userName,
    String apiBase = titliDefaultApiBase,
    String? deviceId,
    http.Client? httpClient,
    @visibleForTesting TitliClientIdentity? identity,
    @visibleForTesting Future<void> Function(Duration)? sleep,
  }) async {
    if (appKey.trim().isEmpty) {
      throw const TitliVideoError(errorCode: 'APP_KEY_INVALID', userCode: 'AK-401', message: 'appKey is empty: copy the App Key from the console (Projects > Quick mode).');
    }
    final c = TitliQuickClient(
      appKey: appKey.trim(),
      userId: userId,
      userName: userName,
      apiBase: apiBase,
      deviceId: deviceId,
      httpClient: httpClient,
      identity: identity,
      sleep: sleep,
    );
    await c.identity();
    _client?.close();
    _client = c;
  }

  /// True after [init].
  static bool get isInitialized => _client != null;

  /// The Quick-mode HTTP client. Throws [TitliVideoError] `NOT_INITIALIZED` before [init].
  static TitliQuickClient get client =>
      _client ?? (throw const TitliVideoError(errorCode: 'NOT_INITIALIZED', message: 'Call TitliVideo.init(appKey: ..., userId: ...) first.'));

  /// The signed-in user, or null before [init].
  static String? get userId => _client?.userId;
  static String? get userName => _client?.userName;

  /// Switches the signed-in user (for example after your own login). Calls already connected are not touched.
  static void setUser(String userId, [String? userName]) => client.setUser(userId, userName);

  /// Forgets the App Key and user.
  static void reset() {
    _client?.close();
    _client = null;
  }

  /// Calls: create, token, get, end, list, removeParticipant, muteParticipant.
  static const TitliQuickCalls calls = TitliQuickCalls._();

  /// Live Hosts (talk 1:1 with a Titli host).
  static const TitliQuickLiveHosts liveHosts = TitliQuickLiveHosts._();

  /// Live Streams (watch a host's live as a viewer).
  static const TitliQuickLiveStreams liveStreams = TitliQuickLiveStreams._();

  /// The gift list and this user's gift history.
  static const TitliQuickGifts gifts = TitliQuickGifts._();

  /// What the project allows (`GET /v1/client/config`): `project`, `livekit_url`, `features`, `quick`
  /// (`max_call_seconds`, `user_daily_minutes`, `user_minutes_left_today`), `products`, `user_id`.
  static Future<Map<String, dynamic>> config() => client.get('/v1/client/config');

  /// Creates a call and joins it as the caller (role `user`, the payer). Share `call.callId` with the other person
  /// your own way (push, your chat, or Titli Chat call invites). [maxDurationSeconds] is capped by the project's
  /// Quick-mode limits. Throws [TitliVideoError].
  static Future<TitliCall> startCall({
    TitliCallType type = TitliCallType.video,
    int? maxDurationSeconds,
    Map<String, dynamic>? metadata,
    bool startWithMicrophone = true,
    bool startWithCamera = true,
    void Function(TitliLiveEvent event)? onLiveEvent,
  }) async {
    final created = await calls.create(type: type, maxDurationSeconds: maxDurationSeconds, metadata: metadata);
    final id = _str(created, 'id', 'the new call');
    return joinCall(id, startWithMicrophone: startWithMicrophone, startWithCamera: startWithCamera, onLiveEvent: onLiveEvent);
  }

  /// Joins an existing call by its id with [role] (`user` by default, or `host`). Throws [TitliVideoError].
  static Future<TitliCall> joinCall(
    String callId, {
    TitliRole role = TitliRole.user,
    bool startWithMicrophone = true,
    bool startWithCamera = true,
    void Function(TitliLiveEvent event)? onLiveEvent,
  }) async {
    final t = await calls.token(callId, role: role);
    return connector(
      url: _str(t, 'livekit_url', 'the call token'),
      token: _str(t, 'token', 'the call token'),
      video: TitliCallType.parse(t['type']) == TitliCallType.video,
      callId: (t['call_id'] as String?) ?? callId,
      startWithMicrophone: startWithMicrophone,
      startWithCamera: startWithCamera,
      onLiveEvent: onLiveEvent,
    );
  }

  /// Wires the prebuilt gift sheet to the Quick-mode routes: loads the gift list, sends through [path] with a
  /// `client_request_id`, and reloads the list when a send says it changed.
  static void _wireGifts(TitliCall call, String path, Object? brief) => unawaited(wireQuickGifts(call.gifts, path, brief));

  /// Connects a [TitliGifts] controller to a Quick-mode gift route (what `liveHosts.startCall` and
  /// `liveStreams.watch` do for `call.gifts`). Returns when the first gift list load is done.
  @visibleForTesting
  static Future<void> wireQuickGifts(TitliGifts g, String path, Object? brief) {
    final c = client;
    var loading = false;
    Future<void> load() async {
      if (loading) return;
      loading = true;
      try {
        g.setCatalog(await gifts.list());
      } catch (e) {
        debugPrint('titli_video_sdk: gift list not loaded ($e)');
      } finally {
        loading = false;
      }
    }

    g.onSendGift = (req) => _sendGift(c, path, req.toJson(), req);
    g.addListener(() {
      if (g.needsReload && !g.sessionEnded) unawaited(load());
    });
    final b = brief is Map ? brief : null;
    if (b != null && b['enabled'] == false) return Future.value(); // gifts are off for this call: no button
    return load();
  }

  static Future<Object?> _sendGift(TitliQuickClient c, String path, Map<String, Object?> body, [TitliGiftRequest? req]) async {
    try {
      final r = await c.sendRaw('POST', path, body: {...body, 'end_user_id': c.userId});
      return r.body;
    } on TitliVideoError catch (e) {
      if (e.httpStatus == null) throw TitliGiftError(code: TitliGiftErrorCode.unknown, message: e.message, userMessage: e.userMessage, request: req);
      throw TitliGiftError.fromJson({'error': e.details ?? {'code': e.code, 'message': e.message}}, status: e.httpStatus, request: req);
    }
  }

  static void _onEnded(TitliCall call, Future<void> Function() action) {
    void l() {
      if (call.state.value != TitliCallState.ended) return;
      call.state.removeListener(l);
      action().catchError((Object e) => debugPrint('titli_video_sdk: $e'));
    }

    call.state.addListener(l);
  }
}

/// `TitliVideo.calls`: the calls of the signed-in user. Every method throws [TitliVideoError].
class TitliQuickCalls {
  const TitliQuickCalls._();

  TitliQuickClient get _c => TitliVideo.client;

  /// `POST /v1/client/calls`. The payer is always the signed-in user.
  Future<Map<String, dynamic>> create({TitliCallType type = TitliCallType.video, int? maxDurationSeconds, Map<String, dynamic>? metadata}) =>
      _c.post('/v1/client/calls', {
        'type': type.wire,
        'payer_end_user_id': _c.userId,
        'max_duration_seconds': maxDurationSeconds,
        'metadata': metadata,
      });

  /// `POST /v1/client/calls/{id}/tokens`: `{ token, livekit_url, call_id, type, … }` for the signed-in user.
  Future<Map<String, dynamic>> token(String callId, {TitliRole role = TitliRole.user, String? name, int? ttlSeconds}) =>
      _c.post('/v1/client/calls/${_enc(callId)}/tokens', {
        'end_user_id': _c.userId,
        'role': role.wire,
        'name': name ?? _c.userName,
        'ttl_seconds': ttlSeconds,
      });

  /// `GET /v1/client/calls/{id}`: the call with its `participants`.
  Future<Map<String, dynamic>> get(String callId) => _c.get('/v1/client/calls/${_enc(callId)}');

  /// `POST /v1/client/calls/{id}/end`: ends the call for everyone (the creator or a participant).
  Future<Map<String, dynamic>> end(String callId) => _c.post('/v1/client/calls/${_enc(callId)}/end');

  /// `GET /v1/client/calls`: calls this user took part in, newest first (`data`, `next_before`).
  Future<Map<String, dynamic>> list({String? status, int? limit, String? before}) =>
      _c.get('/v1/client/calls', query: {'status': status, 'limit': limit, 'before': before});

  /// Disconnects one participant (the creator only).
  Future<Map<String, dynamic>> removeParticipant(String callId, String endUserId) =>
      _c.post('/v1/client/calls/${_enc(callId)}/participants/${_enc(endUserId)}/remove');

  /// Mutes every track of one participant (the creator only).
  Future<Map<String, dynamic>> muteParticipant(String callId, String endUserId) =>
      _c.post('/v1/client/calls/${_enc(callId)}/participants/${_enc(endUserId)}/mute');
}

/// `TitliVideo.liveHosts`: 1:1 calls with Titli hosts. Every method throws [TitliVideoError].
class TitliQuickLiveHosts {
  const TitliQuickLiveHosts._();

  TitliQuickClient get _c => TitliVideo.client;

  /// `GET /v1/client/live-hosts/hosts` (search with [q]; [query] for other filters).
  Future<Map<String, dynamic>> hosts({String? q, Map<String, Object?>? query}) =>
      _c.get('/v1/client/live-hosts/hosts', query: {...?query, 'q': q});

  /// `GET /v1/client/live-hosts/hosts/{host_ref}`.
  Future<Map<String, dynamic>> host(String hostRef) => _c.get('/v1/client/live-hosts/hosts/${_enc(hostRef)}');

  /// `GET /v1/client/live-hosts/direct-hosts`.
  Future<Map<String, dynamic>> directHosts({String? q, Map<String, Object?>? query}) =>
      _c.get('/v1/client/live-hosts/direct-hosts', query: {...?query, 'q': q});

  /// `POST /v1/client/live-hosts/calls`: creates the call without connecting. [hostRef] `any` (or null) for any
  /// available host; [listing] `auto` or `direct`.
  Future<Map<String, dynamic>> create({String? hostRef, TitliCallType type = TitliCallType.video, String? listing, num? maxCostPerMinute, Map<String, Object?>? extra}) =>
      _c.post('/v1/client/live-hosts/calls', {
        ...?extra,
        'end_user_id': _c.userId,
        'end_user_name': _c.userName,
        'host_ref': hostRef,
        'type': type.wire,
        'listing': listing,
        'max_cost_per_minute': maxCostPerMinute,
      });

  /// Creates a Live Hosts call and connects to it. The prebuilt gift sheet works without a send handler: gifts go
  /// through `POST /v1/client/live-hosts/calls/{id}/gifts`. When this device leaves, the call is ended.
  Future<TitliCall> startCall({
    String? hostRef,
    TitliCallType type = TitliCallType.video,
    String? listing,
    num? maxCostPerMinute,
    bool startWithMicrophone = true,
    bool startWithCamera = true,
    void Function(TitliLiveEvent event)? onLiveEvent,
  }) async {
    final r = await create(hostRef: hostRef, type: type, listing: listing, maxCostPerMinute: maxCostPerMinute);
    final id = (r['call_id'] as String?) ?? _str(r, 'id', 'the Live Hosts call');
    final call = await TitliVideo.connector(
      url: _str(r, 'livekit_url', 'the Live Hosts call'),
      token: _str(r, 'token', 'the Live Hosts call'),
      video: TitliCallType.parse(r['type'] ?? type.wire) == TitliCallType.video,
      callId: id,
      mode: TitliCallMode.call,
      startWithMicrophone: startWithMicrophone,
      startWithCamera: startWithCamera,
      onLiveEvent: onLiveEvent,
    );
    TitliVideo._wireGifts(call, '/v1/client/live-hosts/calls/${_enc(id)}/gifts', r['gifts']);
    TitliVideo._onEnded(call, () => end(id));
    return call;
  }

  /// `GET /v1/client/live-hosts/calls/{id}`.
  Future<Map<String, dynamic>> get(String callId) => _c.get('/v1/client/live-hosts/calls/${_enc(callId)}');

  /// `POST /v1/client/live-hosts/calls/{id}/end`.
  Future<Map<String, dynamic>> end(String callId) => _c.post('/v1/client/live-hosts/calls/${_enc(callId)}/end');

  /// `GET /v1/client/live-hosts/calls`: this user's Live Hosts calls.
  Future<Map<String, dynamic>> list({Map<String, Object?>? query}) => _c.get('/v1/client/live-hosts/calls', query: query);

  /// `POST /v1/client/live-hosts/calls/{id}/gifts`. A new `client_request_id` is made unless you pass one; repeat a
  /// send whose outcome is unknown with the same id. The answer's `status` is `sent`, or `pending` (HTTP 202).
  /// Throws [TitliGiftError].
  Future<Object?> sendGift(String callId, String giftId, {int count = 1, String? clientRequestId, num? expectedPrice}) =>
      TitliVideo._sendGift(_c, '/v1/client/live-hosts/calls/${_enc(callId)}/gifts', {
        'gift_id': giftId,
        'count': count,
        'client_request_id': clientRequestId ?? TitliGifts.newClientRequestId(),
        'expected_price': expectedPrice,
      });
}

/// `TitliVideo.liveStreams`: watching lives. Every method throws [TitliVideoError].
class TitliQuickLiveStreams {
  const TitliQuickLiveStreams._();

  TitliQuickClient get _c => TitliVideo.client;

  /// `GET /v1/client/live-streams`: lives on now.
  Future<Map<String, dynamic>> list({Map<String, Object?>? query}) => _c.get('/v1/client/live-streams', query: query);

  /// `POST /v1/client/live-streams/{ref}/join` without connecting: `{ token, livekit_url, stream, gifts, … }`.
  Future<Map<String, dynamic>> join(String streamRef) =>
      _c.post('/v1/client/live-streams/${_enc(streamRef)}/join', {'end_user_id': _c.userId, 'name': _c.userName});

  /// Joins a live and connects as a viewer (nothing is published, no permission needed). `call.callId` is the
  /// stream ref. The prebuilt gift sheet works without a send handler. When this device leaves, the viewing
  /// session is closed (`leave`).
  Future<TitliCall> watch(String streamRef, {void Function(TitliLiveEvent event)? onLiveEvent}) async {
    final r = await join(streamRef);
    final call = await TitliVideo.connector(
      url: _str(r, 'livekit_url', 'the live join'),
      token: _str(r, 'token', 'the live join'),
      video: false,
      callId: streamRef,
      mode: TitliCallMode.viewer,
      startWithMicrophone: false,
      startWithCamera: false,
      onLiveEvent: onLiveEvent,
    );
    TitliVideo._wireGifts(call, '/v1/client/live-streams/${_enc(streamRef)}/gifts', r['gifts']);
    TitliVideo._onEnded(call, () => leave(streamRef));
    return call;
  }

  /// `POST /v1/client/live-streams/{ref}/token`: a fresh viewer token for an open session.
  Future<Map<String, dynamic>> token(String streamRef) =>
      _c.post('/v1/client/live-streams/${_enc(streamRef)}/token', {'end_user_id': _c.userId});

  /// `POST /v1/client/live-streams/{ref}/leave`: closes the viewing session and its billing.
  Future<Map<String, dynamic>> leave(String streamRef) =>
      _c.post('/v1/client/live-streams/${_enc(streamRef)}/leave', {'end_user_id': _c.userId});

  /// `GET /v1/client/live-streams/{ref}/comments` (pass the previous `cursor` as [after]).
  Future<Map<String, dynamic>> comments(String streamRef, {String? after}) =>
      _c.get('/v1/client/live-streams/${_enc(streamRef)}/comments', query: {'after': after});

  /// `POST /v1/client/live-streams/{ref}/comments`: `{ message_id }`.
  Future<Map<String, dynamic>> comment(String streamRef, String text, {String? clientId}) =>
      _c.post('/v1/client/live-streams/${_enc(streamRef)}/comments', {'end_user_id': _c.userId, 'text': text, 'client_id': clientId});

  /// `POST /v1/client/live-streams/{ref}/gifts`. See [TitliQuickLiveHosts.sendGift]. Throws [TitliGiftError].
  Future<Object?> sendGift(String streamRef, String giftId, {int count = 1, String? clientRequestId, num? expectedPrice}) =>
      TitliVideo._sendGift(_c, '/v1/client/live-streams/${_enc(streamRef)}/gifts', {
        'gift_id': giftId,
        'count': count,
        'client_request_id': clientRequestId ?? TitliGifts.newClientRequestId(),
        'expected_price': expectedPrice,
      });

  /// `POST /v1/client/live-streams/{ref}/report`.
  Future<Map<String, dynamic>> report(String streamRef, String reason, {String? details}) =>
      _c.post('/v1/client/live-streams/${_enc(streamRef)}/report', {'end_user_id': _c.userId, 'reason': reason, 'details': details});

  /// `GET /v1/client/live-streams/gifts`: the gift list (the same as `TitliVideo.gifts.list()`).
  Future<Map<String, dynamic>> gifts() => _c.get('/v1/client/live-streams/gifts');
}

/// `TitliVideo.gifts`. Every method throws [TitliVideoError].
class TitliQuickGifts {
  const TitliQuickGifts._();

  TitliQuickClient get _c => TitliVideo.client;

  /// `GET /v1/client/gifts`: `{ enabled, version, currency, max_count, gifts: [ … ] }`. Pass it to
  /// `call.gifts.setCatalog` or [TitliGiftCatalog.fromJson].
  Future<Map<String, dynamic>> list() => _c.get('/v1/client/gifts');

  /// `GET /v1/client/gifts/sends`: this user's gift history (filters as in the API, for example `call_id`).
  Future<Map<String, dynamic>> history({Map<String, Object?>? query}) => _c.get('/v1/client/gifts/sends', query: query);

  /// `GET /v1/client/gifts/sends/{id}`: one send with its receipt.
  Future<Map<String, dynamic>> get(String sendId) => _c.get('/v1/client/gifts/sends/${_enc(sendId)}');
}
