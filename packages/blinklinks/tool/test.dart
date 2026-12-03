import 'package:blinklinks/blinklinks.dart';

void check(bool condition, String label) {
  if (!condition) throw StateError(label);
}

void main() {
  const origin = 'https://links.example.com';
  final links = BlinkLinks(origin, destinations: {
    (format: BlinkLinkFormat.browserDirectory, id: 'offer'),
    (format: BlinkLinkFormat.cliHtml, id: '42'),
  });
  check(
      links.open('$origin/p/offer/') ==
          (format: BlinkLinkFormat.browserDirectory, id: 'offer'),
      'browser route');
  check(
      links.open('$origin/p/42.html') ==
          (format: BlinkLinkFormat.cliHtml, id: '42'),
      'CLI route');
  for (final value in [
    'http://links.example.com/p/offer/',
    'https://links.example.com.evil.test/p/offer/',
    'https://user:password@links.example.com/p/offer/',
    '$origin/p/disabled/',
    '$origin/p/43.html',
    '$origin/p/42/',
    '$origin/p/offer/?next=account',
    '$origin/p/offer/#account',
    '$origin/p/../offer/',
    '$origin/p/%6ffer/',
    '$origin/p/offer//',
    '$origin/p/offer/\n',
    '/p/offer/',
    '$origin:443/p/offer/',
  ]) {
    check(links.open(value) == null, 'reject untrusted URL: $value');
  }
  final canonical =
      'blink_link=${Uri.encodeQueryComponent('$origin/p/offer/')}';
  check(
      links.playReferrer(canonical) ==
          (format: BlinkLinkFormat.browserDirectory, id: 'offer'),
      'Play referrer');
  for (final value in [
    '$canonical&blink_link=another',
    '$canonical&utm_source=campaign',
    'other=value&$canonical',
    'blink_link=%',
    'blink_link=${Uri.encodeQueryComponent(canonical)}',
    canonical.replaceAll('%3A', '%3a'),
    'blink_link=${Uri.encodeQueryComponent('https://evil.test/p/offer/')}',
  ]) {
    check(links.playReferrer(value) == null, 'reject untrusted referrer');
  }
  final destinations = <BlinkLinkDestination>{
    (format: BlinkLinkFormat.browserDirectory, id: 'offer'),
  };
  final frozen = BlinkLinks(origin, destinations: destinations);
  destinations.add((format: BlinkLinkFormat.browserDirectory, id: 'disabled'));
  check(
      frozen.open('$origin/p/disabled/') == null, 'copy destination allowlist');
  for (final bad in [
    'http://links.example.com',
    '$origin/',
    '$origin:443',
    'https://localhost',
    'https://links.example.com?next=x'
  ]) {
    var rejected = false;
    try {
      BlinkLinks(bad, destinations: {});
    } on ArgumentError {
      rejected = true;
    }
    check(rejected, 'reject noncanonical origin');
  }
  print(
      'PASS: routes, allowlists, canonical referrer, malicious input and immutable configuration');
}
