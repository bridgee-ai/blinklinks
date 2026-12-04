import 'dart:async';
import 'dart:convert';

import '../blinklinks.dart' show BlinkLinks;

/// Public navigation configuration, never install or authorization evidence.
enum BlinkLinkResolutionStatus {
  resolved,
  unsupportedLink,
  unavailable,
  invalidManifest,
  notFound,
  inactive,
  unsupportedTarget,
}

final class BlinkLinkResolution {
  const BlinkLinkResolution(this.status,
      {this.slug, this.destination, this.generation});
  final BlinkLinkResolutionStatus status;
  final String? slug;
  final Uri? destination;
  final int? generation;
}

/// The transport must enforce its own byte/deadline bounds, omit credentials,
/// and refuse redirects. The bundled IO transport implements this contract.
typedef BlinkLinksManifestFetch = Future<BlinkLinksManifestResponse> Function(
    Uri manifest);

final class BlinkLinksManifestResponse {
  const BlinkLinksManifestResponse(
      {required this.statusCode,
      required this.contentType,
      required this.body});
  final int statusCode;
  final String contentType;
  final String body;
}

/// Resolves campaign aliases using only a fixed resource on a customer origin.
/// Hosts decide which returned first-party destinations their app can handle.
/// A failed lookup never falls back to a previously active/stale destination.
final class BlinkLinksResolver {
  BlinkLinksResolver(String origin,
      {required Set<String> destinationOrigins,
      required BlinkLinksManifestFetch fetch,
      Duration timeout = const Duration(seconds: 4)})
      : _origin = origin,
        _destinationOrigins = Set.unmodifiable(destinationOrigins),
        _fetch = fetch,
        _timeout = timeout {
    BlinkLinks(origin, destinations: {});
    if (destinationOrigins.isEmpty || destinationOrigins.length > 10) {
      throw ArgumentError('Provide first-party destination origins');
    }
    for (final value in destinationOrigins) {
      BlinkLinks(value, destinations: {});
    }
    if (timeout <= Duration.zero || timeout > const Duration(seconds: 10)) {
      throw ArgumentError('Provide a bounded lookup timeout');
    }
  }

  final String _origin;
  final Set<String> _destinationOrigins;
  final BlinkLinksManifestFetch _fetch;
  final Duration _timeout;
  int _latestGeneration = 0;
  static final _route = RegExp(r'^/p/([a-z0-9](?:[a-z0-9-]{0,47}[a-z0-9])?)/$');
  static const maxManifestBytes = 250000;

  String? _slug(String link) {
    if (link.length > 320 || !link.startsWith(_origin)) return null;
    final path = link.substring(_origin.length),
        match = _route.firstMatch(path);
    return match != null && match.end == path.length ? match[1] : null;
  }

  bool canResolve(String link) => _slug(link) != null;
  Uri get manifestUri => Uri.parse('$_origin/blinklinks/manifest.json');

  Future<BlinkLinkResolution> resolve(String link) async {
    final slug = _slug(link);
    if (slug == null) {
      return const BlinkLinkResolution(
          BlinkLinkResolutionStatus.unsupportedLink);
    }
    BlinkLinkResolution result(BlinkLinkResolutionStatus status,
            {Uri? destination, int? generation}) =>
        BlinkLinkResolution(status,
            slug: slug, destination: destination, generation: generation);
    BlinkLinksManifestResponse response;
    try {
      response = await _fetch(manifestUri).timeout(_timeout);
    } on Object {
      return result(BlinkLinkResolutionStatus.unavailable);
    }
    if (response.statusCode != 200) {
      return result(BlinkLinkResolutionStatus.unavailable);
    }
    if (response.contentType.split(';').first.trim().toLowerCase() !=
            'application/json' ||
        response.body.length > maxManifestBytes ||
        utf8.encode(response.body).length > maxManifestBytes) {
      return result(BlinkLinkResolutionStatus.invalidManifest);
    }
    try {
      final document = jsonDecode(response.body);
      if (document is! Map<String, dynamic> ||
          document['schema'] != 1 ||
          document['origin'] != _origin ||
          document['owner'] is! String ||
          (document['owner'] as String).isEmpty ||
          (document['owner'] as String).length > 100 ||
          document['generation'] is! int ||
          (document['generation'] as int) < 1 ||
          document['links'] is! Map<String, dynamic> ||
          (document['links'] as Map).length > 100) {
        return result(BlinkLinkResolutionStatus.invalidManifest);
      }
      final generation = document['generation'] as int;
      if (generation < _latestGeneration) {
        return result(BlinkLinkResolutionStatus.invalidManifest);
      }
      final entry = (document['links'] as Map)[slug];
      if (entry == null) {
        _latestGeneration = generation;
        return result(BlinkLinkResolutionStatus.notFound);
      }
      if (entry is! Map<String, dynamic> ||
          entry['active'] is! bool ||
          entry['version'] is! int ||
          (entry['version'] as int) < 1) {
        return result(BlinkLinkResolutionStatus.invalidManifest);
      }
      if (entry['active'] == false) {
        _latestGeneration = generation;
        return result(BlinkLinkResolutionStatus.inactive,
            generation: document['generation'] as int);
      }
      final config = entry['config'];
      if (config is! Map<String, dynamic> ||
          config['slug'] != slug ||
          config['host'] != _origin ||
          config['web'] is! String ||
          (config['web'] as String).length > 2048) {
        return result(BlinkLinkResolutionStatus.invalidManifest);
      }
      final raw = config['web'] as String, target = Uri.tryParse(raw);
      if (target == null ||
          !raw.startsWith('https://') ||
          RegExp(r'[\s\\\x00-\x1f]').hasMatch(raw) ||
          target.userInfo.isNotEmpty ||
          target.hasPort ||
          target.hasFragment ||
          !_destinationOrigins.contains(target.origin)) {
        return result(BlinkLinkResolutionStatus.unsupportedTarget);
      }
      _latestGeneration = generation;
      return result(BlinkLinkResolutionStatus.resolved,
          destination: target, generation: document['generation'] as int);
    } on Object {
      return result(BlinkLinkResolutionStatus.invalidManifest);
    }
  }
}
