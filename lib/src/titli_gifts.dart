import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Gifts for Live Hosts calls and Live Streams.
///
/// The app never talks to the Titli Video SDK API for gifts. YOUR backend lists the gifts (`GET /v1/gifts`) and
/// sends them (`POST /v1/live-hosts/calls/{call_id}/gifts`, `POST /v1/live-streams/{stream_ref}/gifts`) with its
/// API key. The app gets the list from your backend ([TitliGifts.setCatalog]) and asks your backend to send
/// ([TitliGifts.onSendGift]). Reference: https://videosdk.titliapp.com/docs/gifts.

String? _s(Object? v) => v is String && v.isNotEmpty ? v : (v is num ? v.toString() : null);
double? _n(Object? v) {
  if (v is num && v.isFinite) return v.toDouble();
  if (v is String) return double.tryParse(v);
  return null;
}

/// One gift your user can send, with the price YOU charge for it.
@immutable
class TitliGift {
  const TitliGift({
    required this.giftId,
    required this.name,
    this.iconUrl,
    this.animationUrl,
    this.category,
    required this.price,
    required this.currency,
    this.hidden = false,
  });

  final String giftId;
  final String name;
  final String? iconUrl;
  final String? animationUrl;
  final String? category;

  /// Your price for one gift, in major units of [currency] (150 = ₹150).
  final double price;

  /// `INR` or `USD`.
  final String currency;

  /// A gift you hid in the console. Hidden gifts are never shown or sent by the SDK.
  final bool hidden;

  /// Reads one gift of the list your backend relays from `GET /v1/gifts`. Snake case and camel case keys both work.
  /// Fields the app has no use for are ignored. Returns null when there is no gift id.
  static TitliGift? tryFromJson(Object? json, {String? currency}) {
    if (json is! Map) return null;
    final id = _s(json['gift_id'] ?? json['giftId']);
    if (id == null) return null;
    return TitliGift(
      giftId: id,
      name: _s(json['name']) ?? '',
      iconUrl: _s(json['icon_url'] ?? json['iconUrl']),
      animationUrl: _s(json['animation_url'] ?? json['animationUrl']),
      category: _s(json['category']),
      price: _n(json['price']) ?? 0,
      currency: _s(json['currency']) ?? currency ?? 'INR',
      hidden: json['hidden'] == true,
    );
  }

  /// [price] as text: `₹150`, `₹12.5`, `$1.62`.
  String get priceLabel => titliFormatGiftPrice(price, currency);

  @override
  bool operator ==(Object other) =>
      other is TitliGift && other.giftId == giftId && other.name == name && other.iconUrl == iconUrl && other.animationUrl == animationUrl && //
      other.category == category && other.price == price && other.currency == currency && other.hidden == hidden;

  @override
  int get hashCode => Object.hash(giftId, name, iconUrl, animationUrl, category, price, currency, hidden);
}

/// The gift list for this user, as your backend relays it from `GET /v1/gifts`.
@immutable
class TitliGiftCatalog {
  const TitliGiftCatalog({required this.enabled, this.version, this.currency, this.gifts = const [], this.maxCount, this.hasList = true});

  /// False when gifts are switched off for your account: show no gift button.
  final bool enabled;

  /// Changes whenever the list or a price changes. Reload the list when the `gifts.version` of a call-create or
  /// stream-join answer differs from the one you hold.
  final String? version;
  final String? currency;

  /// Every gift of the list, hidden ones included (when your backend sends them).
  final List<TitliGift> gifts;

  /// Most gifts in one send (`max_count` of `GET /v1/gifts`), or null when the answer did not carry it.
  final int? maxCount;

  /// False for the short `{ "enabled", "version" }` object of a call-create or stream-join answer, which carries no
  /// list. [TitliGifts.setCatalog] then keeps the list it holds (see [TitliGifts.applyBrief]).
  final bool hasList;

  /// The gifts to show: everything that is not hidden.
  List<TitliGift> get visibleGifts => List.unmodifiable(gifts.where((g) => !g.hidden));

  /// `{ "enabled", "version", "currency", "gifts": [ … ] }` (`data` also works for the list). The short
  /// `{ "enabled", "version" }` of a call-create or stream-join answer parses too, with an empty list and
  /// [hasList] false. A missing `enabled` reads as false.
  factory TitliGiftCatalog.fromJson(Map<dynamic, dynamic> json) {
    final currency = _s(json['currency']);
    final raw = json['gifts'] is List ? json['gifts'] : json['data'];
    final gifts = <TitliGift>[];
    if (raw is List) {
      for (final x in raw) {
        final g = TitliGift.tryFromJson(x, currency: currency);
        if (g != null) gifts.add(g);
      }
    }
    final max = _n(json['max_count'] ?? json['maxCount']);
    return TitliGiftCatalog(
      enabled: json['enabled'] == true,
      version: _s(json['version']),
      currency: currency,
      gifts: List.unmodifiable(gifts),
      maxCount: max != null && max >= 1 ? max.floor() : null,
      hasList: raw is List,
    );
  }

  /// Parses a JSON string or a decoded map. Returns null for anything else, never throws.
  static TitliGiftCatalog? tryParse(Object? data) {
    try {
      final o = data is String ? jsonDecode(data) : data;
      return o is Map ? TitliGiftCatalog.fromJson(o) : null;
    } catch (_) {
      return null;
    }
  }
}

/// One send, as handed to [TitliGifts.onSendGift]. Post [toJson] to your backend.
@immutable
class TitliGiftRequest {
  const TitliGiftRequest({required this.gift, required this.count, required this.clientRequestId});

  final TitliGift gift;
  final int count;

  /// The unique id of this send. Your backend passes it to the API unchanged as `client_request_id`. A retry of the
  /// same send must carry the same id: it can then never be charged twice.
  final String clientRequestId;

  String get giftId => gift.giftId;

  /// The price of one gift as the user saw it. Sent as `expected_price`, the send is refused with
  /// [TitliGiftErrorCode.giftPriceChanged] when the price has changed since.
  double get expectedPrice => gift.price;

  /// `{ gift_id, count, client_request_id, expected_price }`: the body for YOUR backend, which adds the call id or
  /// the stream reference and its API key.
  Map<String, Object> toJson() => {'gift_id': giftId, 'count': count, 'client_request_id': clientRequestId, 'expected_price': expectedPrice};
}

/// Why a gift was not sent. [wire] is the API's `error.code`.
enum TitliGiftErrorCode {
  /// The account cannot pay for this gift right now. Nothing was sent.
  insufficientBalance('insufficient_balance'),

  /// Gifts are switched off, or no catalog / `onSendGift` handler was given to the SDK.
  giftsDisabled('gifts_disabled'),

  /// The gift is no longer in the list. Reload the gift list.
  giftUnavailable('gift_unavailable'),

  /// The price changed since the user saw it. Reload the list and show the new price ([TitliGiftError.price]).
  giftPriceChanged('gift_price_changed'),
  giftPriceBelowCost('gift_price_below_cost'),

  /// The host cannot receive the gift right now (the session is over, or she left).
  giftHostUnavailable('gift_host_unavailable'),

  /// The `client_request_id` was already used for a different gift.
  giftIdempotencyConflict('gift_idempotency_conflict'),

  /// The user is not in a connected call with, or watching, this host.
  giftNotInSession('gift_not_in_session'),

  /// Too many gifts in a short time. Try again in a moment with the same request.
  rateLimited('rate_limited'),

  /// The gift could not be delivered right now (`partner_unavailable`, HTTP 503). With [TitliGiftError.refunded] the
  /// answer is final; without it, send again with the same request.
  partnerUnavailable('partner_unavailable'),
  invalidRequest('invalid_request'),

  /// Anything else: no network, a timeout, an answer the SDK does not know. The send may be retried as is.
  unknown('unknown');

  const TitliGiftErrorCode(this.wire);
  final String wire;

  /// Older name of [partnerUnavailable]; the same value.
  static const TitliGiftErrorCode serviceUnavailable = partnerUnavailable;

  static const Map<String, TitliGiftErrorCode> _other = {
    // Older code names (`error.legacy_code`, and answers of older API versions). Harmless aliases.
    'balance_zero': insufficientBalance,
    'payment_required': insufficientBalance,
    'not_viewer': giftNotInSession,
    'idempotency_conflict': giftIdempotencyConflict,
    'service_unavailable': partnerUnavailable,
    'invalid_client_request_id': invalidRequest,
    'VENDOR_BALANCE_INSUFFICIENT': insufficientBalance,
    'GIFTS_DISABLED': giftsDisabled,
    'GIFT_UNAVAILABLE': giftUnavailable,
    'GIFT_PRICE_CHANGED': giftPriceChanged,
    'GIFT_PRICE_BELOW_COST': giftPriceBelowCost,
    'GIFT_HOST_UNAVAILABLE': giftHostUnavailable,
    'GIFT_IDEMPOTENCY_CONFLICT': giftIdempotencyConflict,
    'GIFT_NOT_IN_SESSION': giftNotInSession,
    'RATE_LIMITED': rateLimited,
    'SERVICE_UNAVAILABLE': partnerUnavailable,
    'INVALID_REQUEST': invalidRequest,
  };

  /// Maps `error.code` (also its older names) or the upper-case `error.error_code`. Anything else is [unknown].
  static TitliGiftErrorCode parse(Object? code) {
    if (code is! String || code.isEmpty) return unknown;
    for (final c in values) {
      if (c.wire == code && c != unknown) return c;
    }
    return _other[code] ?? unknown;
  }
}

/// A gift that was not sent. Thrown by [TitliGifts.send]; your [TitliGifts.onSendGift] handler can throw it too
/// (`throw TitliGiftError.fromJson(body, status: res.statusCode)`).
@immutable
class TitliGiftError implements Exception {
  const TitliGiftError({
    required this.code,
    this.rawCode,
    required this.message,
    this.userMessage,
    this.userMessageHi,
    this.userCode,
    this.status,
    this.price,
    this.refunded = false,
    this.request,
    this.legacyCode,
  });

  final TitliGiftErrorCode code;

  /// The code exactly as it arrived, or null.
  final String? rawCode;

  /// For developers and logs. Do not show it to users.
  final String message;

  /// A neutral sentence that is safe to show the user as is (`error.user_message`), when the answer carried one.
  final String? userMessage;

  /// The same sentence in Hindi (`error.user_message_hi`), when the answer carried one. See [userMessageFor].
  final String? userMessageHi;

  /// The sentence to show the user for a language code or tag (`hi`, `hi-IN`, `en`, …): [userMessageHi] for Hindi
  /// when there is one, else [userMessage]. Null when your backend relayed neither.
  String? userMessageFor(String? language) {
    final l = (language ?? '').toLowerCase();
    final hindi = l == 'hi' || l.startsWith('hi-') || l.startsWith('hi_');
    return (hindi ? userMessageHi : null) ?? userMessage;
  }

  /// A short code the user can read out to support (`error.user_code`), when the answer carried one.
  final String? userCode;

  /// The HTTP status, when known.
  final int? status;

  /// With [TitliGiftErrorCode.giftPriceChanged]: the new price of one gift.
  final double? price;

  /// True when the API says a debit of this send was returned (`"refunded": true`). The answer is then final: give
  /// your user their money back, and a new send needs a new `client_request_id`.
  final bool refunded;

  /// `error.legacy_code`: the older name of this code, when the answer carried one.
  final String? legacyCode;

  /// The send that failed; `request.clientRequestId` is the id to reuse for a retry.
  final TitliGiftRequest? request;

  String? get clientRequestId => request?.clientRequestId;

  /// True when the outcome is not known, so sending again must reuse the same `client_request_id`: no answer was
  /// understood (network, timeout), the send was throttled (429), or the server could not answer (5xx,
  /// `partner_unavailable`). Never true with [refunded]: that answer is final. After a final error a new send
  /// needs a new id; [TitliGifts.send] does both for you.
  bool get retryable {
    if (refunded) return false;
    if (code == TitliGiftErrorCode.unknown || code == TitliGiftErrorCode.rateLimited || code == TitliGiftErrorCode.partnerUnavailable) return true;
    final st = status;
    return st != null && (st == 429 || st >= 500);
  }

  /// Reads the API's error answer as your backend relays it: `{ "error": { "code", "user_message", … } }` or the
  /// inner object alone.
  factory TitliGiftError.fromJson(Object? body, {int? status, TitliGiftRequest? request}) {
    final outer = body is String ? _decode(body) : body;
    if (outer is! Map) {
      return TitliGiftError(code: TitliGiftErrorCode.unknown, message: status == null ? 'The gift was not sent.' : 'The gift was not sent (HTTP $status).', status: status, request: request);
    }
    final e = outer['error'] is Map ? outer['error'] as Map : outer;
    final raw = _s(e['code']) ?? _s(e['error_code']);
    final legacy = _s(e['legacy_code'] ?? e['legacyCode']);
    var code = TitliGiftErrorCode.parse(e['code']);
    if (code == TitliGiftErrorCode.unknown) code = TitliGiftErrorCode.parse(legacy);
    if (code == TitliGiftErrorCode.unknown) code = TitliGiftErrorCode.parse(e['error_code'] ?? e['errorCode']);
    final st = status ?? (e['status'] is int ? e['status'] as int : null);
    return TitliGiftError(
      code: code,
      rawCode: raw,
      message: _s(e['message']) ?? (raw == null ? 'The gift was not sent.' : 'The gift was not sent ($raw).'),
      userMessage: _s(e['user_message'] ?? e['userMessage']),
      userMessageHi: _s(e['user_message_hi'] ?? e['userMessageHi']),
      userCode: _s(e['user_code'] ?? e['userCode']),
      status: st,
      price: _n(e['price'] ?? outer['price']),
      refunded: e['refunded'] == true || outer['refunded'] == true,
      request: request,
      legacyCode: legacy,
    );
  }

  static Object? _decode(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  /// Turns whatever a handler threw into a [TitliGiftError] that carries [request].
  factory TitliGiftError.from(Object error, {TitliGiftRequest? request}) {
    if (error is TitliGiftError) return error.request != null || request == null ? error : error._with(request);
    if (error is Map) return TitliGiftError.fromJson(error, request: request);
    return TitliGiftError(code: TitliGiftErrorCode.unknown, message: error.toString(), request: request);
  }

  TitliGiftError _with(TitliGiftRequest r) => TitliGiftError(
      code: code, rawCode: rawCode, message: message, userMessage: userMessage, userMessageHi: userMessageHi, userCode: userCode, status: status, price: price, refunded: refunded, request: r, legacyCode: legacyCode);

  @override
  String toString() => 'TitliGiftError(${rawCode ?? code.wire}): $message';
}

/// Your backend call for one send. Post `request.toJson()` (plus the call id or stream reference) to your backend
/// and return what you like; throw [TitliGiftError] (or the error answer as a `Map`) when it was refused.
typedef TitliSendGiftHandler = Future<Object?> Function(TitliGiftRequest request);

/// Gifts of one call or live stream: `call.gifts`.
///
/// ```dart
/// call.gifts.setCatalog(jsonFromMyBackend);              // GET /v1/gifts, relayed by your backend
/// call.gifts.onSendGift = (req) => myBackend.sendGift(callId, req.toJson());
/// await call.gifts.send(call.gifts.gifts.first, count: 1);
/// ```
class TitliGifts extends ChangeNotifier {
  TitliGifts({Object? catalog, TitliSendGiftHandler? onSendGift}) : _onSendGift = onSendGift {
    _set(catalog);
  }

  /// Most gifts in one send when the gift list carries no `max_count`.
  static const int defaultMaxCount = 99;

  TitliGiftCatalog? _catalog;
  TitliSendGiftHandler? _onSendGift;
  TitliGiftRequest? _lastRequest;
  TitliGiftError? _lastError;
  TitliGiftRequest? _kept; // a send whose outcome is not known yet: the same gift and count reuse its id
  bool _needsReload = false;
  bool _sessionEnded = false;
  int _sending = 0;
  bool _disposed = false;

  static TitliGiftCatalog? _toCatalog(Object? c) => c is TitliGiftCatalog ? c : TitliGiftCatalog.tryParse(c);

  /// The list given with [setCatalog], or null.
  TitliGiftCatalog? get catalog => _catalog;

  /// True when the catalog says gifts are on and it has at least one gift to show.
  bool get enabled => (_catalog?.enabled ?? false) && gifts.isNotEmpty;

  /// The gifts to show (never the hidden ones), with your prices.
  List<TitliGift> get gifts => _catalog?.visibleGifts ?? const [];
  String? get version => _catalog?.version;
  String? get currency => _catalog?.currency;

  /// Most gifts in one send: `max_count` of the gift list, or [defaultMaxCount] (99) when the list has none.
  int get maxCount => _catalog?.maxCount ?? defaultMaxCount;

  /// The app's own backend call. Without it nothing can be sent and the prebuilt gift button stays hidden.
  TitliSendGiftHandler? get onSendGift => _onSendGift;
  set onSendGift(TitliSendGiftHandler? handler) {
    _onSendGift = handler;
    _notify();
  }

  /// True when gifts can be offered: [enabled], an [onSendGift] handler, and the call or live has not ended.
  bool get canSend => enabled && _onSendGift != null && !_sessionEnded;

  /// True once the call or live has ended: [send] then refuses with [TitliGiftErrorCode.giftNotInSession].
  bool get sessionEnded => _sessionEnded;

  /// Marks the call or live as ended. `TitliCall` calls this for you; call it yourself only when you use
  /// [TitliGifts] without a `TitliCall`.
  void endSession() {
    if (_sessionEnded) return;
    _sessionEnded = true;
    _notify();
  }

  /// True after a send failed because the gift is gone or its price changed, or after [applyBrief] saw another
  /// `version`: fetch the list again and call [setCatalog].
  bool get needsReload => _needsReload;

  /// True while a send is waiting for your backend.
  bool get sending => _sending > 0;

  /// The most recent send (also after it succeeded), with its `clientRequestId`.
  TitliGiftRequest? get lastRequest => _lastRequest;

  /// The error of the most recent send, or null when it went through.
  TitliGiftError? get lastError => _lastError;

  /// A send whose outcome is not known yet (answered `pending`, or failed without a final answer). Sending the same
  /// gift and count again reuses its `clientRequestId`, so it is the same gift and is never charged twice.
  TitliGiftRequest? get pendingRequest => _kept;

  /// Forgets [pendingRequest]: the next send is a new gift with a new `client_request_id`. Call it when your backend
  /// told the app how the pending send ended (`gift.sent` or `gift.failed`).
  void clearPending() {
    if (_kept == null) return;
    _kept = null;
    _notify();
  }

  /// Tells the controller that a gift of this user has arrived (its `gift` live event). Drops [pendingRequest] when
  /// it is for [giftId]. `TitliCall` calls this in a 1:1 call.
  void confirmDelivered(String giftId) {
    if (_kept?.giftId == giftId) clearPending();
  }

  /// Any gift of the catalog by id (hidden ones too), or null.
  TitliGift? find(String giftId) {
    for (final g in _catalog?.gifts ?? const <TitliGift>[]) {
      if (g.giftId == giftId) return g;
    }
    return null;
  }

  /// Sets the gift list: a [TitliGiftCatalog], the JSON map or string from your backend, or null to clear it.
  ///
  /// The short `{ "enabled", "version" }` object of a call-create or stream-join answer has no list: it is handed
  /// to [applyBrief], so the list you hold is kept.
  void setCatalog(Object? catalog) {
    _set(catalog);
    _notify();
  }

  void _set(Object? catalog) {
    final c = _toCatalog(catalog);
    if (c != null && !c.hasList) {
      _brief(c);
      return;
    }
    _catalog = c;
    _needsReload = false;
  }

  /// True when [brief] (the `gifts: { enabled, version }` of a call-create or stream-join answer, or any catalog)
  /// names another `version` than the list held here. Changes nothing.
  bool isStale(Object? brief) {
    final v = _toCatalog(brief)?.version;
    return v != null && (v != _catalog?.version || !(_catalog?.hasList ?? false));
  }

  /// Applies the short `{ "enabled", "version" }` object: sets [enabled] from it and [needsReload] when the
  /// `version` differs. The list is never dropped. Returns true when the list should be fetched again.
  bool applyBrief(Object? brief) {
    final c = _toCatalog(brief);
    if (c == null) return _needsReload;
    _brief(c);
    _notify();
    return _needsReload;
  }

  void _brief(TitliGiftCatalog c) {
    final stale = isStale(c);
    final cur = _catalog;
    _catalog = cur == null
        ? TitliGiftCatalog(enabled: c.enabled, hasList: false)
        : TitliGiftCatalog(enabled: c.enabled, version: cur.version, currency: cur.currency, gifts: cur.gifts, maxCount: cur.maxCount, hasList: cur.hasList);
    if (stale || (c.enabled && !_catalog!.hasList)) _needsReload = true;
  }

  // After gift_price_changed: the list shows the new price at once, and the next send carries it as expected_price.
  void _applyPrice(String giftId, double price) {
    final cur = _catalog;
    if (cur == null || price <= 0) return;
    final next = [
      for (final g in cur.gifts)
        g.giftId == giftId
            ? TitliGift(giftId: g.giftId, name: g.name, iconUrl: g.iconUrl, animationUrl: g.animationUrl, category: g.category, price: price, currency: g.currency, hidden: g.hidden)
            : g,
    ];
    _catalog = TitliGiftCatalog(enabled: cur.enabled, version: cur.version, currency: cur.currency, gifts: List.unmodifiable(next), maxCount: cur.maxCount, hasList: cur.hasList);
  }

  /// True when [result] (what your [onSendGift] handler returned) says the send is still `pending` (HTTP 202):
  /// a map, or a JSON string of one, with `"status": "pending"`.
  static bool isPendingResult(Object? result) {
    Object? o = result;
    if (o is String && o.startsWith('{')) {
      try {
        o = jsonDecode(o);
      } catch (_) {
        return false;
      }
    }
    return o is Map && o['status'] == 'pending';
  }

  /// Sends [count] of [gift] through [onSendGift] and returns what the handler returned.
  ///
  /// Each send gets a new `client_request_id` (a UUID). While the outcome of a send is not known, sending the same
  /// gift and count again reuses its id, so the gift can never be charged twice: after a failure without a final
  /// answer ([TitliGiftError.retryable]: network, timeout, 429, 5xx), and after a result with
  /// `"status": "pending"` (see [pendingRequest], [clearPending]). An error with [TitliGiftError.refunded], or
  /// any other refusal, is final: the next send is a new gift. Pass [clientRequestId] to choose the id yourself.
  ///
  /// After the call or live has ended nothing is sent: [TitliGiftErrorCode.giftNotInSession].
  ///
  /// Throws [TitliGiftError].
  Future<Object?> send(TitliGift gift, {int count = 1, String? clientRequestId}) async {
    if (_sessionEnded) {
      throw const TitliGiftError(code: TitliGiftErrorCode.giftNotInSession, rawCode: 'gift_not_in_session', message: 'The call or live has ended: a gift can only be sent during the session.');
    }
    final handler = _onSendGift;
    if (handler == null) {
      throw const TitliGiftError(code: TitliGiftErrorCode.giftsDisabled, message: 'No onSendGift handler is set: gifts are sent by your own backend. Set call.gifts.onSendGift.');
    }
    if (!enabled) {
      throw const TitliGiftError(code: TitliGiftErrorCode.giftsDisabled, message: 'Gifts are not enabled: call call.gifts.setCatalog with the gift list from your backend (enabled: true and at least one gift).');
    }
    if (count < 1 || count > maxCount) {
      throw TitliGiftError(code: TitliGiftErrorCode.invalidRequest, message: 'count must be a whole number from 1 to $maxCount');
    }
    final kept = _kept;
    final reuse = kept != null && kept.giftId == gift.giftId && kept.count == count;
    final request = TitliGiftRequest(gift: gift, count: count, clientRequestId: clientRequestId ?? (reuse ? kept.clientRequestId : newClientRequestId()));
    _lastRequest = request;
    _lastError = null;
    _sending++;
    _notify();
    try {
      final result = await handler(request);
      _sending--;
      _settle(request, keep: isPendingResult(result));
      _notify();
      return result;
    } catch (e) {
      final err = TitliGiftError.from(e, request: request);
      _sending--;
      if (identical(_lastRequest, request)) _lastError = err;
      _settle(request, keep: err.retryable);
      if (err.code == TitliGiftErrorCode.giftUnavailable || err.code == TitliGiftErrorCode.giftPriceChanged) _needsReload = true;
      if (err.code == TitliGiftErrorCode.giftPriceChanged && err.price != null) _applyPrice(request.giftId, err.price!);
      _notify();
      throw err;
    }
  }

  // The id of [request] stays in use while its outcome is open; a final answer for that id releases it.
  void _settle(TitliGiftRequest request, {required bool keep}) {
    if (keep) {
      _kept = request;
    } else if (_kept?.clientRequestId == request.clientRequestId) {
      _kept = null;
    }
  }

  static final Random _random = Random.secure();

  /// A new random id for one send (UUID v4).
  static String newClientRequestId() {
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A price as text: `₹150`, `₹12.5`, `$1.62`, `$2.00`, `$0.010811`, `12 EUR`. INR: up to 4 decimals, no trailing
/// zeros. USD: up to 6 decimals when the price needs them, never fewer than 2.
String titliFormatGiftPrice(num price, String currency) {
  final cur = currency.toUpperCase();
  final usd = cur == 'USD';
  var t = price.toStringAsFixed(usd ? 6 : (cur == 'INR' ? 4 : 2));
  if (usd) {
    t = t.replaceFirst(RegExp(r'0{1,4}$'), '');
  } else if (t.contains('.')) {
    t = t.replaceFirst(RegExp(r'\.?0+$'), '');
  }
  if (cur == 'INR') return '₹$t';
  if (usd) return '\$$t';
  return cur.isEmpty ? t : '$t $cur';
}

/// Texts of the gift button and sheet on the prebuilt screen. Pass your own values to override any of them.
@immutable
class TitliGiftStrings {
  const TitliGiftStrings({
    this.gifts = 'Gifts',
    this.send = 'Send',
    this.sending = 'Sending…',
    this.failed = 'This gift could not be sent. Please try again.',
    this.fewer = 'Fewer',
    this.more = 'More',
    this.close = 'Close',
    this.youSent = _youSent,
    this.total = _total,
  });

  /// The button's label and the sheet's title.
  final String gifts;
  final String send;
  final String sending;

  /// Shown when an error carries no `userMessage`.
  final String failed;
  final String fewer;
  final String more;
  final String close;

  /// The toast after the user's own gift in a call.
  final String Function(int count, String gift) youSent;

  /// The Send button with the total price, e.g. "Send · ₹300".
  final String Function(String send, String price) total;

  static String _youSent(int count, String gift) => 'You sent $count x ${gift.isEmpty ? 'Gift' : gift}';
  static String _total(String send, String price) => '$send · $price';
}
