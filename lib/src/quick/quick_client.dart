import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'identity.dart';
import 'titli_video_error.dart';

/// Version of this SDK, sent as `X-Titli-SDK: flutter/<version>`.
const String titliVideoSdkVersion = '0.2.0';

/// The production API.
const String titliDefaultApiBase = 'https://api-videosdk.titliapp.com';

final RegExp _userIdPattern = RegExp(r'^[A-Za-z0-9_.:@-]{1,128}$');

/// True when [userId] is a valid `X-Titli-User`: 1 to 128 of `A-Z a-z 0-9 _ . : @ -`.
bool isValidTitliUserId(String userId) => _userIdPattern.hasMatch(userId);

/// The HTTP client of Quick mode: every request carries the App Key and the `X-Titli-*` headers, never an
/// `Authorization` header. Used by [TitliVideo]; create your own only for tests or advanced use.
///
/// Retries: a 429 is repeated after `Retry-After` (at most [maxRetryAfter]), a 5xx or no answer after 1 s, 2 s and
/// 4 s; any other 4xx is never repeated.
class TitliQuickClient {
  TitliQuickClient({
    required this.appKey,
    required String userId,
    this.userName,
    String apiBase = titliDefaultApiBase,
    String? deviceId,
    http.Client? httpClient,
    TitliClientIdentity? identity,
    this.maxRetries = 3,
    this.maxRetryAfter = const Duration(seconds: 30),
    this.timeout = const Duration(seconds: 20),
    Future<void> Function(Duration)? sleep,
  })  : apiBase = apiBase.replaceAll(RegExp(r'/+$'), ''),
        _userId = userId,
        _deviceId = deviceId,
        _identity = identity,
        _http = httpClient ?? http.Client(),
        _sleep = sleep ?? ((d) => Future<void>.delayed(d)) {
    if (!isValidTitliUserId(userId)) throw _badUser(userId);
  }

  /// The publishable App Key (`tak_…`).
  final String appKey;

  /// `https://api-videosdk.titliapp.com` unless you chose another (`https://dev-api-videosdk.titliapp.com` for DEV).
  final String apiBase;

  /// The display name sent when the SDK joins a call or live for this user.
  String? userName;
  final int maxRetries;
  final Duration maxRetryAfter;
  final Duration timeout;

  String _userId;
  final String? _deviceId;
  TitliClientIdentity? _identity;
  Future<TitliClientIdentity>? _resolving;
  final http.Client _http;
  final Future<void> Function(Duration) _sleep;

  /// Your app's id of the signed-in user (`X-Titli-User`).
  String get userId => _userId;

  /// Switches the signed-in user. Calls already connected are not touched.
  void setUser(String userId, [String? userName]) {
    if (!isValidTitliUserId(userId)) throw _badUser(userId);
    _userId = userId;
    this.userName = userName;
  }

  static TitliVideoError _badUser(String id) => TitliVideoError(
        errorCode: 'INVALID_USER_ID',
        message: 'userId "$id" is not valid: use 1 to 128 of A-Z a-z 0-9 _ . : @ -',
      );

  /// The platform, package name / bundle ID, certificate and device id this client sends.
  Future<TitliClientIdentity> identity() {
    final known = _identity;
    if (known != null) return Future.value(known);
    return _resolving ??= resolveTitliIdentity(deviceId: _deviceId).then((v) => _identity = v);
  }

  /// The headers of every request (without `Content-Type`).
  Future<Map<String, String>> headers() async {
    final id = await identity();
    return {
      'X-Titli-App-Key': appKey,
      'X-Titli-User': _userId,
      'X-Titli-Platform': id.platform,
      if (id.platform != 'web' && id.appId != null) 'X-Titli-App': id.appId!,
      if (id.platform == 'android' && id.appCert != null) 'X-Titli-App-Cert': id.appCert!,
      'X-Titli-Device': id.deviceId,
      'X-Titli-SDK': 'flutter/$titliVideoSdkVersion',
      'Accept': 'application/json',
    };
  }

  Future<Map<String, dynamic>> get(String path, {Map<String, Object?>? query}) => send('GET', path, query: query);
  Future<Map<String, dynamic>> post(String path, [Map<String, Object?>? body]) => send('POST', path, body: body ?? const {});
  Future<Map<String, dynamic>> put(String path, [Map<String, Object?>? body]) => send('PUT', path, body: body ?? const {});

  /// Sends one request to `apiBase + path` and returns the JSON answer (an empty map for an empty body). Null
  /// values in [query] and [body] are left out. Throws [TitliVideoError].
  Future<Map<String, dynamic>> send(String method, String path, {Map<String, Object?>? query, Map<String, Object?>? body}) async {
    final r = await sendRaw(method, path, query: query, body: body);
    return r.body;
  }

  /// Like [send], also returning the HTTP status (a gift send answers 201, 200 or 202).
  Future<({int status, Map<String, dynamic> body})> sendRaw(String method, String path, {Map<String, Object?>? query, Map<String, Object?>? body}) async {
    final q = <String, String>{
      for (final e in (query ?? const <String, Object?>{}).entries)
        if (e.value != null) e.key: '${e.value}',
    };
    final uri = Uri.parse('$apiBase$path').replace(queryParameters: q.isEmpty ? null : q);
    final payload = body == null ? null : jsonEncode({for (final e in body.entries) if (e.value != null) e.key: e.value});
    final h = await headers();
    if (payload != null) h['Content-Type'] = 'application/json';
    var attempt = 0;
    while (true) {
      http.Response res;
      try {
        final req = http.Request(method, uri)..headers.addAll(h);
        if (payload != null) req.body = payload;
        res = await http.Response.fromStream(await _http.send(req).timeout(timeout)).timeout(timeout);
      } catch (e) {
        if (attempt < maxRetries) {
          await _sleep(Duration(seconds: 1 << attempt));
          attempt++;
          continue;
        }
        throw TitliVideoError.network(e);
      }
      final status = res.statusCode;
      if (status >= 200 && status < 300) {
        if (res.body.trim().isEmpty) return (status: status, body: <String, dynamic>{});
        try {
          final o = jsonDecode(res.body);
          if (o is Map) return (status: status, body: Map<String, dynamic>.from(o));
          return (status: status, body: <String, dynamic>{'data': o});
        } catch (_) {
          throw TitliVideoError.badResponse(status, 'not JSON');
        }
      }
      final retryAfter = _retryAfter(res.headers['retry-after']);
      if (attempt < maxRetries && (status == 429 || status >= 500)) {
        var wait = status == 429 ? (retryAfter ?? Duration(seconds: 1 << attempt)) : Duration(seconds: 1 << attempt);
        if (wait > maxRetryAfter) {
          throw TitliVideoError.fromResponse(status, res.body, retryAfter: retryAfter);
        }
        await _sleep(wait);
        attempt++;
        continue;
      }
      throw TitliVideoError.fromResponse(status, res.body, retryAfter: retryAfter);
    }
  }

  static Duration? _retryAfter(String? v) {
    if (v == null) return null;
    final s = int.tryParse(v.trim());
    if (s != null) return Duration(seconds: s < 0 ? 0 : s);
    try {
      final at = _HttpDate.parse(v.trim());
      final d = at.difference(DateTime.now().toUtc());
      return d.isNegative ? Duration.zero : d;
    } catch (_) {
      return null;
    }
  }

  /// Closes the HTTP client.
  void close() => _http.close();
}

/// Minimal RFC 1123 date parser for `Retry-After` (web-safe: no dart:io).
class _HttpDate {
  static const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

  /// `Wed, 21 Oct 2015 07:28:00 GMT`.
  static DateTime parse(String v) {
    final m = RegExp(r'(\d{1,2}) ([A-Za-z]{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2})').firstMatch(v);
    if (m == null) throw FormatException('not an HTTP date: $v');
    final month = _months.indexOf(m.group(2)!.toLowerCase()) + 1;
    if (month == 0) throw FormatException('not an HTTP date: $v');
    return DateTime.utc(int.parse(m.group(3)!), month, int.parse(m.group(1)!), int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!));
  }
}
