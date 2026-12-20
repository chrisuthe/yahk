import 'dart:convert';

/// An unsigned JWT with [payload], for tests that log a token's shape.
String fakeJwt(Map<String, dynamic> payload) {
  String seg(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  return '${seg({'alg': 'HS256', 'typ': 'JWT'})}.${seg(payload)}.c2lnbmF0dXJl';
}
