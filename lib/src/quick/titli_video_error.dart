import 'dart:convert';

import 'package:flutter/foundation.dart';

/// An error from the Titli Video SDK API in Quick mode (and from [TitliVideo] itself).
///
/// Show [userMessage] (or [userMessageFor] the app's language) to your user as is. [message] is for developers and
/// logs. [errorCode] is the stable upper-case code (`APP_KEY_INVALID`, `QUICK_MODE_OFF`, `APP_NOT_ALLOWED`,
/// `QUICK_DAILY_CAP_REACHED`, `END_USER_DAILY_LIMIT`, `FORBIDDEN`, `RATE_LIMITED`, …) and [userCode] the short code
/// a user can read out to your support (`AK-401`, …).
///
/// Errors raised on the device carry these codes: `NOT_INITIALIZED` (call `TitliVideo.init` first),
/// `INVALID_USER_ID` (the user id does not match `^[A-Za-z0-9_.:@-]{1,128}$`), `NETWORK_ERROR` (no answer, the
/// request may be retried) and `BAD_RESPONSE` (an answer the SDK could not read).
@immutable
class TitliVideoError implements Exception {
  const TitliVideoError({
    required this.errorCode,
    required this.message,
    this.code,
    this.userCode,
    this.userMessage,
    this.userMessageHi,
    this.httpStatus,
    this.docsUrl,
    this.retryAfter,
    this.details,
  });

  /// Stable upper-case code (`error.error_code`), for example `APP_KEY_INVALID`.
  final String errorCode;

  /// The lower-case `error.code` of the answer (for example `unauthorized`), when there is one.
  final String? code;

  /// Short code the user can read out to support (`error.user_code`, for example `AK-401`).
  final String? userCode;

  /// A neutral sentence that is safe to show the user as is (`error.user_message`).
  final String? userMessage;

  /// The same sentence in Hindi (`error.user_message_hi`).
  final String? userMessageHi;

  /// For developers and logs. Do not show it to users.
  final String message;

  /// The HTTP status, or null when no answer arrived.
  final int? httpStatus;

  /// Where the docs explain this error (`error.docs_url`).
  final String? docsUrl;

  /// With HTTP 429: how long to wait before trying again (`Retry-After`).
  final Duration? retryAfter;

  /// The whole `error` object of the answer, for fields not listed here (for example the new `price` of a gift).
  final Map<String, dynamic>? details;

  /// The sentence to show for a language code or tag (`hi`, `hi-IN`, `en`, …): [userMessageHi] for Hindi when there
  /// is one, else [userMessage].
  String? userMessageFor(String? language) {
    final l = (language ?? '').toLowerCase();
    final hindi = l == 'hi' || l.startsWith('hi-') || l.startsWith('hi_');
    return (hindi ? userMessageHi : null) ?? userMessage;
  }

  /// True when trying the same request again later can succeed (no answer, 429 or 5xx).
  bool get retryable {
    final s = httpStatus;
    return s == null ? errorCode == 'NETWORK_ERROR' : (s == 429 || s >= 500);
  }

  /// Reads the API's error envelope `{ "error": { code, message, error_code, user_code, user_message,
  /// user_message_hi, docs_url } }` (or the inner object alone, or a JSON string of either).
  factory TitliVideoError.fromResponse(int status, Object? body, {Duration? retryAfter}) {
    Object? o = body;
    if (o is String) {
      try {
        o = o.isEmpty ? null : jsonDecode(o);
      } catch (_) {
        o = null;
      }
    }
    final Map? outer = o is Map ? o : null;
    final Map? e = outer == null ? null : (outer['error'] is Map ? outer['error'] as Map : outer);
    String? s(Object? v) => v is String && v.isNotEmpty ? v : null;
    final code = s(e?['code']);
    final errorCode = s(e?['error_code']) ?? (code?.toUpperCase()) ?? 'HTTP_$status';
    return TitliVideoError(
      errorCode: errorCode,
      code: code,
      userCode: s(e?['user_code']),
      userMessage: s(e?['user_message']),
      userMessageHi: s(e?['user_message_hi']),
      message: s(e?['message']) ?? 'The request failed (HTTP $status).',
      httpStatus: status,
      docsUrl: s(e?['docs_url']),
      retryAfter: retryAfter,
      details: e == null ? null : Map<String, dynamic>.from(e),
    );
  }

  /// No answer arrived (offline, timeout, DNS, TLS).
  factory TitliVideoError.network(Object cause) => TitliVideoError(
        errorCode: 'NETWORK_ERROR',
        message: 'No answer from the Titli Video SDK API: $cause',
        userMessage: 'Could not connect. Check your internet connection and try again.',
      );

  /// The answer was not the JSON the SDK expected.
  factory TitliVideoError.badResponse(int status, String what) => TitliVideoError(
        errorCode: 'BAD_RESPONSE',
        message: 'Unexpected answer from the Titli Video SDK API (HTTP $status): $what',
        userMessage: 'Something went wrong. Please try again.',
        httpStatus: status,
      );

  @override
  String toString() => 'TitliVideoError($errorCode${userCode == null ? '' : ' $userCode'}${httpStatus == null ? '' : ', HTTP $httpStatus'}): $message';
}
