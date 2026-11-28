import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'identity.dart';

String? _memory;

Future<TitliAppInfo?> readAppInfo() async {
  try {
    final info = await PackageInfo.fromPlatform();
    return TitliAppInfo(info.packageName.isEmpty ? null : info.packageName, info.buildSignature.isEmpty ? null : info.buildSignature);
  } catch (e) {
    debugPrint('titli_video_sdk: package name not readable ($e)');
    return null;
  }
}

// The device id is kept in a small file in the app's private storage when the SDK can find it without a plugin:
// the app's data directory on Android, Library/Application Support in the iOS sandbox. Otherwise it lives in memory
// for this run (pass `deviceId` to TitliVideo.init to keep your own).
File? _file(String? appId) {
  try {
    if (Platform.isAndroid && appId != null) return File('/data/data/$appId/files/titli_video_device_id');
    if (Platform.isIOS) {
      final home = Platform.environment['HOME'];
      if (home != null && home.isNotEmpty) return File('$home/Library/Application Support/titli_video_device_id');
    }
  } catch (_) {}
  return null;
}

Future<String?> readDeviceId(String? appId) async {
  if (_memory != null) return _memory;
  try {
    final f = _file(appId);
    if (f != null && await f.exists()) {
      final v = (await f.readAsString()).trim();
      if (v.isNotEmpty) return _memory = v;
    }
  } catch (_) {}
  return null;
}

Future<void> writeDeviceId(String? appId, String id) async {
  _memory = id;
  try {
    final f = _file(appId);
    if (f == null) return;
    await f.parent.create(recursive: true);
    await f.writeAsString(id, flush: true);
  } catch (_) {}
}
