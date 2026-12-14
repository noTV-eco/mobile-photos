import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

const vault = FlutterSecureStorage();
const task = 'dev.noemt.photos.backup';
final prefs = SharedPreferencesAsync();

String serverOrigin(String value) {
  final uri = Uri.parse(value.trim());
  if (uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !['', '/'].contains(uri.path)) {
    throw const FormatException();
  }
  return uri.origin;
}

class Photos {
  final String origin, key;
  Photos(this.origin, this.key);
  Map<String, String> get headers => {'x-api-key': key};
  String url(String path) => '$origin/api/$path';
  static Future<Photos?> read() async {
    final value = await vault.read(key: 'connection');
    if (value == null) return null;
    final pair = jsonDecode(value);
    return Photos(serverOrigin(pair[0]), pair[1]);
  }

  Future<Map<String, dynamic>> call(String path, [Object? payload]) async {
    final request =
        http.Request(payload == null ? 'GET' : 'POST', Uri.parse(url(path)))
          ..followRedirects = false
          ..headers.addAll(headers);
    if (payload != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(payload);
    }
    final response = await http.Response.fromStream(
      await request.send().timeout(const Duration(seconds: 30)),
    );
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<void> backup(void Function(int) progress) async {
    if (await prefs.getBool('wifi') ?? true) {
      final networks = await Connectivity().checkConnectivity();
      if (!networks.contains(ConnectivityResult.wifi)) {
        throw const SocketException('Wi-Fi');
      }
    }
    final status = await call('photos/status');
    if (status['connected'] != true || status['blocked'] == true) {
      throw StateError('Storage offline');
    }
    final ids = await prefs.getStringList('albums') ?? [];
    final albums = await PhotoManager.getAssetPathList(
      type: RequestType.common,
    );
    var count = 0;
    final seen = <String>{};
    for (final album in albums.where((a) => ids.contains(a.id))) {
      for (int page = 0; ; page++) {
        final batch = await album.getAssetListPaged(page: page, size: 40);
        if (batch.isEmpty) break;
        for (final asset in batch) {
          if (!seen.add(asset.id)) continue;
          if ((await Photos.read())?.key != key) return;
          final file = await asset.originFile;
          if (file == null) throw StateError('Original unavailable');
          final digest = (await sha1.bind(file.openRead()).first).toString();
          final response = await call('assets/bulk-upload-check', {
            'assets': [
              {'id': asset.id, 'checksum': digest},
            ],
          });
          if (response['results'][0]['action'] == 'accept') {
            final upload =
                http.MultipartRequest('POST', Uri.parse(url('assets')))
                  ..followRedirects = false
                  ..headers.addAll(headers)
                  ..headers['x-immich-checksum'] = digest;
            upload.fields.addAll({
              'deviceId': Platform.operatingSystem,
              'deviceAssetId': asset.id,
              'fileCreatedAt': asset.createDateTime.toUtc().toIso8601String(),
              'fileModifiedAt': asset.modifiedDateTime
                  .toUtc()
                  .toIso8601String(),
            });
            upload.files.add(
              await http.MultipartFile.fromPath('assetData', file.path),
            );
            final result = await upload.send().timeout(
              const Duration(minutes: 30),
            );
            await result.stream.drain<void>();
            if (result.statusCode != 201) {
              throw HttpException('HTTP ${result.statusCode}');
            }
          }
          progress(++count);
        }
      }
    }
  }
}

@pragma('vm:entry-point')
void background() {
  Workmanager().executeTask((_, _) async {
    try {
      if (await prefs.getBool('auto') != true) return true;
      final api = await Photos.read();
      if (api != null) await api.backup((_) {});
      return true;
    } catch (_) {
      return false;
    }
  });
}
