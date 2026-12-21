import 'package:flutter_test/flutter_test.dart';
import 'package:openscanner/services/update_service.dart';

void main() {
  test('compareVersions', () {
    expect(compareVersions('1.1.0', '1.0.0'), 1);
    expect(compareVersions('v1.10.0', '1.9.9'), 1);
    expect(compareVersions('1.0.0', '1.0.0+5'), 0);
    expect(compareVersions('1.0', '1.0.1'), -1);
  });

  Map<String, Object?> asset(String name, [int size = 10]) =>
      {'name': name, 'size': size, 'browser_download_url': 'https://github.com/x/releases/download/$name'};

  test('parseRelease prefers the arm64 APK', () {
    final info = parseRelease({
      'tag_name': 'v1.2.0',
      'body': 'notes',
      'assets': [asset('OpenScanner-1.2.0-universal.apk'), asset('OpenScanner-1.2.0-arm64.apk', 99)],
    })!;
    expect(info.version, '1.2.0');
    expect(info.size, 99);
    expect(info.apkUrl, endsWith('arm64.apk'));
  });

  test('parseRelease rejects junk and non-https links', () {
    expect(parseRelease('x'), isNull);
    expect(parseRelease({'tag_name': 'v1', 'assets': []}), isNull);
    expect(
        parseRelease({
          'tag_name': 'v2',
          'assets': [
            {'name': 'a.apk', 'browser_download_url': 'http://evil/a.apk'}
          ]
        }),
        isNull);
  });
}
