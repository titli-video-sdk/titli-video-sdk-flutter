import 'package:web/web.dart' as web;

import 'identity.dart';

const _key = 'titli_video_device_id';
String? _memory;

Future<TitliAppInfo?> readAppInfo() async => null; // on web the browser's Origin identifies the app

Future<String?> readDeviceId(String? appId) async {
  try {
    return web.window.localStorage.getItem(_key) ?? _memory;
  } catch (_) {
    return _memory; // storage blocked (private window, sandboxed frame)
  }
}

Future<void> writeDeviceId(String? appId, String id) async {
  _memory = id;
  try {
    web.window.localStorage.setItem(_key, id);
  } catch (_) {}
}
