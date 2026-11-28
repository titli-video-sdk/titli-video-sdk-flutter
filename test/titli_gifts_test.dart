// ignore_for_file: prefer_const_literals_to_create_immutables
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:titli_video_sdk/src/titli_gifts.dart';
import 'package:titli_video_sdk/src/titli_live.dart';

const _list = {
  'enabled': true,
  'version': 'a1b2c3d4e5f60718',
  'currency': 'INR',
  'gifts': [
    {'gift_id': 'g_rose', 'name': 'Rose', 'icon_url': 'https://cdn.example/rose.png', 'animation_url': 'https://cdn.example/rose.json', 'category': 'classic', 'price': 150, 'hidden': false},
    {'giftId': 'g_car', 'name': 'Car', 'iconUrl': 'https://cdn.example/car.png', 'animationUrl': null, 'price': '999.5', 'currency': 'INR'},
    {'gift_id': 'g_old', 'name': 'Old', 'price': 10, 'hidden': true},
    {'name': 'no id'},
  ],
};

TitliGifts _gifts(TitliSendGiftHandler handler) => TitliGifts(catalog: _list)..onSendGift = handler;

void main() {
  group('catalog', () {
    test('parses snake_case and camelCase, without the fields an app never gets', () {
      final c = TitliGiftCatalog.fromJson(_list);
      expect(c.enabled, isTrue);
      expect(c.version, 'a1b2c3d4e5f60718');
      expect(c.gifts.length, 3);
      final rose = c.gifts.first;
      expect(rose.giftId, 'g_rose');
      expect(rose.iconUrl, 'https://cdn.example/rose.png');
      expect(rose.animationUrl, 'https://cdn.example/rose.json');
      expect(rose.price, 150);
      expect(rose.currency, 'INR'); // from the catalog
      final car = c.gifts[1];
      expect(car.giftId, 'g_car');
      expect(car.iconUrl, 'https://cdn.example/car.png');
      expect(car.animationUrl, isNull);
      expect(car.price, 999.5);
    });

    test('hidden gifts are never shown', () {
      final g = TitliGifts(catalog: jsonEncode(_list));
      expect(g.gifts.map((x) => x.giftId), ['g_rose', 'g_car']);
      expect(g.find('g_old')?.hidden, isTrue);
      expect(g.enabled, isTrue);
      expect(g.canSend, isFalse); // no handler yet
    });

    test('the short { enabled, version } answer, `data` as the list, and junk', () {
      final brief = TitliGiftCatalog.tryParse({'enabled': true, 'version': 'v1'})!;
      expect(brief.gifts, isEmpty);
      expect((TitliGifts()..setCatalog(brief)).enabled, isFalse);
      expect(TitliGiftCatalog.tryParse({'enabled': true, 'data': [{'gift_id': 'x', 'name': 'X', 'price': 1}]})!.gifts.single.giftId, 'x');
      expect(TitliGiftCatalog.tryParse('not json'), isNull);
      expect(TitliGiftCatalog.tryParse(null), isNull);
      expect((TitliGifts(catalog: {'enabled': false, 'gifts': _list['gifts']})).enabled, isFalse);
    });

    test('price labels', () {
      expect(titliFormatGiftPrice(150, 'INR'), '₹150');
      expect(titliFormatGiftPrice(12.5, 'INR'), '₹12.5');
      expect(titliFormatGiftPrice(1.62, 'USD'), '\$1.62');
      expect(titliFormatGiftPrice(0.6486, 'USD'), '\$0.6486');
      expect(titliFormatGiftPrice(100, 'USD'), '\$100.00');
      expect(titliFormatGiftPrice(1.5, 'USD'), '\$1.50');
      expect(titliFormatGiftPrice(0.010811, 'USD'), '\$0.010811');
      expect(titliFormatGiftPrice(0.0108, 'USD'), '\$0.0108');
      expect(titliFormatGiftPrice(0.010811 * 3, 'USD'), '\$0.032433');
      expect(titliFormatGiftPrice(12.3456, 'INR'), '₹12.3456');
      expect(titliFormatGiftPrice(12, 'EUR'), '12 EUR');
    });
  });

  group('brief and max_count', () {
    test('the short object flips enabled and marks the list stale, without dropping it', () {
      final g = TitliGifts(catalog: _list);
      expect(g.isStale({'enabled': true, 'version': 'a1b2c3d4e5f60718'}), isFalse);
      expect(g.isStale({'enabled': true, 'version': 'other'}), isTrue);
      expect(g.isStale({'enabled': true}), isFalse);
      expect(g.needsReload, isFalse); // isStale changes nothing
      expect(g.applyBrief({'enabled': true, 'version': 'a1b2c3d4e5f60718'}), isFalse);
      expect(g.applyBrief({'enabled': false, 'version': 'a1b2c3d4e5f60718'}), isFalse);
      expect(g.enabled, isFalse);
      expect(g.find('g_rose'), isNotNull); // the list is still there
      expect(g.applyBrief({'enabled': true, 'version': 'other'}), isTrue);
      expect(g.enabled, isTrue);
      expect(g.needsReload, isTrue);
      expect(g.gifts.length, 2);
      expect(g.version, 'a1b2c3d4e5f60718'); // still the version of the list it holds
      g.setCatalog({'version': 'other'}); // no `gifts` key: the same as applyBrief, and a missing `enabled` is false
      expect(g.gifts.length, 2);
      expect(g.enabled, isFalse);
      g.setCatalog({..._list, 'version': 'other'});
      expect(g.needsReload, isFalse);
      expect(g.isStale({'version': 'other'}), isFalse);
    });

    test('a brief before any list asks for the list', () {
      final g = TitliGifts(catalog: {'enabled': true, 'version': 'v1'});
      expect(g.enabled, isFalse);
      expect(g.needsReload, isTrue);
      expect(g.isStale({'version': 'v1'}), isTrue);
      expect(TitliGifts().applyBrief('junk'), isFalse);
    });

    test('max_count comes from the list, 99 without it', () async {
      final g = _gifts((r) async => 'ok');
      expect(g.maxCount, 99);
      g.setCatalog({..._list, 'max_count': 5});
      expect(g.maxCount, 5);
      final rose = g.gifts.first;
      await g.send(rose, count: 5);
      await expectLater(g.send(rose, count: 6), throwsA(isA<TitliGiftError>().having((e) => e.code, 'code', TitliGiftErrorCode.invalidRequest)));
      g.applyBrief({'enabled': true, 'version': 'x'});
      expect(g.maxCount, 5);
    });
  });

  group('errors', () {
    test('the API error answer, wrapped or not', () {
      final e = TitliGiftError.fromJson({
        'error': {'code': 'gift_price_changed', 'error_code': 'GIFT_PRICE_CHANGED', 'message': 'changed', 'user_code': 'GF-409', 'user_message': 'The price of this gift has changed.', 'price': 180},
      }, status: 409);
      expect(e.code, TitliGiftErrorCode.giftPriceChanged);
      expect(e.userMessage, 'The price of this gift has changed.');
      expect(e.userCode, 'GF-409');
      expect(e.price, 180);
      expect(e.status, 409);
      expect(e.retryable, isFalse);
      final inner = TitliGiftError.fromJson('{"code":"gift_host_unavailable","refunded":true}');
      expect(inner.code, TitliGiftErrorCode.giftHostUnavailable);
      expect(inner.refunded, isTrue);
    });

    test('older names and upper-case codes', () {
      expect(TitliGiftErrorCode.parse('balance_zero'), TitliGiftErrorCode.insufficientBalance);
      expect(TitliGiftErrorCode.parse('not_viewer'), TitliGiftErrorCode.giftNotInSession);
      expect(TitliGiftErrorCode.parse('idempotency_conflict'), TitliGiftErrorCode.giftIdempotencyConflict);
      expect(TitliGiftErrorCode.parse('partner_unavailable'), TitliGiftErrorCode.partnerUnavailable);
      expect(TitliGiftErrorCode.parse('VENDOR_BALANCE_INSUFFICIENT'), TitliGiftErrorCode.insufficientBalance);
      expect(TitliGiftErrorCode.parse('GIFT_NOT_IN_SESSION'), TitliGiftErrorCode.giftNotInSession);
      expect(TitliGiftErrorCode.parse('unknown'), TitliGiftErrorCode.unknown);
      expect(TitliGiftErrorCode.parse('whatever'), TitliGiftErrorCode.unknown);
      expect(TitliGiftError.fromJson({'error': {'error_code': 'GIFTS_DISABLED'}}).code, TitliGiftErrorCode.giftsDisabled);
      expect(TitliGiftError.fromJson(null, status: 502).retryable, isTrue);
      expect(TitliGiftError.fromJson({'error': {'code': 'rate_limited'}}).retryable, isTrue);
    });

    test('503 names, legacy_code, and refunded is final', () {
      expect(TitliGiftErrorCode.serviceUnavailable, TitliGiftErrorCode.partnerUnavailable);
      expect(TitliGiftErrorCode.parse('service_unavailable'), TitliGiftErrorCode.partnerUnavailable);
      expect(TitliGiftErrorCode.parse('SERVICE_UNAVAILABLE'), TitliGiftErrorCode.partnerUnavailable);
      final legacy = TitliGiftError.fromJson({'error': {'code': 'some_new_name', 'legacy_code': 'not_viewer'}}, status: 403);
      expect(legacy.code, TitliGiftErrorCode.giftNotInSession);
      expect(legacy.legacyCode, 'not_viewer');
      expect(legacy.retryable, isFalse);
      expect(TitliGiftError.fromJson({'error': {'code': 'insufficient_balance', 'legacy_code': 'balance_zero'}}, status: 402).code, TitliGiftErrorCode.insufficientBalance);
      expect(TitliGiftError.fromJson({'error': {'code': 'partner_unavailable'}}, status: 503).retryable, isTrue);
      expect(TitliGiftError.fromJson({'error': {'code': 'partner_unavailable', 'refunded': true}}, status: 503).retryable, isFalse);
      expect(TitliGiftError.fromJson({'error': {'code': 'rate_limited'}, 'refunded': true}, status: 429).retryable, isFalse);
      expect(TitliGiftError.fromJson({'error': {'code': 'internal_error'}}, status: 500).retryable, isTrue);
      expect(TitliGiftError.fromJson({'error': {'code': 'whatever'}, 'refunded': true}).retryable, isFalse);
      expect(TitliGiftError.fromJson({'error': {'code': 'insufficient_balance'}}, status: 402).retryable, isFalse);
    });
  });

  group('send', () {
    final uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

    test('a new UUID per send, expected_price, and the handler result', () async {
      final seen = <TitliGiftRequest>[];
      final g = _gifts((r) async {
        seen.add(r);
        return {'status': 'sent'};
      });
      expect(g.canSend, isTrue);
      final rose = g.gifts.first;
      expect(await g.send(rose, count: 2), {'status': 'sent'});
      await g.send(rose, count: 2);
      expect(uuid.hasMatch(seen[0].clientRequestId), isTrue);
      expect(seen[0].clientRequestId, isNot(seen[1].clientRequestId));
      expect(seen[0].toJson(), {'gift_id': 'g_rose', 'count': 2, 'client_request_id': seen[0].clientRequestId, 'expected_price': 150.0});
      expect(g.lastRequest, same(seen[1]));
      expect(g.lastError, isNull);
      expect(g.sending, isFalse);
      await g.send(rose, clientRequestId: 'my-id-1');
      expect(seen[2].clientRequestId, 'my-id-1');
    });

    test('the same id after a failure that may be retried, a new one after a refusal', () async {
      final ids = <String>[];
      Object? fail = Exception('socket closed');
      final g = _gifts((r) async {
        ids.add(r.clientRequestId);
        final f = fail;
        if (f != null) throw f;
        return 'ok';
      });
      final rose = g.gifts.first;
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>().having((e) => e.code, 'code', TitliGiftErrorCode.unknown).having((e) => e.clientRequestId, 'id', isNotNull)));
      expect(g.lastError!.retryable, isTrue);
      fail = null;
      expect(await g.send(rose), 'ok');
      expect(ids[1], ids[0]); // the retry reused the id
      await g.send(rose);
      expect(ids[2], isNot(ids[0])); // a new gift after a success

      fail = {'error': {'code': 'gift_host_unavailable', 'user_message': 'This gift could not be sent.', 'refunded': true}};
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>().having((e) => e.userMessage, 'userMessage', 'This gift could not be sent.')));
      fail = null;
      await g.send(rose);
      expect(ids[4], isNot(ids[3])); // refused: the next send is a new one

      fail = Exception('timeout');
      await expectLater(g.send(rose, count: 1), throwsA(isA<TitliGiftError>()));
      fail = null;
      await g.send(rose, count: 3); // another count is another send
      expect(ids[6], isNot(ids[5]));
    });

    test('a stale list, and what cannot be sent', () async {
      final g = _gifts((r) async => throw TitliGiftError.fromJson({'error': {'code': 'gift_unavailable'}}, status: 400));
      final rose = g.gifts.first;
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>().having((e) => e.request?.giftId, 'request', 'g_rose')));
      expect(g.needsReload, isTrue);
      g.setCatalog(_list);
      expect(g.needsReload, isFalse);
      await expectLater(g.send(rose, count: 0), throwsA(isA<TitliGiftError>().having((e) => e.code, 'code', TitliGiftErrorCode.invalidRequest)));
      await expectLater(g.send(rose, count: 100), throwsA(isA<TitliGiftError>()));
      await expectLater(TitliGifts(catalog: _list).send(rose), throwsA(isA<TitliGiftError>().having((e) => e.code, 'code', TitliGiftErrorCode.giftsDisabled)));
      g.setCatalog(null);
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>().having((e) => e.code, 'code', TitliGiftErrorCode.giftsDisabled)));
    });
  });

  group('pending, refunds and the end of the session', () {
    test('a pending result keeps the id until it is settled', () async {
      final ids = <String>[];
      Object? answer = {'id': 's1', 'status': 'pending'};
      final g = _gifts((r) async {
        ids.add(r.clientRequestId);
        return answer;
      });
      final rose = g.gifts.first;
      await g.send(rose);
      expect(g.pendingRequest?.clientRequestId, ids[0]);
      await g.send(rose);
      expect(ids[1], ids[0]); // still pending: the same gift
      answer = '{"id":"s1","status":"sent"}';
      await g.send(rose);
      expect(ids[2], ids[0]);
      expect(g.pendingRequest, isNull);
      await g.send(rose);
      expect(ids[3], isNot(ids[0])); // settled: a new gift

      answer = {'status': 'pending'};
      await g.send(rose);
      g.clearPending();
      await g.send(rose);
      expect(ids[5], isNot(ids[4]));
      g.confirmDelivered('g_car'); // another gift: nothing happens
      expect(g.pendingRequest, isNotNull);
      g.confirmDelivered('g_rose'); // its gift event arrived
      expect(g.pendingRequest, isNull);
    });

    test('refunded is final; 429 and 5xx keep the id', () async {
      final ids = <String>[];
      Object? fail;
      final g = _gifts((r) async {
        ids.add(r.clientRequestId);
        final f = fail;
        if (f != null) throw f;
        return {'status': 'sent'};
      });
      final rose = g.gifts.first;
      fail = TitliGiftError.fromJson({'error': {'code': 'rate_limited'}}, status: 429);
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>()));
      fail = TitliGiftError.fromJson({'error': {'code': 'partner_unavailable'}}, status: 503);
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>()));
      expect(ids[1], ids[0]);
      fail = TitliGiftError.fromJson({'error': {'code': 'partner_unavailable', 'refunded': true}}, status: 503);
      await expectLater(g.send(rose), throwsA(isA<TitliGiftError>().having((e) => e.retryable, 'retryable', isFalse)));
      expect(ids[2], ids[0]);
      expect(g.pendingRequest, isNull);
      fail = null;
      await g.send(rose);
      expect(ids[3], isNot(ids[0])); // after a refund the next send is a new gift
    });

    test('gift_price_changed shows the new price and sends it as expected_price', () async {
      final seen = <TitliGiftRequest>[];
      var first = true;
      final g = _gifts((r) async {
        seen.add(r);
        if (first) {
          first = false;
          throw TitliGiftError.fromJson({'error': {'code': 'gift_price_changed', 'price': 180}}, status: 409);
        }
        return {'status': 'sent'};
      });
      await expectLater(g.send(g.gifts.first), throwsA(isA<TitliGiftError>().having((e) => e.price, 'price', 180)));
      expect(g.needsReload, isTrue);
      expect(g.gifts.first.price, 180);
      expect(g.gifts.first.priceLabel, '₹180');
      await g.send(g.gifts.first);
      expect(seen[1].expectedPrice, 180);
      expect(seen[1].clientRequestId, isNot(seen[0].clientRequestId));
    });

    test('nothing is sent after the session ended', () async {
      var calls = 0;
      final g = _gifts((r) async => ++calls);
      var notified = 0;
      g.addListener(() => notified++);
      g.endSession();
      g.endSession();
      expect(notified, 1);
      expect(g.sessionEnded, isTrue);
      expect(g.canSend, isFalse);
      await expectLater(
          g.send(g.gifts.first),
          throwsA(isA<TitliGiftError>().having((e) => e.code, 'code', TitliGiftErrorCode.giftNotInSession).having((e) => e.retryable, 'retryable', isFalse)));
      expect(calls, 0);
    });
  });

  group('live events', () {
    test('the gift message as the server sends it', () {
      final e = TitliLiveEvent.parse(utf8.encode(jsonEncode({
        'type': 'gift', 'id': 'gs_1', 'at': '2026-11-28T10:00:00.000Z',
        'from': {'role': 'partner', 'end_user_id': 'user_123'},
        'gift': {'gift_id': 'g_rose', 'name': 'Rose', 'icon_url': 'https://cdn.example/rose.png', 'animation_url': 'https://cdn.example/rose.json', 'count': 3},
      }))) as TitliLiveGiftEvent;
      expect(e.gift.giftId, 'g_rose');
      expect(e.gift.iconUrl, 'https://cdn.example/rose.png');
      expect(e.gift.animationUrl, 'https://cdn.example/rose.json');
      expect(e.gift.count, 3);
      // ignore: deprecated_member_use_from_same_package
      expect((TitliLiveEvent.parse('{"type":"gift","gift":{"gift_id":"g","name":"G","count":1,"coins":25}}') as TitliLiveGiftEvent).gift.coins, 0);
      expect(e.from.endUserId, 'user_123');
      expect(e.from.role, 'partner');
    });

    test('camelCase still parses; missing art can be filled; viewers reads count', () {
      final e = TitliLiveEvent.parse('{"type":"gift","from":{"name":"Ravi","role":"viewer"},"gift":{"giftId":"g_rose","name":"Rose","count":1}}') as TitliLiveGiftEvent;
      expect(e.gift.giftId, 'g_rose');
      expect(e.gift.animationUrl, isNull);
      expect(e.gift.withArt(iconUrl: 'i', animationUrl: 'a').animationUrl, 'a');
      expect((TitliLiveEvent.parse('{"type":"viewers","count":41}') as TitliLiveViewersEvent).viewers, 41);
      expect((TitliLiveEvent.parse('{"type":"viewers","viewers":7}') as TitliLiveViewersEvent).viewers, 7);
    });
  });

  test('the Hindi sentence is used for Hindi, the English one otherwise', () {
    final e = TitliGiftError.fromJson({
      'error': {'code': 'gift_host_unavailable', 'user_message': 'This gift could not be sent.', 'user_message_hi': 'यह गिफ्ट नहीं भेजा जा सका।'}
    }, status: 409);
    expect(e.userMessageHi, 'यह गिफ्ट नहीं भेजा जा सका।');
    expect(e.userMessageFor('hi'), 'यह गिफ्ट नहीं भेजा जा सका।');
    expect(e.userMessageFor('hi-IN'), 'यह गिफ्ट नहीं भेजा जा सका।');
    expect(e.userMessageFor('en'), 'This gift could not be sent.');
    expect(e.userMessageFor(null), 'This gift could not be sent.');
    expect(TitliGiftError.fromJson({'code': 'gift_unavailable', 'user_message': 'Gone.'}).userMessageFor('hi'), 'Gone.');
  });
}
