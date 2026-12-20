import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/utils/jwt_payload.dart';

import 'fake_jwt.dart';

void main() {
  group('decodeJwtPayload', () {
    test('decodes the payload of a valid JWT', () {
      final token = fakeJwt({'iss': 'abc', 'iat': 1, 'exp': 2});
      expect(decodeJwtPayload(token), {'iss': 'abc', 'iat': 1, 'exp': 2});
    });

    test('returns null for a non-JWT string', () {
      expect(decodeJwtPayload('a1b2c3d4e5f6'), isNull);
      expect(decodeJwtPayload(''), isNull);
    });

    test('returns null for malformed base64 or a non-object payload', () {
      expect(decodeJwtPayload('aaa.!!!not-base64!!!.ccc'), isNull);
      expect(decodeJwtPayload('aaa.bm90IGpzb24.ccc'), isNull); // "not json"
      expect(decodeJwtPayload('aaa.WzEsMl0.ccc'), isNull); // "[1,2]"
    });
  });

  group('describeJwt', () {
    test('lists only the named claims, with times in UTC', () {
      final token = fakeJwt({
        'iss': 'refresh-id',
        'iat': 1766188800,
        'sub': 'user-id',
      });
      final out = describeJwt(token, const ['iss', 'iat', 'exp']);
      expect(out, 'iss=refresh-id iat=2025-12-20T00:00:00.000Z exp=-');
      expect(out, isNot(contains('user-id')));
    });

    test('says so for a non-JWT token', () {
      expect(describeJwt('opaque-token', const ['iss']), 'not a JWT');
    });
  });
}
