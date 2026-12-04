import 'dart:convert';
import 'dart:io';

import '../blinklinks.dart' show BlinkLinks;
import 'manifest.dart';

Future<BlinkLinksManifestResponse> fetchBlinkLinksManifest(Uri uri) async {
  // Only the fixed public manifest is accepted, never an incoming click URL.
  BlinkLinks(uri.origin, destinations: {});
  if (uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      uri.path != '/blinklinks/manifest.json' ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw ArgumentError('Provide the canonical public manifest resource');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  try {
    return await (() async {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.maxRedirects = 0;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final response = await request.close();
      final type = response.headers.contentType?.mimeType ?? '';
      if (response.statusCode != 200 || type != 'application/json') {
        return BlinkLinksManifestResponse(
            statusCode: response.statusCode, contentType: type, body: '');
      }
      if (response.contentLength > BlinkLinksResolver.maxManifestBytes) {
        throw const FormatException('Manifest exceeds byte limit');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > BlinkLinksResolver.maxManifestBytes) {
          throw const FormatException('Manifest exceeds byte limit');
        }
        bytes.addAll(chunk);
      }
      return BlinkLinksManifestResponse(
          statusCode: response.statusCode,
          contentType: type,
          body: utf8.decode(bytes, allowMalformed: false));
    })()
        .timeout(const Duration(seconds: 4));
  } finally {
    client.close(force: true);
  }
}
