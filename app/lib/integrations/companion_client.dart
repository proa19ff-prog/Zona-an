import 'dart:convert';
import 'dart:io';

/// Thin LAN Companion / Remote client for controlling a running Zonan host
/// (desktop or TV) using its explicit 6-digit PIN.
class CompanionRemoteClient {
  CompanionRemoteClient({required this.baseUri, required this.pin});

  final Uri baseUri;
  final String pin;

  Future<Map<String, Object?>> fetchStatus() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.getUrl(baseUri.resolve('/status'));
      req.headers.set('X-Zonan-Pin', pin);
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      if (resp.statusCode != 200) {
        throw HttpException('Remote returned HTTP ${resp.statusCode}');
      }
      final decoded = jsonDecode(body);
      if (decoded is Map) return decoded.cast<String, Object?>();
      return const {};
    } finally {
      client.close(force: true);
    }
  }

  Future<void> sendAction(
    String action, {
    Map<String, Object?> extra = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await client.postUrl(baseUri.resolve('/command'));
      req.headers.set('X-Zonan-Pin', pin);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'action': action, ...extra}));
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw HttpException('Remote returned HTTP ${resp.statusCode}');
      }
    } finally {
      client.close(force: true);
    }
  }
}
