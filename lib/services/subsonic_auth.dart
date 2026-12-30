import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 1.39.0: Hält die Anmeldung aus allen Adressen heraus.
///
/// Subsonic hängt Benutzer, Token und Salt normalerweise an jede Adresse. Wer
/// so eine Adresse sieht (Server-Log, andere Apps, Cache), kann sie bis zum
/// nächsten Passwortwechsel weiterverwenden. Deshalb enthalten die Adressen in
/// Musly keine Anmeldung mehr. Erst beim Senden macht [SubsonicHttpClient] aus
/// der Anfrage ein POST: Anmeldung und alle Angaben stehen dann im
/// verschlüsselten Inhalt (OpenSubsonic-Erweiterung "formPost").
class SubsonicAuth {
  SubsonicAuth._();

  static List<Uri> _servers = const [];
  static Map<String, String> Function()? _credentials;

  static void configure(
      Iterable<String?> baseUrls, Map<String, String> Function() credentials) {
    _servers = [
      for (final url in baseUrls)
        if (url != null) Uri.parse(url),
    ];
    _credentials = credentials;
  }

  static void clear() {
    _servers = const [];
    _credentials = null;
  }

  /// Nur der eingerichtete Server bekommt die Anmeldung, und nur über HTTPS.
  static bool covers(Uri url) =>
      _credentials != null &&
      url.isScheme('https') &&
      _servers.any((s) =>
          s.isScheme('https') &&
          s.host == url.host &&
          s.port == url.port &&
          url.path.startsWith('${s.path}/rest/'));

  static String _encode(Map<String, String> values) => values.entries
      .map((e) =>
          '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
      .join('&');

  static String _body(Uri url) => [
        if (url.query.isNotEmpty) url.query,
        _encode(_credentials!()),
      ].join('&');

  /// Adresse MIT Anmeldung. Nur für Geräte, die selbst beim Server abholen
  /// (Chromecast, DLNA) und deshalb keine andere Möglichkeit haben.
  static String forExternalDevice(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !covers(uri)) return url;
    return '$url${uri.hasQuery ? '&' : '?'}${_encode(_credentials!())}';
  }
}

/// Reicht alles an [_inner] durch, außer GET-Anfragen an den eigenen Server.
class SubsonicHttpClient implements HttpClient {
  final HttpClient _inner;

  SubsonicHttpClient(this._inner);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (method.toUpperCase() != 'GET' || !SubsonicAuth.covers(url)) {
      return _inner.openUrl(method, url);
    }
    final body = utf8.encode(SubsonicAuth._body(url));
    final target = Uri(
        scheme: url.scheme, host: url.host, port: url.port, path: url.path);
    return _FormPostRequest(await _inner.postUrl(target), url, body);
  }

  @override
  Future<HttpClientRequest> open(
      String method, String host, int port, String path) {
    final query = path.indexOf('?');
    return openUrl(
        method,
        Uri(
          scheme: 'http',
          host: host,
          port: port,
          path: query < 0 ? path : path.substring(0, query),
          query: query < 0 ? null : path.substring(query + 1),
        ));
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;
  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;
  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;
  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;
  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;
  @override
  set authenticate(
          Future<bool> Function(Uri url, String scheme, String? realm)? f) =>
      _inner.authenticate = f;
  @override
  void addCredentials(
          Uri url, String realm, HttpClientCredentials credentials) =>
      _inner.addCredentials(url, realm, credentials);
  @override
  set connectionFactory(
          Future<ConnectionTask<Socket>> Function(
                  Uri url, String? proxyHost, int? proxyPort)?
              f) =>
      _inner.connectionFactory = f;
  @override
  set findProxy(String Function(Uri url)? f) => _inner.findProxy = f;
  @override
  set authenticateProxy(
          Future<bool> Function(
                  String host, int port, String scheme, String? realm)?
              f) =>
      _inner.authenticateProxy = f;
  @override
  void addProxyCredentials(String host, int port, String realm,
          HttpClientCredentials credentials) =>
      _inner.addProxyCredentials(host, port, realm, credentials);
  @override
  set badCertificateCallback(
          bool Function(X509Certificate cert, String host, int port)?
              callback) =>
      _inner.badCertificateCallback = callback;
  @override
  set keyLog(Function(String line)? callback) => _inner.keyLog = callback;
  @override
  void close({bool force = false}) => _inner.close(force: force);
}

/// Sieht für den Aufrufer wie das ursprüngliche GET aus.
class _FormPostRequest implements HttpClientRequest {
  final HttpClientRequest _inner;
  final List<int> _body;

  @override
  final Uri uri;

  _FormPostRequest(this._inner, this.uri, this._body);

  @override
  String get method => 'GET';

  bool _sent = false;

  @override
  Future<HttpClientResponse> close() {
    if (!_sent) {
      _sent = true;
      _inner.headers
        // Bei POST käme sonst 412 statt 304 zurück.
        ..removeAll(HttpHeaders.ifNoneMatchHeader)
        ..removeAll(HttpHeaders.ifModifiedSinceHeader)
        ..contentType = ContentType('application', 'x-www-form-urlencoded');
      _inner
        ..contentLength = _body.length
        ..add(_body);
    }
    return _inner.close();
  }

  // Ein GET hat keinen eigenen Inhalt.
  @override
  int contentLength = 0;
  @override
  Encoding encoding = utf8;
  @override
  void add(List<int> data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  Future<void> flush() async {}
  @override
  void write(Object? object) {}
  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {}
  @override
  void writeCharCode(int charCode) {}
  @override
  void writeln([Object? object = '']) {}

  @override
  bool get persistentConnection => _inner.persistentConnection;
  @override
  set persistentConnection(bool value) => _inner.persistentConnection = value;
  @override
  bool get followRedirects => _inner.followRedirects;
  @override
  set followRedirects(bool value) => _inner.followRedirects = value;
  @override
  int get maxRedirects => _inner.maxRedirects;
  @override
  set maxRedirects(int value) => _inner.maxRedirects = value;
  @override
  bool get bufferOutput => _inner.bufferOutput;
  @override
  set bufferOutput(bool value) => _inner.bufferOutput = value;
  @override
  HttpHeaders get headers => _inner.headers;
  @override
  List<Cookie> get cookies => _inner.cookies;
  @override
  HttpConnectionInfo? get connectionInfo => _inner.connectionInfo;
  @override
  Future<HttpClientResponse> get done => _inner.done;
  @override
  void abort([Object? exception, StackTrace? stackTrace]) =>
      _inner.abort(exception, stackTrace);
}
