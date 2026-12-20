import 'dart:convert';

/// Decodes the payload segment of a JWT without checking its signature.
///
/// For diagnostics only: lets a log line describe a stored token (issuer,
/// expiry) without the token itself. Returns null for anything that is not a
/// three-segment JWT with a JSON-object payload.
Map<String, dynamic>? decodeJwtPayload(String token) {
  final parts = token.split('.');
  if (parts.length != 3 || parts[1].isEmpty) return null;
  try {
    final bytes = base64Url.decode(base64Url.normalize(parts[1]));
    final payload = jsonDecode(utf8.decode(bytes));
    return payload is Map<String, dynamic> ? payload : null;
  } catch (_) {
    return null;
  }
}

/// Describes the named [claims] of [token] for a log line, as
/// `name=value` pairs; epoch-second `iat`/`exp` also show as UTC.
/// Only the listed claims are read, so a payload's other fields never reach
/// the log.
String describeJwt(String token, List<String> claims) {
  final payload = decodeJwtPayload(token);
  if (payload == null) return 'not a JWT';
  return claims.map((c) {
    final v = payload[c];
    if ((c == 'iat' || c == 'exp') && v is int) {
      final at = DateTime.fromMillisecondsSinceEpoch(v * 1000, isUtc: true);
      return '$c=${at.toIso8601String()}';
    }
    return '$c=${v ?? '-'}';
  }).join(' ');
}
