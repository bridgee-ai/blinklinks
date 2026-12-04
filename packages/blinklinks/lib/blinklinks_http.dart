/// Optional bounded HTTPS transport. IO works on Android, iOS and desktop;
/// unsupported platforms fail closed without making a network request.
export 'src/manifest_http_stub.dart'
    if (dart.library.io) 'src/manifest_http_io.dart';
