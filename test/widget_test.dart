import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_photos/backup.dart';
import 'package:mobile_photos/l10n/messages.dart';

void main() {
  test('matching translations', () => expect(de.keys.toSet(), en.keys.toSet()));
  test('credentials only go to HTTPS origins', () {
    expect(serverOrigin('https://photos.example/'), 'https://photos.example');
    for (final input in [
      'http://host',
      'https://user@host',
      'https://host/path',
      'file:///file',
    ]) {
      expect(() => serverOrigin(input), throwsFormatException);
    }
  });
}
