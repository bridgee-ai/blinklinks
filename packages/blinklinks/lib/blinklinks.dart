export 'src/manifest.dart';

/// The template format distinguishes otherwise ambiguous destinations.
enum BlinkLinkFormat { browserDirectory, cliHtml }

typedef BlinkLinkDestination = ({BlinkLinkFormat format, String id});

/// Navigation-only parser; never evidence of attribution or authorization.
final class BlinkLinks {
  BlinkLinks(String origin, {required Set<BlinkLinkDestination> destinations})
      : _origin = _checkedOrigin(origin),
        _destinations = Set.unmodifiable(destinations);

  final String _origin;
  final Set<BlinkLinkDestination> _destinations;

  static final _host = RegExp(
    r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
  );
  static final _directory = RegExp(
    r'^/p/([a-z0-9](?:[a-z0-9-]{0,47}[a-z0-9])?)/$',
  );
  static final _html = RegExp(r'^/p/([1-9][0-9]{0,9})\.html$');

  static String _checkedOrigin(String origin) {
    if (!origin.startsWith('https://')) {
      throw ArgumentError('Provide a canonical HTTPS origin');
    }
    final host = origin.substring('https://'.length);
    final match = _host.firstMatch(host);
    if (host.length > 253 ||
        !RegExp(r'[a-z]').hasMatch(host.split('.').last) ||
        match?.end != host.length ||
        host == 'localhost' ||
        host.endsWith('.localhost')) {
      throw ArgumentError('Provide a canonical HTTPS origin');
    }
    return origin;
  }

  /// Parses only exact generated URLs for explicitly enabled destinations.
  BlinkLinkDestination? open(String url) {
    if (url.length > 320 || !url.startsWith(_origin)) return null;
    final path = url.substring(_origin.length);
    final dir = _directory.firstMatch(path);
    final html = _html.firstMatch(path);
    final BlinkLinkDestination? destination;
    if (dir != null && dir.end == path.length) {
      destination = (format: BlinkLinkFormat.browserDirectory, id: dir[1]!);
    } else if (html != null && html.end == path.length) {
      destination = (format: BlinkLinkFormat.cliHtml, id: html[1]!);
    } else {
      return null;
    }
    return _destinations.contains(destination) ? destination : null;
  }

  /// Takes the decoded inner string from Google's Play Install Referrer API.
  /// Accepts exactly the canonical single parameter emitted by the templates.
  BlinkLinkDestination? playReferrer(String value) {
    const prefix = 'blink_link=';
    if (value.length > 1024 || !value.startsWith(prefix)) return null;
    final raw = value.substring(prefix.length);
    try {
      final link = Uri.decodeQueryComponent(raw);
      if (Uri.encodeQueryComponent(link) != raw) return null;
      return open(link);
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
  }
}
