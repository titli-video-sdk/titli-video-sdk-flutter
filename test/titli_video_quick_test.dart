import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:titli_video_sdk/src/quick/identity.dart' show titliFormatCertSha256;
import 'package:titli_video_sdk/titli_video_sdk.dart';

const _android = TitliClientIdentity(platform: 'android', deviceId: 'dev-1', appId: 'com.example.app', appCert: 'AB:CD');
const _web = TitliClientIdentity(platform: 'web', deviceId: 'dev-2', appId: 'ignored.on.web');

class _Rec {
  final List<http.Request> requests = [];
  final List<Duration> sleeps = [];
}

Future<_Rec> _init(Future<http.Response> Function(http.Request req, int n) handler, {TitliClientIdentity identity = _android, String userId = 'user-42'}) async {
  final rec = _Rec();
  await TitliVideo.init(
    appKey: 'tak_test',
    userId: userId,
    userName: 'Asha',
    apiBase: 'https://api.example/',
    identity: identity,
    httpClient: MockClient((req) async {
      rec.requests.add(req);
      return handler(req, rec.requests.length);
    }),
    sleep: (d) async => rec.sleeps.add(d),
  );
  return rec;
}

http.Response _json(int status, Object body, {Map<String, String> headers = const {}}) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json', ...headers});

Map<String, dynamic> _body(http.Request r) => r.body.isEmpty ? {} : jsonDecode(r.body) as Map<String, dynamic>;

void main() {
  tearDown(() {
    TitliVideo.reset();
    TitliVideo.connector = ({
      required String url,
      required String token,
      required bool video,
      required String callId,
      TitliCallMode? mode,
      bool startWithMicrophone = true,
      bool startWithCamera = true,
      void Function(TitliLiveEvent event)? onLiveEvent,
    }) =>
        TitliCall.connect(url: url, token: token, video: video, callId: callId, mode: mode, startWithMicrophone: startWithMicrophone, startWithCamera: startWithCamera, onLiveEvent: onLiveEvent);
  });

  group('headers', () {
    test('every request carries the App Key headers and never Authorization', () async {
      final rec = await _init((req, _) async => _json(200, {'user_id': 'user-42'}));
      await TitliVideo.config();
      final r = rec.requests.single;
      expect(r.method, 'GET');
      expect(r.url.toString(), 'https://api.example/v1/client/config');
      expect(r.headers['X-Titli-App-Key'], 'tak_test');
      expect(r.headers['X-Titli-User'], 'user-42');
      expect(r.headers['X-Titli-Platform'], 'android');
      expect(r.headers['X-Titli-App'], 'com.example.app');
      expect(r.headers['X-Titli-App-Cert'], 'AB:CD');
      expect(r.headers['X-Titli-Device'], 'dev-1');
      expect(r.headers['X-Titli-SDK'], 'flutter/0.2.0');
      expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(r.headers.keys.map((k) => k.toLowerCase()), isNot(contains('x-titli-attest')));
    });

    test('web sends no X-Titli-App (the browser sends Origin)', () async {
      final rec = await _init((req, _) async => _json(200, {}), identity: _web);
      await TitliVideo.config();
      final h = rec.requests.single.headers;
      expect(h['X-Titli-Platform'], 'web');
      expect(h.containsKey('X-Titli-App'), isFalse);
      expect(h.containsKey('X-Titli-App-Cert'), isFalse);
    });

    test('setUser switches X-Titli-User', () async {
      final rec = await _init((req, _) async => _json(200, {}));
      TitliVideo.setUser('user-7', 'Ravi');
      await TitliVideo.config();
      expect(rec.requests.single.headers['X-Titli-User'], 'user-7');
      expect(TitliVideo.userName, 'Ravi');
    });

    test('an invalid user id is refused on the device', () async {
      await expectLater(_init((req, _) async => _json(200, {}), userId: 'bad user!'), throwsA(isA<TitliVideoError>().having((e) => e.errorCode, 'errorCode', 'INVALID_USER_ID')));
    });

    test('before init: NOT_INITIALIZED', () {
      expect(() => TitliVideo.config(), throwsA(isA<TitliVideoError>().having((e) => e.errorCode, 'errorCode', 'NOT_INITIALIZED')));
    });

    test('cert formatting: upper-case hex with colons', () {
      expect(titliFormatCertSha256('ab' * 32), List.filled(32, 'AB').join(':'));
      expect(titliFormatCertSha256('xyz'), isNull);
    });
  });

  group('end_user_id defaulting', () {
    test('calls.create pays as the user, calls.token joins as the user with the name', () async {
      final rec = await _init((req, _) async => _json(201, {'id': 'c1'}));
      await TitliVideo.calls.create(type: TitliCallType.audio, maxDurationSeconds: 300);
      await TitliVideo.calls.token('c1', role: TitliRole.host);
      expect(_body(rec.requests[0]), {'type': 'audio', 'payer_end_user_id': 'user-42', 'max_duration_seconds': 300});
      expect(rec.requests[1].url.path, '/v1/client/calls/c1/tokens');
      expect(_body(rec.requests[1]), {'end_user_id': 'user-42', 'role': 'host', 'name': 'Asha'});
      expect(rec.requests[1].headers['Content-Type'], startsWith('application/json'));
    });

    test('live streams and live hosts fill end_user_id', () async {
      final rec = await _init((req, _) async => _json(200, {}));
      await TitliVideo.liveStreams.comment('ls_1', 'hi');
      await TitliVideo.liveStreams.leave('ls_1');
      await TitliVideo.liveHosts.create(hostRef: 'any');
      await TitliVideo.liveHosts.hosts(q: 'asha');
      expect(_body(rec.requests[0]), {'end_user_id': 'user-42', 'text': 'hi'});
      expect(rec.requests[1].url.path, '/v1/client/live-streams/ls_1/leave');
      expect(_body(rec.requests[2]), {'end_user_id': 'user-42', 'end_user_name': 'Asha', 'host_ref': 'any', 'type': 'video'});
      expect(rec.requests[3].url.toString(), 'https://api.example/v1/client/live-hosts/hosts?q=asha');
    });

    test('gift sends carry a client_request_id and end_user_id', () async {
      final rec = await _init((req, _) async => _json(201, {'status': 'sent'}));
      final r = await TitliVideo.liveStreams.sendGift('ls_1', 'g_rose', count: 2);
      expect(r, {'status': 'sent'});
      final b = _body(rec.requests.single);
      expect(rec.requests.single.url.path, '/v1/client/live-streams/ls_1/gifts');
      expect(b['gift_id'], 'g_rose');
      expect(b['count'], 2);
      expect(b['end_user_id'], 'user-42');
      expect(b['client_request_id'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    });
  });

  group('errors and retries', () {
    test('the error envelope maps to TitliVideoError', () async {
      await _init((req, _) async => _json(403, {
            'error': {
              'code': 'forbidden',
              'message': 'origin not allowed',
              'error_code': 'APP_NOT_ALLOWED',
              'user_code': 'AB-403',
              'user_message': 'This app is not allowed.',
              'user_message_hi': 'Hindi text',
              'docs_url': 'https://docs.example/errors#AB-403',
            }
          }));
      try {
        await TitliVideo.config();
        fail('should throw');
      } on TitliVideoError catch (e) {
        expect(e.errorCode, 'APP_NOT_ALLOWED');
        expect(e.userCode, 'AB-403');
        expect(e.userMessage, 'This app is not allowed.');
        expect(e.userMessageHi, 'Hindi text');
        expect(e.userMessageFor('hi-IN'), 'Hindi text');
        expect(e.message, 'origin not allowed');
        expect(e.httpStatus, 403);
        expect(e.code, 'forbidden');
        expect(e.retryable, isFalse);
      }
    });

    test('4xx is never retried', () async {
      final rec = await _init((req, _) async => _json(401, {'error': {'error_code': 'APP_KEY_INVALID', 'user_code': 'AK-401'}}));
      await expectLater(TitliVideo.config(), throwsA(isA<TitliVideoError>().having((e) => e.userCode, 'userCode', 'AK-401')));
      expect(rec.requests.length, 1);
    });

    test('429 waits Retry-After, then succeeds', () async {
      final rec = await _init((req, n) async => n == 1 ? _json(429, {'error': {'error_code': 'RATE_LIMITED'}}, headers: {'retry-after': '2'}) : _json(200, {'ok': true}));
      expect(await TitliVideo.config(), {'ok': true});
      expect(rec.requests.length, 2);
      expect(rec.sleeps, [const Duration(seconds: 2)]);
    });

    test('5xx backs off 1 s, 2 s, 4 s and then throws', () async {
      final rec = await _init((req, _) async => _json(503, {'error': {'error_code': 'SERVICE_UNAVAILABLE'}}));
      await expectLater(TitliVideo.config(), throwsA(isA<TitliVideoError>().having((e) => e.httpStatus, 'httpStatus', 503)));
      expect(rec.requests.length, 4);
      expect(rec.sleeps, [const Duration(seconds: 1), const Duration(seconds: 2), const Duration(seconds: 4)]);
    });

    test('no answer: NETWORK_ERROR after the retries', () async {
      final rec = await _init((req, _) async => throw http.ClientException('offline'));
      await expectLater(TitliVideo.config(), throwsA(isA<TitliVideoError>().having((e) => e.errorCode, 'errorCode', 'NETWORK_ERROR').having((e) => e.retryable, 'retryable', isTrue)));
      expect(rec.requests.length, 4);
    });

    test('a refused gift becomes TitliGiftError with the user message', () async {
      await _init((req, _) async => _json(409, {
            'error': {'code': 'gift_price_changed', 'error_code': 'GIFT_PRICE_CHANGED', 'user_message': 'The price changed.', 'price': 200}
          }));
      try {
        await TitliVideo.liveHosts.sendGift('c1', 'g_rose', expectedPrice: 150);
        fail('should throw');
      } on TitliGiftError catch (e) {
        expect(e.code, TitliGiftErrorCode.giftPriceChanged);
        expect(e.userMessage, 'The price changed.');
        expect(e.price, 200);
        expect(e.status, 409);
      }
    });
  });

  group('startCall / joinCall', () {
    test('startCall creates the call, mints a user token and connects with the call id', () async {
      final rec = await _init((req, n) async => n == 1
          ? _json(201, {'id': 'call-9', 'type': 'audio'})
          : _json(201, {'token': 'tok', 'livekit_url': 'wss://lk.example', 'call_id': 'call-9', 'type': 'audio'}));
      Map<String, Object?>? got;
      TitliVideo.connector = ({
        required String url,
        required String token,
        required bool video,
        required String callId,
        TitliCallMode? mode,
        bool startWithMicrophone = true,
        bool startWithCamera = true,
        void Function(TitliLiveEvent event)? onLiveEvent,
      }) async {
        got = {'url': url, 'token': token, 'video': video, 'callId': callId};
        throw StateError('stop here');
      };
      await expectLater(TitliVideo.startCall(type: TitliCallType.audio), throwsStateError);
      expect(rec.requests.map((r) => r.url.path), ['/v1/client/calls', '/v1/client/calls/call-9/tokens']);
      expect(_body(rec.requests[1])['role'], 'user');
      expect(got, {'url': 'wss://lk.example', 'token': 'tok', 'video': false, 'callId': 'call-9'});
    });

    test('joinCall surfaces API errors without connecting', () async {
      await _init((req, _) async => _json(429, {'error': {'error_code': 'END_USER_DAILY_LIMIT', 'user_code': 'UM-429'}}, headers: {'retry-after': '3600'}));
      var connected = false;
      TitliVideo.connector = ({
        required String url,
        required String token,
        required bool video,
        required String callId,
        TitliCallMode? mode,
        bool startWithMicrophone = true,
        bool startWithCamera = true,
        void Function(TitliLiveEvent event)? onLiveEvent,
      }) async {
        connected = true;
        throw StateError('no');
      };
      await expectLater(TitliVideo.joinCall('c1'), throwsA(isA<TitliVideoError>().having((e) => e.errorCode, 'errorCode', 'END_USER_DAILY_LIMIT').having((e) => e.retryAfter, 'retryAfter', const Duration(hours: 1))));
      expect(connected, isFalse);
    });
  });

  group('gift sheet in Quick mode', () {
    test('loads the list and sends through the client route without a vendor handler', () async {
      final rec = await _init((req, _) async => req.url.path == '/v1/client/gifts'
          ? _json(200, {
              'enabled': true,
              'version': 'v1',
              'currency': 'INR',
              'gifts': [
                {'gift_id': 'g_rose', 'name': 'Rose', 'price': 150}
              ]
            })
          : _json(202, {'status': 'pending'}));
      final g = TitliGifts();
      expect(g.canSend, isFalse);
      await TitliVideo.wireQuickGifts(g, '/v1/client/live-hosts/calls/c1/gifts', {'enabled': true, 'version': 'v1'});
      expect(g.canSend, isTrue);
      final res = await g.send(g.gifts.first, count: 3);
      expect(TitliGifts.isPendingResult(res), isTrue);
      final send = rec.requests.last;
      expect(send.url.path, '/v1/client/live-hosts/calls/c1/gifts');
      final b = _body(send);
      expect(b['gift_id'], 'g_rose');
      expect(b['count'], 3);
      expect(b['expected_price'], 150);
      expect(b['end_user_id'], 'user-42');
      expect(b['client_request_id'], g.pendingRequest!.clientRequestId);
      g.dispose();
    });

    test('gifts off for the call: no list load, no button', () async {
      final rec = await _init((req, _) async => _json(200, {}));
      final g = TitliGifts();
      await TitliVideo.wireQuickGifts(g, '/v1/client/live-streams/ls_1/gifts', {'enabled': false});
      expect(rec.requests, isEmpty);
      expect(g.canSend, isFalse);
      g.dispose();
    });
  });
}
