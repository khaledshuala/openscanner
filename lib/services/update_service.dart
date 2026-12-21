import 'dart:convert';
import 'dart:io';

import '../core/result.dart';

class UpdateInfo {
  const UpdateInfo({required this.version, required this.apkUrl, required this.size, required this.notes});
  final String version;
  final String apkUrl;
  final int size;
  final String notes;
}

/// Compares dotted versions ("1.10.0" > "1.9.2"). Non-numeric parts count as 0.
int compareVersions(String a, String b) {
  List<int> parse(String v) =>
      v.replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[.+-]')).take(3).map((p) => int.tryParse(p) ?? 0).toList();
  final x = parse(a), y = parse(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// Picks the best APK from a GitHub release JSON for an arm64 phone.
UpdateInfo? parseRelease(Object? json) {
  if (json is! Map) return null;
  final tag = json['tag_name'];
  final assets = json['assets'];
  if (tag is! String || assets is! List) return null;
  Map? pick(bool Function(String) test) {
    for (final a in assets) {
      if (a is Map && a['name'] is String && test((a['name'] as String).toLowerCase())) return a;
    }
    return null;
  }

  final asset = pick((n) => n.endsWith('.apk') && n.contains('arm64')) ??
      pick((n) => n.endsWith('.apk') && !n.contains('universal') && !n.contains('x86') && !n.contains('armeabi')) ??
      pick((n) => n.endsWith('.apk'));
  if (asset == null || asset['browser_download_url'] is! String) return null;
  final url = asset['browser_download_url'] as String;
  if (!url.startsWith('https://')) return null;
  return UpdateInfo(
    version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
    apkUrl: url,
    size: asset['size'] is int ? asset['size'] as int : 0,
    notes: json['body'] is String ? json['body'] as String : '',
  );
}

/// Checks GitHub Releases and downloads the APK.
class UpdateService {
  UpdateService({required this.repo, required this.cacheDir});
  final String repo; // "owner/name"
  final Directory cacheDir;

  HttpClient _client() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = 'OpenScanner-Updater';

  /// Returns the newer release, or null when already up to date.
  Future<Result<UpdateInfo?>> check(String currentVersion) => guard(
        ErrorCode.networkTimeout,
        'تعذّر فحص التحديثات. تأكد من الاتصال بالإنترنت.',
        () async {
          final client = _client();
          try {
            final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$repo/releases/latest'));
            req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
            final res = await req.close().timeout(const Duration(seconds: 20));
            if (res.statusCode == 404) return null; // no releases yet
            if (res.statusCode != 200) {
              throw AppErrorException(AppError(ErrorCode.networkTimeout, 'خادم التحديثات لا يستجيب الآن.',
                  {'status': res.statusCode}));
            }
            final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 20));
            final info = parseRelease(jsonDecode(body));
            if (info == null) return null;
            return compareVersions(info.version, currentVersion) > 0 ? info : null;
          } finally {
            client.close(force: true);
          }
        },
      );

  /// Downloads to cache/updates/. Partial files never get installed.
  Future<Result<File>> download(UpdateInfo info, void Function(double progress) onProgress) => guard(
        ErrorCode.networkTimeout,
        'انقطع التنزيل. حاول مرة أخرى.',
        () async {
          final dir = Directory('${cacheDir.path}/updates');
          if (await dir.exists()) await dir.delete(recursive: true);
          await dir.create(recursive: true);
          final target = File('${dir.path}/OpenScanner-${info.version}.apk');
          final part = File('${target.path}.part');
          final client = _client();
          try {
            final res = await (await client.getUrl(Uri.parse(info.apkUrl))).close();
            if (res.statusCode != 200) {
              throw AppErrorException(
                  AppError(ErrorCode.networkTimeout, 'تعذّر تنزيل التحديث.', {'status': res.statusCode}));
            }
            final total = res.contentLength > 0 ? res.contentLength : info.size;
            final sink = part.openWrite();
            var got = 0;
            await for (final chunk in res.timeout(const Duration(seconds: 30))) {
              sink.add(chunk);
              got += chunk.length;
              if (total > 0) onProgress(got / total);
            }
            await sink.close();
            if (info.size > 0 && got != info.size) {
              throw AppErrorException(AppError(ErrorCode.networkTimeout, 'الملف المنزّل ناقص. حاول مرة أخرى.',
                  {'got': got, 'want': info.size}));
            }
            await part.rename(target.path);
            return target;
          } finally {
            client.close(force: true);
          }
        },
      );
}
