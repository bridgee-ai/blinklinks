import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:blinklinks/blinklinks_http.dart';
import 'package:blinklinks/blinklinks.dart';

void check(bool value, String label) {
  if (!value) throw StateError(label);
}

class Headers implements HttpHeaders {
  Headers(this.mime);
  final String mime;
  final values = <String, Object>{};
  @override
  ContentType? get contentType => ContentType.parse(mime);
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Response extends Stream<List<int>> implements HttpClientResponse {
  Response(this.statusCode, this.mime, this.chunks, {this.contentLength = -1});
  @override
  final int statusCode;
  final String mime;
  final Stream<List<int>> chunks;
  @override
  final int contentLength;
  bool consumed = false;
  @override
  HttpHeaders get headers => Headers(mime);
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    consumed = true;
    return chunks.listen(onData,
        onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Request implements HttpClientRequest {
  Request(this.response);
  final Response response;
  @override
  final Headers headers = Headers('application/json');
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  Future<HttpClientResponse> close() async {
    check(
        !followRedirects && maxRedirects == 0, 'redirects explicitly disabled');
    check(
        headers.values.keys
            .toSet()
            .difference({'accept', 'cache-control'}).isEmpty,
        'no authorization/cookie/referrer headers sent');
    return response;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class Client implements HttpClient {
  Client(this.response);
  final Response response;
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri uri) async {
    check(
        uri.toString() == 'https://links.customer.com/blinklinks/manifest.json',
        'only fixed public resource requested');
    return Request(response);
  }

  @override
  void close({bool force = false}) {
    check(force, 'force close cancels pending work');
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> main() async {
  final uri = Uri.parse('https://links.customer.com/blinklinks/manifest.json');
  Future<BlinkLinksManifestResponse> run(Response response) async {
    final client = Client(response);
    try {
      return await HttpOverrides.runZoned(() => fetchBlinkLinksManifest(uri),
          createHttpClient: (_) => client);
    } finally {
      check(client.closed, 'client always released');
    }
  }

  final valid = Response(200, 'application/json; charset=utf-8',
      Stream.value(utf8.encode('{"schema":1}')));
  check((await run(valid)).body == '{"schema":1}', 'bounded UTF-8 body');
  for (final status in [301, 302, 307, 308, 401, 404, 500]) {
    final response = Response(status, 'application/json', Stream.value([1, 2]));
    check((await run(response)).statusCode == status && !response.consumed,
        'redirect/error body not followed or consumed');
  }
  final wrongType = Response(200, 'text/html', Stream.value([1, 2]));
  await run(wrongType);
  check(!wrongType.consumed, 'non-JSON body refused');
  for (final response in [
    Response(200, 'application/json', Stream.value([1]), contentLength: 250001),
    Response(200, 'application/json',
        Stream.fromIterable([List.filled(200000, 65), List.filled(50001, 65)])),
    Response(200, 'application/json', Stream.value([0xff, 0xff]))
  ]) {
    var failed = false;
    try {
      await run(response);
    } on FormatException {
      failed = true;
    }
    check(failed, 'length/stream/UTF-8 failure closes client');
  }
  final stalled = Response(200, 'application/json', const Stream.empty());
  final client = Client(stalled);
  // Throwing request setup also releases the new client, without a response body.
  var failed = false;
  try {
    await HttpOverrides.runZoned(() => fetchBlinkLinksManifest(uri),
        createHttpClient: (_) => ThrowingClient(client));
  } on SocketException {
    failed = true;
  }
  check(failed && client.closed, 'socket failure closes client');
  print(
      'PASS: IO headers, fixed resource, redirect refusal, HTTP errors, MIME, byte bounds, UTF-8 and client cleanup');
}

class ThrowingClient extends Client {
  ThrowingClient(this.observed) : super(observed.response);
  final Client observed;
  @override
  Future<HttpClientRequest> getUrl(Uri uri) async =>
      throw const SocketException('synthetic');
  @override
  void close({bool force = false}) => observed.close(force: force);
}
