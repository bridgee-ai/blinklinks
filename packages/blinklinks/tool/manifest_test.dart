import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blinklinks/blinklinks.dart';
import 'package:blinklinks/blinklinks_http.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  final fixtures =
      jsonDecode(File('tool/fixtures/panel-manifests.json').readAsStringSync())
          as Map;
  const origin = 'https://comhora.com.br', link = '$origin/p/campanha/';
  var document = fixtures['first'];
  var calls = 0;
  Future<BlinkLinksManifestResponse> send(Uri uri) async {
    calls++;
    check(uri.toString() == '$origin/blinklinks/manifest.json',
        'fixed first-party resource only');
    return BlinkLinksManifestResponse(
        statusCode: 200,
        contentType: 'application/json',
        body: jsonEncode(document));
  }

  BlinkLinksResolver resolver({BlinkLinksManifestFetch? fetch}) =>
      BlinkLinksResolver(origin,
          destinationOrigins: {origin}, fetch: fetch ?? send);
  final links = resolver();
  var result = await links.resolve(link);
  check(
      result.status == BlinkLinkResolutionStatus.resolved &&
          result.destination?.queryParameters['category'] == 'Hidráulica',
      'actual panel compiler fixture resolves a new campaign alias');
  document = fixtures['edited'];
  result = await links.resolve(link);
  check(result.destination?.queryParameters['category'] == 'Elétrica',
      'same app and link resolve an edited destination');
  document = fixtures['inactive'];
  result = await links.resolve(link);
  check(
      result.status == BlinkLinkResolutionStatus.inactive &&
          result.destination == null,
      'deactivation does not reuse active destination');
  document = fixtures['first'];
  check(
      (await links.resolve(link)).status ==
          BlinkLinkResolutionStatus.invalidManifest,
      'an older cached generation cannot reactivate an observed inactive link');
  final before = calls;
  for (final url in [
    'http://comhora.com.br/p/campanha/',
    '$origin.evil.test/p/campanha/',
    '$origin/p/campanha/?account=private',
    '$origin/p/campanha/#orders',
    '$origin/p/%63ampanha/',
    '$origin/p/../campanha/',
    '$origin/p/campanha//',
    '$origin/p/42.html',
    '/p/campanha/',
    'https://user:secret@comhora.com.br/p/campanha/'
  ]) {
    check(
        (await links.resolve(url)).status ==
            BlinkLinkResolutionStatus.unsupportedLink,
        'invalid incoming link rejected');
  }
  check(calls == before, 'invalid input performs zero network requests');
  document = fixtures['first'];
  check(
      (await resolver().resolve('$origin/p/unknown/')).status ==
          BlinkLinkResolutionStatus.notFound,
      'unknown alias is not an active route');

  Map<String, dynamic> copy() =>
      jsonDecode(jsonEncode(fixtures['first'])) as Map<String, dynamic>;
  for (final value in [
    null,
    [],
    {'schema': 1},
    {...copy(), 'schema': 2},
    {...copy(), 'origin': 'https://elsewhere.com'},
    {...copy(), 'generation': 0},
    {...copy(), 'generation': 1.5},
    {...copy(), 'links': []}
  ]) {
    document = value;
    check(
        (await resolver().resolve(link)).status ==
            BlinkLinkResolutionStatus.invalidManifest,
        'bad manifest rejected');
  }
  for (final target in [
    'http://comhora.com.br/servicos/',
    'https://elsewhere.com/servicos/',
    'javascript:alert(1)',
    '$origin/servicos/#private',
    'https://user:secret@comhora.com.br/servicos/'
  ]) {
    final value = copy();
    value['links']['campanha']['config']['web'] = target;
    document = value;
    check(
        (await resolver().resolve(link)).status ==
            BlinkLinkResolutionStatus.unsupportedTarget,
        'unexpected destination cannot escape first-party allowlist');
  }
  for (final change in [
    <String, dynamic>{'active': 'false'},
    {'version': 0},
    {
      'config': {'slug': 'other', 'host': origin, 'web': '$origin/servicos/'}
    }
  ]) {
    final value = copy();
    (value['links']['campanha'] as Map).addAll(change);
    document = value;
    check(
        (await resolver().resolve(link)).status ==
            BlinkLinkResolutionStatus.invalidManifest,
        'bad selected entry rejected');
  }
  for (final response in [
    const BlinkLinksManifestResponse(
        statusCode: 302, contentType: 'application/json', body: '{}'),
    const BlinkLinksManifestResponse(
        statusCode: 404, contentType: 'application/json', body: '{}'),
    const BlinkLinksManifestResponse(
        statusCode: 200, contentType: 'text/html', body: '{}'),
    BlinkLinksManifestResponse(
        statusCode: 200, contentType: 'application/json', body: 'ü' * 130000),
    const BlinkLinksManifestResponse(
        statusCode: 200, contentType: 'application/json', body: 'not json')
  ]) {
    final status =
        (await resolver(fetch: (_) async => response).resolve(link)).status;
    check(status != BlinkLinkResolutionStatus.resolved,
        'HTTP/type/byte/JSON failure is not success');
  }
  check(
      (await resolver(fetch: (_) async => throw StateError('private failure'))
                  .resolve(link))
              .status ==
          BlinkLinkResolutionStatus.unavailable,
      'transport exception stays generic');
  final timeout = BlinkLinksResolver(origin,
      destinationOrigins: {origin},
      timeout: const Duration(milliseconds: 5),
      fetch: (_) => Completer<BlinkLinksManifestResponse>().future);
  check(
      (await timeout.resolve(link)).status ==
          BlinkLinkResolutionStatus.unavailable,
      'deadline bounds stalled lookup');
  // A malformed high generation cannot poison a subsequent valid manifest.
  final poison = resolver();
  document = {
    ...copy(),
    'generation': 999,
    'links': {
      'campanha': {'active': 'bad'}
    }
  };
  await poison.resolve(link);
  document = fixtures['first'];
  check(
      (await poison.resolve(link)).status == BlinkLinkResolutionStatus.resolved,
      'invalid entry does not pin generation');
  for (final uri in [
    Uri.parse('http://comhora.com.br/blinklinks/manifest.json'),
    Uri.parse('$origin/other.json'),
    Uri.parse('$origin/blinklinks/manifest.json?token=secret'),
    Uri.parse('https://localhost/blinklinks/manifest.json')
  ]) {
    var rejected = false;
    try {
      await fetchBlinkLinksManifest(uri);
    } on ArgumentError {
      rejected = true;
    }
    check(rejected,
        'IO transport rejects noncanonical resource before any network');
  }
  print(
      'PASS: actual publisher manifest, mutable alias, deactivation, rollback, untrusted URLs, manifest bounds, target allowlists, generic errors, deadline and IO resource validation');
}
