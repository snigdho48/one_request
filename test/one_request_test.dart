import 'package:flutter_test/flutter_test.dart';
import 'package:one_request/one_request.dart';

void main() {
  test('public API is available from the package import', () {
    expect(OneRequest.new, isA<Function>());
    expect(RequestType.GET.value, 'GET');
    expect(RequestException('x').message, 'x');
    expect(Left<String, int>('err').isLeft, isTrue);
  });
}
