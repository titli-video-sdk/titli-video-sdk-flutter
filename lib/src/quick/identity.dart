import 'dart:math';

import 'package:flutter/foundation.dart';

import 'identity_store_stub.dart'
    if (dart.library.io) 'identity_store_io.dart'
    if (dart.library.js_interop) 'identity_store_web.dart' as store;

/// What the app tells the API about itself in Quick mode (the `X-Titli-*` headers other than the key and user).
@immutable
class TitliClientIdentity {
  const TitliClientIdentity({required this.platform, required this.deviceId, this.appId, this.appCert});

  /// `android`, `ios` or `web` (`X-Titli-Platform`).
  final String platform;

  /// Android package name or iOS bundle ID (`X-Titli-App`). Null on web: the browser sends `Origin`.
  final String? appId;

  /// Android only: SHA-256 of the signing certificate, upper-case hex with colons (`X-Titli-App-Cert`).
  final String? appCert;

  /// A random id of this install (`X-Titli-Device`).
  final String deviceId;
}

/// `X-Titli-Platform` for the running app. Desktop and anything else report as the closest mobile platform the
/// API knows (`ios` for Apple platforms, else `android`); Quick mode is meant for Android, iOS and web apps.
String titliPlatformName() {
  if (kIsWeb) return 'web';
  switch (defaultTargetPlatform) {
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
      return 'ios';
    default:
      return 'android';
  }
}

/// Upper-case hex with a colon between bytes: `AB:CD:…`. Returns null for anything that is not 32 bytes of hex.
String? titliFormatCertSha256(String? hex) {
  if (hex == null) return null;
  final clean = hex.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
  if (clean.length != 64) return null;
  return [for (var i = 0; i < 64; i += 2) clean.substring(i, i + 2)].join(':');
}

final Random _random = Random.secure();

/// A random UUID v4.
String titliUuidV4() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Reads the package name / bundle ID and signing certificate from the platform and the install's device id from
/// local storage (it is created and stored on first use). [deviceId] overrides the stored one.
Future<TitliClientIdentity> resolveTitliIdentity({String? deviceId}) async {
  final platform = titliPlatformName();
  final app = platform == 'web' ? null : await store.readAppInfo();
  var id = deviceId;
  if (id == null || id.isEmpty) {
    id = await store.readDeviceId(app?.appId);
    if (id == null || id.isEmpty) {
      id = titliUuidV4();
      await store.writeDeviceId(app?.appId, id);
    }
  }
  return TitliClientIdentity(
    platform: platform,
    deviceId: id,
    appId: app?.appId,
    appCert: platform == 'android' ? titliFormatCertSha256(app?.certSha256) : null,
  );
}

/// The package name / bundle ID and Android signing certificate of the running app.
class TitliAppInfo {
  const TitliAppInfo(this.appId, this.certSha256);
  final String? appId;
  final String? certSha256;
}
