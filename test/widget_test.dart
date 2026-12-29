import 'package:flutter_test/flutter_test.dart';
import 'package:cineai_director/main.dart';

void main() {
  test('CineAIDirectorApp smoke test', () {
    const app = CineAIDirectorApp();
    expect(app, isA<CineAIDirectorApp>());
  });
}
