import 'identity.dart';

String? _memory;

Future<TitliAppInfo?> readAppInfo() async => null;
Future<String?> readDeviceId(String? appId) async => _memory;
Future<void> writeDeviceId(String? appId, String id) async => _memory = id;
