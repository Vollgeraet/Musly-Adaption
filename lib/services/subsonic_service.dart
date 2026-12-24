import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import 'jellyfin_service.dart';
import 'youtube_service.dart';
import 'storage_service.dart';
import 'lrclib_service.dart';
import 'library_database_service.dart';
import 'ytdlp_service.dart';
import 'advanced_settings.dart';

class PingResult {
  final bool success;
  final String? error;
  final String? serverType;
  final String? serverVersion;

  PingResult({
    required this.success,
    this.error,
    this.serverType,
    this.serverVersion,
  });
}

class SubsonicService {
  Dio _dio;
  ServerConfig? _config;
  JellyfinService? _jellyfin;
  YoutubeService? _youtube;

  static const String _clientName = 'Musly';
  static const String _apiVersion = '1.16.1';

  SubsonicService() : _dio = Dio() {
    _dio.options.connectTimeout = const Duration(seconds: 30);
    _dio.options.receiveTimeout = const Duration(seconds: 30);
    _addLogInterceptor(_dio);
  }

  static String _sanitizeUrl(String url) {
    try {
      final uri = Uri.parse(url);
      final q = Map<String, String>.from(uri.queryParameters);
      for (final key in const [
        'p',
        't',
        's',
        'password',
        'api_key',
        'token',
        'apiToken',
        'apiKey',
        'auth'
      ]) {
        if (q.containsKey(key)) q[key] = '***';
      }
      return uri.replace(queryParameters: q).toString();
    } catch (_) {
      return url;
    }
  }

  void _addLogInterceptor(Dio dio) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          options.extra['_logSw'] = Stopwatch()..start();
          final safe = _sanitizeUrl(options.uri.toString());
          debugPrint('[Musly] → ${options.method} $safe');
          handler.next(options);
        },
        onResponse: (response, handler) {
          final sw = response.requestOptions.extra['_logSw'] as Stopwatch?;
          sw?.stop();
          final ms = sw?.elapsedMilliseconds ?? 0;
          final safe = _sanitizeUrl(response.requestOptions.uri.toString());
          debugPrint('[Musly] ← ${response.statusCode} $safe (${ms}ms)');
          handler.next(response);
        },
        onError: (e, handler) {
          final sw = e.requestOptions.extra['_logSw'] as Stopwatch?;
          sw?.stop();
          final ms = sw?.elapsedMilliseconds ?? 0;
          final safe = _sanitizeUrl(e.requestOptions.uri.toString());
          debugPrint('[Musly] ✗ ${e.type.name} $safe (${ms}ms) — ${e.message}');
          if (e.error != null) debugPrint('[Musly]   cause: ${e.error}');
          handler.next(e);
        },
      ),
    );
  }

  String? _activeBaseUrl;
  String get activeBaseUrl => _activeBaseUrl ?? _config?.normalizedUrl ?? '';

  Future<void> configure(ServerConfig config) async {
    _config = config;
    _activeBaseUrl = config.normalizedUrl;
    if (config.isJellyfin) {
      _jellyfin ??= JellyfinService();
      _jellyfin!.configure(config);
      _youtube?.dispose();
      _youtube = null;
    } else if (config.serverFamily == 'youtube') {
      _youtube ??= YoutubeService();
      _jellyfin = null;
    } else {
      _jellyfin = null;
      _youtube?.dispose();
      _youtube = null;
      await _configureCertificateValidation(
        config.allowSelfSignedCertificates,
        customCertPath: config.customCertificatePath,
        clientCertPath: config.clientCertificatePath,
        clientCertPassword: config.clientCertificatePassword,
      );

      if (config.lanUrl != null && config.lanUrl!.trim().isNotEmpty) {
        final lanNormalized = config.normalizedLanUrl;
        if (lanNormalized != null) {
          try {
            final authParams = _getAuthParams();
            final q = authParams.entries
                .map((e) =>
                    '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')
                .join('&');
            final pingUrl = '$lanNormalized/rest/ping?$q';
            final resp =
                await _dio.get(pingUrl).timeout(const Duration(seconds: 3));
            if (resp.statusCode == 200) {
              _activeBaseUrl = lanNormalized;
              debugPrint(
                  '[Subsonic] Successfully connected via LAN: $lanNormalized');
            }
          } catch (_) {
            debugPrint(
                '[Subsonic] LAN unavailable, using WAN: ${config.normalizedUrl}');
            _activeBaseUrl = config.normalizedUrl;
          }
        }
      }
    }

    _clientSalt = await StorageService().getOrCreateSubsonicSalt();
    _stableAuthParams = null;
  }

  bool get isYoutube => _youtube != null;

  bool get isJellyfin => _jellyfin != null;

  Future<AudioSource?> getYoutubeAudioSource(Song song) async {
    if (_youtube != null) return _youtube!.buildAudioSource(song.id);
    return null;
  }

  Future<String> resolveStreamUrlAsync(Song song) async {
    if (_youtube != null) {
      return _youtube!.resolveStreamUrl(song.id);
    }
    return getStreamUrl(song.id);
  }

  // --- Früh installierte TLS-Einstellungen ---------------------------------
  // Bilder (CachedNetworkImage), Benachrichtigungs-Cover usw. erzeugen ihren
  // HttpClient oft schon beim App-Start, BEVOR die Serverkonfiguration (und
  // damit die eigene Root-CA) geladen ist. Ein dann erzeugter Client bliebe
  // dauerhaft ohne die CA. Deshalb: ein gemeinsamer SecurityContext, der in
  // main() installiert wird und dem die CA nachträglich hinzugefügt wird.
  static SecurityContext? _sharedTlsContext;
  static final Set<String> _lenientHosts = <String>{};

  static void installEarlyTlsOverrides() {
    HttpOverrides.global = _TlsHttpOverrides(_createSharedClient);
  }

  static HttpClient _createSharedClient() {
    if (_sharedTlsContext == null) {
      try {
        _sharedTlsContext = SecurityContext(withTrustedRoots: true);
      } catch (_) {}
    }
    final ctx = _sharedTlsContext;
    return HttpOverrides.runWithHttpOverrides(() {
      final client = ctx != null ? HttpClient(context: ctx) : HttpClient();
      client.connectionTimeout = const Duration(seconds: 15);
      client.idleTimeout = const Duration(seconds: 15);
      client.badCertificateCallback =
          (cert, host, port) => _lenientHosts.contains(host.toLowerCase());
      return client;
    }, _RealHttpOverrides());
  }

  static void _registerSharedTls({
    Uint8List? serverCert,
    Uint8List? clientCert,
    String? clientPassword,
    Iterable<String?> lenientHosts = const [],
  }) {
    if (_sharedTlsContext == null) {
      try {
        _sharedTlsContext = SecurityContext(withTrustedRoots: true);
      } catch (_) {}
    }
    final ctx = _sharedTlsContext;
    if (ctx != null) {
      if (serverCert != null) {
        try {
          ctx.setTrustedCertificatesBytes(serverCert);
        } catch (e) {
          debugPrint('Shared TLS: server certificate not added: $e');
        }
      }
      if (clientCert != null) {
        final pw = (clientPassword != null && clientPassword.isNotEmpty)
            ? clientPassword
            : null;
        try {
          ctx.useCertificateChainBytes(clientCert, password: pw);
          ctx.usePrivateKeyBytes(clientCert, password: pw);
        } catch (e) {
          debugPrint('Shared TLS: client certificate not added: $e');
        }
      }
    }
    _lenientHosts
      ..clear()
      ..addAll(lenientHosts
          .whereType<String>()
          .where((h) => h.isNotEmpty)
          .map((h) => h.toLowerCase()));
  }

  Future<void> _configureCertificateValidation(
    bool allowSelfSigned, {
    String? customCertPath,
    String? clientCertPath,
    String? clientCertPassword,
  }) async {
    _dio = Dio();
    _dio.options.connectTimeout = const Duration(seconds: 30);
    _dio.options.receiveTimeout = const Duration(seconds: 30);
    _addLogInterceptor(_dio);

    final hasCustomServerCert =
        customCertPath != null && customCertPath.isNotEmpty;
    final hasClientCert = clientCertPath != null && clientCertPath.isNotEmpty;

    if (hasCustomServerCert || allowSelfSigned || hasClientCert) {
      Uint8List? customServerCertBytes;
      Uint8List? clientCertBytes;

      if (hasCustomServerCert) {
        try {
          final file = File(customCertPath);
          if (await file.exists()) {
            customServerCertBytes = await file.readAsBytes();
          }
        } catch (e) {
          debugPrint('Failed to load custom server certificate: $e');
        }
      }

      if (hasClientCert) {
        try {
          final file = File(clientCertPath);
          if (await file.exists()) {
            clientCertBytes = await file.readAsBytes();
          }
        } catch (e) {
          debugPrint('Failed to load client certificate: $e');
        }
      }

      String? targetHost;
      try {
        if (_config != null && _config!.serverUrl.isNotEmpty) {
          targetHost = Uri.tryParse(_config!.normalizedUrl)?.host;
        }
      } catch (_) {}

      // Der Tag-Editor-Dienst (eigene Subdomain, gleiche eigene CA) braucht
      // dieselbe Ausnahme wie der Hauptserver - sonst scheitert der
      // TLS-Handshake, weil Dart nutzerinstallierten CAs nicht vertraut.
      String? tagEditorHost;
      try {
        final tagUrl = _config?.normalizedTagEditorUrl;
        if (tagUrl != null) {
          tagEditorHost = Uri.tryParse(tagUrl)?.host;
        }
      } catch (_) {}

      _registerSharedTls(
        serverCert: customServerCertBytes,
        clientCert: clientCertBytes,
        clientPassword: clientCertPassword,
        lenientHosts: allowSelfSigned ? [targetHost, tagEditorHost] : const [],
      );

      HttpClient createClient() {
        HttpClient buildClient(SecurityContext? context) {
          return HttpOverrides.runWithHttpOverrides(() {
            final client =
                (context != null) ? HttpClient(context: context) : HttpClient();
            client.connectionTimeout = const Duration(seconds: 15);
            client.idleTimeout = const Duration(seconds: 15);
            if (allowSelfSigned) {
              client.badCertificateCallback = (cert, host, port) {
                final h = host.toLowerCase();
                final isMainServer = targetHost != null &&
                    targetHost.isNotEmpty &&
                    h == targetHost.toLowerCase();
                final isTagEditor = tagEditorHost != null &&
                    tagEditorHost.isNotEmpty &&
                    h == tagEditorHost.toLowerCase();
                return isMainServer || isTagEditor;
              };
            }
            return client;
          }, _RealHttpOverrides());
        }

        try {
          SecurityContext? context;
          try {
            context = SecurityContext(withTrustedRoots: true);
          } catch (_) {
            try {
              context = SecurityContext.defaultContext;
            } catch (_) {
              context = null;
            }
          }

          if (context != null) {
            if (hasCustomServerCert && customServerCertBytes != null) {
              try {
                context.setTrustedCertificatesBytes(customServerCertBytes);
              } catch (e) {
                debugPrint('Failed to set trusted server certificates: $e');
              }
            }

            if (hasClientCert && clientCertBytes != null) {
              final password =
                  (clientCertPassword != null && clientCertPassword.isNotEmpty)
                      ? clientCertPassword
                      : null;
              try {
                context.useCertificateChainBytes(clientCertBytes,
                    password: password);
              } catch (e) {
                debugPrint('Failed to use client certificate chain: $e');
              }
              try {
                context.usePrivateKeyBytes(clientCertBytes, password: password);
              } catch (e) {
                debugPrint('Failed to use client private key: $e');
              }
            }
          }

          return buildClient(context);
        } catch (e) {
          debugPrint('Failed to configure TLS: $e');
          return buildClient(null);
        }
      }

      HttpOverrides.global = _TlsHttpOverrides(createClient);

      (_dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient =
          createClient;
    } else {
      _lenientHosts.clear();
      HttpOverrides.global = _TlsHttpOverrides(_createSharedClient);
    }
  }

  ServerConfig? get config => _config;

  bool get isConfigured => _config != null && _config!.isValid;

  Map<String, String> _getAuthParams() {
    if (_config == null) throw Exception('Server not configured');

    final params = <String, String>{
      'u': _config!.username,
      'v': _apiVersion,
      'c': _clientName,
      'f': 'json',
    };

    if (_config!.useLegacyAuth) {
      params['p'] = _config!.password;
    } else {
      final salt = const Uuid().v4().substring(0, 8);
      final token =
          md5.convert(utf8.encode('${_config!.password}$salt')).toString();
      params['t'] = token;
      params['s'] = salt;
    }

    return params;
  }

  Map<String, String>? _stableAuthParams;
  String? _clientSalt;

  void _ensureStableAuthParams() {
    if (_stableAuthParams != null) return;
    if (_config == null) return;

    final params = <String, String>{
      'u': _config!.username,
      'v': _apiVersion,
      'c': _clientName,
      'f': 'json',
    };

    if (_config!.useLegacyAuth) {
      params['p'] = _config!.password;
    } else {
      final salt = _clientSalt ?? 'fallback_salt';
      final token =
          md5.convert(utf8.encode('${_config!.password}$salt')).toString();
      params['t'] = token;
      params['s'] = salt;
    }
    _stableAuthParams = params;
  }

  String _buildUrl(String endpoint, [Map<String, String>? extraParams]) {
    if (_config == null) throw Exception('Server not configured');

    final params = _getAuthParams();
    if (extraParams != null) {
      params.addAll(extraParams);
    }

    if (_config!.selectedMusicFolderIds.isNotEmpty) {
      params['musicFolderId'] = _config!.selectedMusicFolderIds.first;
    }

    final queryString = params.entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');

    return '$activeBaseUrl/rest/$endpoint?$queryString';
  }

  /// Holt einen einzelnen Song frisch vom Server.
  Future<Song?> fetchSong(String songId) async {
    final response = await _request('getSong', {'id': songId});
    final song = response['song'];
    if (song is Map) {
      return Song.fromJson(Map<String, dynamic>.from(song));
    }
    return null;
  }

  /// Startet einen vollständigen Scan (ein Schnell-Scan erkennt direkt in der
  /// Datei geänderte Tags nicht zuverlässig) und wartet, bis er fertig ist.
  /// Gibt true zurück, wenn der Scan innerhalb von [timeout] abgeschlossen
  /// wurde. Braucht in Navidrome Admin-Rechte.
  Future<bool> startScanAndWait({
    Duration timeout = const Duration(seconds: 90),
  }) async {
    await _request('startScan', {'fullScan': 'true'});
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(seconds: 2));
      final response = await _request('getScanStatus');
      final status = response['scanStatus'];
      if (status is Map && status['scanning'] != true) return true;
    }
    return false;
  }

  /// Holt den aktuellen Dateipfad eines Songs frisch vom Server (statt aus
  /// dem lokalen Cache). Navidrome liefert hier standardmäßig einen
  /// SIMULIERTEN Pfad (Artist/Album/Titel), der nicht zur echten Datei
  /// passt; den echten Pfad gibt es nur, wenn für den Player in Navidrome
  /// "Report Real Path" aktiviert ist.
  Future<String?> fetchSongPath(String songId) async {
    final response = await _request('getSong', {'id': songId});
    final song = response['song'];
    if (song is Map && song['path'] != null) {
      return song['path'].toString();
    }
    return null;
  }

  /// Stößt einen Bibliotheks-Scan auf dem Server an (Navidrome: nur mit
  /// Admin-Rechten), damit geänderte Tags zeitnah sichtbar werden.
  Future<void> startScan() async {
    await _request('startScan');
  }

  /// Schickt geänderte Tags an den eigenen Tag-Editor-Dienst (api_server.py
  /// auf dem Server). Navidrome selbst kann keine Tags schreiben - der
  /// Dienst ändert die Datei direkt auf dem Server, ohne dass die
  /// Audiodatei übertragen werden muss.
  ///
  /// [relativePath] ist der Pfad der Datei relativ zum Musikordner
  /// (so wie ihn Navidrome pro Song liefert).
  Future<void> editTags({
    required String relativePath,
    required Map<String, String> tags,
  }) async {
    final config = _config;
    if (config == null) throw Exception('Server not configured');

    final baseUrl = config.normalizedTagEditorUrl;
    final apiKey = config.tagEditorApiKey?.trim();
    if (baseUrl == null || apiKey == null || apiKey.isEmpty) {
      throw Exception(
          'Der Tag-Editor ist für diesen Server nicht eingerichtet (URL und API-Key fehlen).');
    }

    try {
      await _dio.post(
        '$baseUrl/edit-tags',
        data: {'path': relativePath, 'tags': tags},
        options: Options(
          headers: {'X-Tag-Editor-Key': apiKey},
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
        ),
      );
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 401) {
        throw Exception('Der API-Key des Tag-Editors ist falsch.');
      }
      if (status == 400) {
        final data = e.response?.data;
        final detail = (data is Map && data['error'] != null)
            ? data['error'].toString()
            : 'ungültige Anfrage';
        final hint = detail == 'invalid path'
            ? '\n\nGesendeter Pfad: $relativePath\n\nNavidrome liefert '
                'standardmäßig einen simulierten Pfad. Aktiviere in Navidrome '
                'unter Einstellungen → Player beim Musly-Player "Report Real '
                'Path".'
            : '';
        throw Exception('Tag-Editor hat die Anfrage abgelehnt: $detail$hint');
      }
      if (status != null && status >= 500) {
        final data = e.response?.data;
        final detail = (data is Map && data['error'] != null)
            ? data['error'].toString()
            : 'Serverfehler ($status)';
        throw Exception('Tag-Editor-Fehler: $detail');
      }
      if (status != null) {
        throw Exception(
            'Der Tag-Editor hat mit HTTP $status geantwortet (unerwartet). '
            'Prüfe URL und Reverse-Proxy-Konfiguration.');
      }
      final cause = (e.error ?? e.message ?? '').toString();
      if (cause.contains('HandshakeException') ||
          cause.contains('CERTIFICATE_VERIFY_FAILED') ||
          cause.contains('certificate')) {
        throw Exception(
            'Zertifikatsfehler beim Verbinden mit dem Tag-Editor. '
            'Ist "Selbstsignierte Zertifikate erlauben" für diesen Server '
            'aktiv? ($cause)');
      }
      throw Exception(
          'Tag-Editor nicht erreichbar (${e.type.name}: $cause). '
          'Prüfe URL und Netzwerk/VPN.');
    }
  }

  // ---- v139: Dateioperationen über den Tag-Editor-Dienst ------------------

  /// Gemeinsamer Aufruf des Tag-Editor-Dienstes für die neuen Endpunkte
  /// (/folders, /move, /delete). Fehlertexte wie bei [editTags].
  Future<dynamic> _tagEditorCall(String endpoint,
      {Map<String, dynamic>? body}) async {
    final config = _config;
    if (config == null) throw Exception('Server not configured');
    final baseUrl = config.normalizedTagEditorUrl;
    final apiKey = config.tagEditorApiKey?.trim();
    if (baseUrl == null || apiKey == null || apiKey.isEmpty) {
      throw Exception('Der Tag-Editor ist für diesen Server nicht '
          'eingerichtet (URL und API-Key fehlen).');
    }
    final options = Options(
      headers: {'X-Tag-Editor-Key': apiKey},
      contentType: Headers.jsonContentType,
      responseType: ResponseType.json,
    );
    try {
      final res = body == null
          ? await _dio.get('$baseUrl/$endpoint', options: options)
          : await _dio.post('$baseUrl/$endpoint',
              data: body, options: options);
      return res.data;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final data = e.response?.data;
      final detail = (data is Map && data['error'] != null)
          ? data['error'].toString()
          : null;
      if (status == 401) {
        throw Exception('Der API-Key des Tag-Editors ist falsch.');
      }
      if (status == 404) {
        throw Exception('Der Tag-Editor-Dienst kennt „/$endpoint“ noch '
            'nicht – bitte die neue api_server.py einspielen und den '
            'Container neu bauen.');
      }
      if (status != null) {
        throw Exception('Tag-Editor: ${detail ?? 'HTTP $status'}');
      }
      throw Exception('Tag-Editor nicht erreichbar '
          '(${(e.error ?? e.message ?? '').toString()}).');
    }
  }

  /// Alle Ordner unterhalb des Musik-Ordners (relativ, sortiert).
  Future<List<String>> tagEditorFolders() async {
    final data = await _tagEditorCall('folders');
    if (data is Map && data['folders'] is List) {
      return (data['folders'] as List).map((e) => e.toString()).toList();
    }
    return const [];
  }

  /// v142: Inhalt eines Ordners (Unterordner und Dateien). [dir] darf auch
  /// ein absoluter Server-Pfad sein; zurück kommt der relative Pfad.
  Future<({String dir, List<String> folders, List<String> files})>
      tagEditorList(String dir) async {
    final config = _config;
    if (config == null) throw Exception('Server not configured');
    final data = await _tagEditorCall(
        'list?dir=${Uri.encodeQueryComponent(dir)}');
    if (data is! Map) {
      return (dir: '', folders: const <String>[], files: const <String>[]);
    }
    List<String> strs(dynamic v) =>
        v is List ? v.map((e) => e.toString()).toList() : <String>[];
    return (
      dir: (data['dir'] ?? '').toString(),
      folders: strs(data['folders']),
      files: strs(data['files']),
    );
  }

  /// Verschiebt eine Datei in [targetDir] (relativ zum Musik-Ordner).
  /// Liefert den neuen relativen Pfad.
  Future<String?> moveSongFile({
    required String relativePath,
    required String targetDir,
  }) async {
    final data = await _tagEditorCall('move',
        body: {'path': relativePath, 'target': targetDir});
    return (data is Map) ? data['path']?.toString() : null;
  }

  // ---- v145: Audio-Cutter -------------------------------------------------

  /// Wellenform: Dauer (s) und normierte Spitzenwerte 0..1.
  Future<({double duration, List<double> peaks})> cutterWaveform(
      String relativePath,
      {int points = 600}) async {
    final data = await _tagEditorCall(
        'waveform?points=$points&path=${Uri.encodeQueryComponent(relativePath)}');
    if (data is! Map) return (duration: 0.0, peaks: const <double>[]);
    final peaks = (data['peaks'] is List)
        ? (data['peaks'] as List).map((e) => (e as num).toDouble()).toList()
        : <double>[];
    return (
      duration: (data['duration'] as num?)?.toDouble() ?? 0.0,
      peaks: peaks,
    );
  }

  /// Schneidet [start]..[end] (Sekunden) im Format [format]
  /// ("m4a128", "m4a320", "flac") vor. Liefert u. a. id, duration, size,
  /// replace_deletes, replace_changes_ext.
  Future<Map<String, dynamic>> cutterPrepare({
    required String relativePath,
    required double start,
    required double end,
    required String format,
  }) async {
    final data = await _tagEditorCall('cut/prepare', body: {
      'path': relativePath,
      'start': start,
      'end': end,
      'format': format,
    });
    return data is Map ? Map<String, dynamic>.from(data) : {};
  }

  /// Lädt die vorbereitete Datei für die Vorschau herunter.
  Future<void> cutterDownload(String id, String savePath) async {
    final config = _config;
    final baseUrl = config?.normalizedTagEditorUrl;
    final apiKey = config?.tagEditorApiKey?.trim();
    if (baseUrl == null || apiKey == null || apiKey.isEmpty) {
      throw Exception('Der Tag-Editor ist nicht eingerichtet.');
    }
    await _dio.download('$baseUrl/cut/file/$id', savePath,
        options: Options(headers: {'X-Tag-Editor-Key': apiKey}));
  }

  /// Übernimmt den Schnitt: [mode] "new" (neue Datei) oder "replace".
  /// Liefert den neuen relativen Pfad.
  Future<String?> cutterCommit({
    required String id,
    required String relativePath,
    required String mode,
  }) async {
    final data = await _tagEditorCall('cut/commit',
        body: {'id': id, 'path': relativePath, 'mode': mode});
    return data is Map ? data['path']?.toString() : null;
  }

  Future<void> cutterDiscard(String id) async {
    try {
      await _tagEditorCall('cut/discard', body: {'id': id});
    } catch (_) {}
  }

  /// Ersetzt die Titel einer Wiedergabeliste vollständig (Reihenfolge
  /// bleibt wie übergeben) – Subsonic "createPlaylist" mit playlistId.
  Future<void> replacePlaylistSongs(
      String playlistId, List<String> songIds) async {
    String url = _buildUrl('createPlaylist', {'playlistId': playlistId});
    for (final id in songIds) {
      url += '&songId=${Uri.encodeComponent(id)}';
    }
    final response = await _dio.get(url);
    final data = response.data;
    final decoded = data is String ? json.decode(data) : data;
    final r = decoded['subsonic-response'];
    if (r == null || r['status'] != 'ok') {
      throw Exception(r?['error']?['message'] ?? 'Wiedergabeliste: Fehler');
    }
  }

  /// v159: Kopiert eine Datei in [targetDir] (relativ zum Musik-Ordner).
  Future<String?> copySongFile({
    required String relativePath,
    required String targetDir,
  }) async {
    final data = await _tagEditorCall('copy',
        body: {'path': relativePath, 'target': targetDir});
    return (data is Map) ? data['path']?.toString() : null;
  }

  /// Löscht eine Datei dauerhaft vom Server.
  Future<void> deleteSongFile({required String relativePath}) async {
    await _tagEditorCall('delete', body: {'path': relativePath});
  }

  /// Liefert die jeweils "andere" konfigurierte Server-Adresse (LAN↔WAN),
  /// falls vorhanden - Grundlage für den automatischen Retry-Fallback in
  /// [_request], wenn die aktuell aktive Adresse fehlschlägt (z. B. DNS-
  /// Auflösung von navidrome.internal schlägt vorübergehend fehl, während
  /// Tailscale/das Heimnetz gerade neu verhandelt).
  String? _alternateBaseUrl() {
    if (_config == null) return null;
    final lan = _config!.normalizedLanUrl;
    final wan = _config!.normalizedUrl;
    if (lan == null || lan.isEmpty) return null;
    if (activeBaseUrl == wan) return lan;
    if (activeBaseUrl == lan) return wan;
    return null;
  }

  Future<Map<String, dynamic>> _request(
    String endpoint, [
    Map<String, String>? params,
  ]) {
    return _requestInternal(endpoint, params, allowFallbackRetry: true);
  }

  Future<Map<String, dynamic>> _requestInternal(
    String endpoint,
    Map<String, String>? params, {
    required bool allowFallbackRetry,
  }) async {
    final url = _buildUrl(endpoint, params);

    try {
      final response = await _dio.get(url);
      final data = response.data;

      if (data is String) {
        return json.decode(data);
      }

      final subsonicResponse = data['subsonic-response'];
      if (subsonicResponse == null) {
        throw Exception('Invalid response format');
      }

      if (subsonicResponse['status'] != 'ok') {
        final error = subsonicResponse['error'];
        throw Exception(error?['message'] ?? 'Unknown error');
      }

      return subsonicResponse;
    } on DioException catch (e) {
      final isConnectionIssue = e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.connectionError;

      if (allowFallbackRetry && isConnectionIssue) {
        final alternate = _alternateBaseUrl();
        if (alternate != null) {
          debugPrint(
              '[Subsonic] "$endpoint" failed via $activeBaseUrl (${e.type.name}), retrying via $alternate');
          _activeBaseUrl = alternate;
          return _requestInternal(endpoint, params,
              allowFallbackRetry: false);
        }
      }

      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          throw Exception('Connection timed out. Check your server URL.');
        case DioExceptionType.connectionError:
          final cause = e.error?.toString() ?? '';
          if (cause.contains('HandshakeException') ||
              cause.contains('CERTIFICATE_VERIFY_FAILED') ||
              cause.contains('SSL')) {
            throw Exception(
                'SSL certificate error. Enable "Allow Self-Signed Certificates" for custom CA servers.');
          }
          throw Exception(
              'Cannot connect to server. Check the URL and your internet connection.');
        case DioExceptionType.badResponse:
          final status = e.response?.statusCode;
          if (status == 401 || status == 403) {
            throw Exception('Invalid username or password.');
          }
          if (status == 404) {
            throw Exception('Server not found. Check your URL path.');
          }
          if (status != null && status >= 500) {
            throw Exception(
                'Server error ($status). The server failed to process the request.');
          }
          throw Exception('Request failed (HTTP $status).');
        default:
          throw Exception('Network error. Check your connection.');
      }
    }
  }

  Future<bool> ping() async {
    try {
      await _request('ping');
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<PingResult> pingWithError() async {
    if (_jellyfin != null) return _jellyfin!.pingWithError();
    if (_youtube != null) return _youtube!.pingWithError();
    try {
      final response = await _request('ping');
      String? type = response['type'] as String?;
      final serverVersion = response['serverVersion'] as String?;
      final isOpenSubsonic = response['openSubsonic'] == true ||
          response['openSubsonic'] == 'true';

      if (type != null) {
        final lower = type.toLowerCase();
        if (lower.contains('octofiesta') ||
            lower.contains('octo-fiesta') ||
            lower.contains('fiesta')) {
          type = 'Octo-Fiesta';
        }
      } else if (isOpenSubsonic) {
        type = 'OpenSubsonic';
      }

      return PingResult(
        success: true,
        serverType: type,
        serverVersion: serverVersion,
      );
    } catch (e) {
      return PingResult(success: false, error: e.toString());
    }
  }

  Future<List<MusicFolder>> getMusicFolders() async {
    if (_jellyfin != null) {
      final libs = await _jellyfin!.getMusicLibraries();
      return libs
          .map(
            (l) => MusicFolder(
              id: l['Id']?.toString() ?? '',
              name: l['Name']?.toString() ?? 'Music',
            ),
          )
          .toList();
    }
    try {
      final response = await _request('getMusicFolders');
      final folders = <MusicFolder>[];

      final foldersData = response['musicFolders']?['musicFolder'];
      if (foldersData is List) {
        folders.addAll(
          foldersData.map(
            (f) => MusicFolder.fromJson(f as Map<String, dynamic>),
          ),
        );
      }

      return folders;
    } catch (e) {
      return [];
    }
  }

  String getCoverArtUrl(String? coverArt, {int size = 300}) {
    if (!AdvancedSettings.instance.loadCovers) return ''; // 1.36.0
    if (_jellyfin != null) {
      return _jellyfin!.getCoverArtUrl(coverArt, size: size);
    }
    if (_youtube != null) return _youtube!.getCoverArtUrl(coverArt, size: size);
    if (coverArt == null || _config == null) {
      return '';
    }
    if (coverArt.startsWith('http://') || coverArt.startsWith('https://')) {
      return coverArt;
    }
    _ensureStableAuthParams();

    final params = Map<String, String>.from(
      _stableAuthParams ?? _getAuthParams(),
    );
    params['id'] = coverArt;
    if (size > 0) {
      params['size'] = size.toString();
    }

    if (_config!.selectedMusicFolderIds.isNotEmpty) {
      params['musicFolderId'] = _config!.selectedMusicFolderIds.first;
    }

    final queryString = params.entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');

    return '$activeBaseUrl/rest/getCoverArt?$queryString';
  }

  String getDownloadUrl(String songId) {
    return _buildUrl('download', {'id': songId});
  }

  String getStreamUrl(String songId, {int? maxBitRate, String? format}) {
    if (_jellyfin != null) {
      return _jellyfin!
          .getStreamUrl(songId, maxBitRate: maxBitRate, format: format);
    }
    if (_youtube != null) return _youtube!.getStreamUrl(songId);
    final params = <String, String>{'id': songId};
    if (maxBitRate != null && maxBitRate > 0) {
      params['maxBitRate'] = maxBitRate.toString();
    }
    if (format != null && format.isNotEmpty && format != 'raw') {
      params['format'] = format;
    } else if (maxBitRate == null || maxBitRate <= 0) {
      // 1.26.2: Original ausdrücklich verlangen. Ohne diese Angabe darf der
      // Server nach seinen eigenen Player-Einstellungen umrechnen.
      params['format'] = 'raw';
    }
    return _buildUrl('stream', params);
  }

  Future<List<Artist>> getArtists() async {
    if (_jellyfin != null) return _jellyfin!.getArtists();
    if (_youtube != null) return _youtube!.getArtists();
    final response = await _request('getArtists');
    final rawArtists = <Artist>[];

    final artistsData = response['artists']?['index'];
    if (artistsData is List) {
      for (final index in artistsData) {
        final indexArtists = index['artist'];
        if (indexArtists is List) {
          for (final a in indexArtists) {
            if (a is! Map<String, dynamic>) continue;

            final participants = ArtistRef.parseList(a['artists']);
            if (participants != null && participants.length > 1) {
              for (final p in participants) {
                rawArtists.add(Artist(
                  id: p.id.isNotEmpty ? p.id : a['id']?.toString() ?? '',
                  name: p.name,
                  coverArt: p.effectiveCoverArt ?? a['coverArt']?.toString(),
                  albumCount: a['albumCount'] as int?,
                  artistImageUrl: a['artistImageUrl']?.toString(),
                ));
              }
              continue;
            }

            final name = a['name']?.toString() ?? '';
            final splits = ArtistRef.splitArtistNames(name);
            if (splits.length > 1) {
              for (final s in splits) {
                rawArtists.add(Artist(
                  id: a['id']?.toString() ?? '',
                  name: s,
                  coverArt: a['coverArt']?.toString(),
                  albumCount: a['albumCount'] as int?,
                  artistImageUrl: a['artistImageUrl']?.toString(),
                ));
              }
            } else {
              rawArtists.add(Artist.fromJson(a));
            }
          }
        }
      }
    }

    final uniqueMap = <String, Artist>{};
    for (final artist in rawArtists) {
      final key = artist.name.trim().toLowerCase();
      if (key.isEmpty) continue;
      if (!uniqueMap.containsKey(key)) {
        uniqueMap[key] = artist;
      } else {
        final existing = uniqueMap[key]!;
        if ((existing.id.isEmpty && artist.id.isNotEmpty) ||
            (existing.coverArt == null && artist.coverArt != null)) {
          uniqueMap[key] = Artist(
            id: artist.id.isNotEmpty ? artist.id : existing.id,
            name: existing.name,
            coverArt: artist.coverArt ?? existing.coverArt,
            albumCount: (existing.albumCount ?? 0) + (artist.albumCount ?? 0),
            artistImageUrl: artist.artistImageUrl ?? existing.artistImageUrl,
          );
        }
      }
    }

    final result = uniqueMap.values.toList();
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  Future<List<Song>> getAllSongs() async {
    if (_jellyfin != null) return _jellyfin!.getAllSongs();

    return [];
  }

  Future<Artist> getArtist(String id) async {
    final response = await _request('getArtist', {'id': id});
    return Artist.fromJson(response['artist'] as Map<String, dynamic>);
  }

  Future<ArtistInfo?> getArtistInfo(String id) async {
    try {
      final response = await _request('getArtistInfo2', {'id': id});
      if (response['artistInfo2'] != null) {
        return ArtistInfo.fromJson(
            response['artistInfo2'] as Map<String, dynamic>);
      }
    } catch (_) {}

    try {
      final response = await _request('getArtistInfo', {'id': id});
      if (response['artistInfo'] != null) {
        return ArtistInfo.fromJson(
            response['artistInfo'] as Map<String, dynamic>);
      }
    } catch (_) {}

    return null;
  }

  Future<List<Album>> getAlbumList({
    String type = 'recent',
    int size = 20,
    int offset = 0,
  }) async {
    if (_jellyfin != null) {
      return _jellyfin!.getAlbumList(type: type, size: size, offset: offset);
    }
    if (_youtube != null) {
      return _youtube!.getAlbumList(type: type, size: size, offset: offset);
    }
    final response = await _request('getAlbumList2', {
      'type': type,
      'size': size.toString(),
      'offset': offset.toString(),
    });

    final albumsData = response['albumList2']?['album'];
    if (albumsData is List) {
      return albumsData
          .map((a) => Album.fromJson(a as Map<String, dynamic>))
          .toList();
    }

    return [];
  }

  Future<Album> getAlbum(String id) async {
    if (_jellyfin != null) return _jellyfin!.getAlbum(id);
    if (_youtube != null) return _youtube!.getAlbum(id);
    final response = await _request('getAlbum', {'id': id});
    return Album.fromJson(response['album'] as Map<String, dynamic>);
  }

  Future<List<Song>> getAlbumSongs(String albumId) async {
    if (_jellyfin != null) return _jellyfin!.getAlbumSongs(albumId);
    if (_youtube != null) return _youtube!.getAlbumSongs(albumId);
    final response = await _request('getAlbum', {'id': albumId});
    final songsData = response['album']?['song'];
    if (songsData is List) {
      return songsData
          .map((s) => Song.fromJson(s as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<Album>> getArtistAlbums(String artistId) async {
    if (_jellyfin != null) return _jellyfin!.getArtistAlbums(artistId);
    if (_youtube != null) return _youtube!.getArtistAlbums(artistId);
    final response = await _request('getArtist', {'id': artistId});
    final albumsData = response['artist']?['album'];
    if (albumsData is List) {
      return albumsData
          .map((a) => Album.fromJson(a as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<Playlist>> getPlaylists() async {
    if (_jellyfin != null) return _jellyfin!.getPlaylists();
    if (_youtube != null) return _youtube!.getPlaylists();
    final response = await _request('getPlaylists');
    final playlistsData = response['playlists']?['playlist'];
    if (playlistsData is List) {
      return playlistsData
          .map((p) => Playlist.fromJson(p as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<Playlist> getPlaylist(String id) async {
    if (_jellyfin != null) return _jellyfin!.getPlaylist(id);
    if (_youtube != null) return _youtube!.getPlaylist(id);
    final response = await _request('getPlaylist', {'id': id});
    return Playlist.fromJson(response['playlist'] as Map<String, dynamic>);
  }

  Future<void> createPlaylist({
    required String name,
    String? comment,
    List<String>? songIds,
  }) async {
    if (_jellyfin != null) {
      await _jellyfin!
          .createPlaylist(name: name, comment: comment, songIds: songIds);
      return;
    }
    if (_youtube != null) {
      await _youtube!
          .createPlaylist(name: name, comment: comment, songIds: songIds);
      return;
    }

    String url = _buildUrl('createPlaylist', {'name': name});
    if (songIds != null && songIds.isNotEmpty) {
      for (final songId in songIds) {
        url += '&songId=${Uri.encodeComponent(songId)}';
      }
    }

    try {
      final response = await _dio.get(url);
      final data = response.data;

      final decoded = data is String ? json.decode(data) : data;
      final subsonicResponse = decoded['subsonic-response'];
      if (subsonicResponse == null) {
        throw Exception('Invalid response format');
      }

      if (subsonicResponse['status'] != 'ok') {
        final error = subsonicResponse['error'];
        throw Exception(error?['message'] ?? 'Unknown error');
      }
    } on DioException catch (e) {
      throw Exception('Network error: ${e.message}');
    }
  }

  Future<void> updatePlaylist({
    required String playlistId,
    String? name,
    String? comment,
    List<String>? songIdsToAdd,
    List<int>? songIndexesToRemove,
  }) async {
    if (_youtube != null) {
      await _youtube!.updatePlaylist(
        playlistId: playlistId,
        name: name,
        comment: comment,
        songIdsToAdd: songIdsToAdd,
        songIndexesToRemove: songIndexesToRemove,
      );
      return;
    }
    final params = <String, String>{'playlistId': playlistId};
    if (name != null) params['name'] = name;
    if (comment != null) params['comment'] = comment;

    String url = _buildUrl('updatePlaylist', params);

    if (songIdsToAdd != null && songIdsToAdd.isNotEmpty) {
      for (final songId in songIdsToAdd) {
        url += '&songIdToAdd=${Uri.encodeComponent(songId)}';
      }
    }

    if (songIndexesToRemove != null && songIndexesToRemove.isNotEmpty) {
      for (final index in songIndexesToRemove) {
        url += '&songIndexToRemove=${Uri.encodeComponent(index.toString())}';
      }
    }

    debugPrint('updatePlaylist URL: ${_sanitizeUrl(url)}');

    try {
      final response = await _dio.get(url);
      final data = response.data;

      final decoded = data is String ? json.decode(data) : data;
      final subsonicResponse = decoded['subsonic-response'];
      if (subsonicResponse == null) {
        throw Exception('Invalid response format');
      }

      if (subsonicResponse['status'] != 'ok') {
        final error = subsonicResponse['error'];
        throw Exception(error?['message'] ?? 'Unknown error');
      }

      debugPrint('updatePlaylist successful');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status != null && status >= 500) {
        throw Exception(
            'Server error ($status). The server failed to process the request.');
      }
      throw Exception('Network error. Check your connection.');
    }
  }

  Future<void> deletePlaylist(String id) async {
    if (_jellyfin != null) {
      await _jellyfin!.deletePlaylist(id);
      return;
    }
    if (_youtube != null) {
      await _youtube!.deletePlaylist(id);
      return;
    }
    await _request('deletePlaylist', {'id': id});
  }

  Future<SearchResult> search(
    String query, {
    int artistCount = 20,
    int albumCount = 20,
    int songCount = 20,
  }) async {
    if (_jellyfin != null) {
      return _jellyfin!.search(query,
          songCount: songCount,
          albumCount: albumCount,
          artistCount: artistCount);
    }
    if (_youtube != null) {
      return _youtube!.search(query,
          songCount: songCount,
          albumCount: albumCount,
          artistCount: artistCount);
    }
    final response = await _request('search3', {
      'query': query,
      'artistCount': artistCount.toString(),
      'albumCount': albumCount.toString(),
      'songCount': songCount.toString(),
    });

    final searchResult = response['searchResult3'];
    debugPrint('SubsonicService: search3 response: searchResult=$searchResult');

    var artistList = searchResult?['artist'];
    var albumList = searchResult?['album'];
    var songList = searchResult?['song'];

    if (artistList != null && artistList is! List) {
      artistList = [artistList];
    }
    if (albumList != null && albumList is! List) {
      albumList = [albumList];
    }
    if (songList != null && songList is! List) {
      songList = [songList];
    }

    final artists = (artistList as List?)
            ?.map((a) => Artist.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final albums = (albumList as List?)
            ?.map((a) => Album.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final songs = (songList as List?)
            ?.map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList() ??
        [];

    debugPrint(
        'SubsonicService: search3 parsed: ${artists.length} artists, ${albums.length} albums, ${songs.length} songs');
    return SearchResult(artists: artists, albums: albums, songs: songs);
  }

  Future<List<Song>> getRandomSongs({int size = 20, String? genre}) async {
    if (_jellyfin != null) {
      return _jellyfin!.getRandomSongs(size: size, genre: genre);
    }
    if (_youtube != null) {
      return _youtube!.getRandomSongs(size: size, genre: genre);
    }
    final params = <String, String>{'size': size.toString()};
    if (genre != null) params['genre'] = genre;

    final response = await _request('getRandomSongs', params);
    final songsData = response['randomSongs']?['song'];
    if (songsData is List) {
      return songsData
          .map((s) => Song.fromJson(s as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<void> star({String? id, String? albumId, String? artistId}) async {
    if (_jellyfin != null) {
      await _jellyfin!.star(id: id, albumId: albumId, artistId: artistId);
      return;
    }
    if (_youtube != null) {
      await _youtube!.star(id: id, albumId: albumId, artistId: artistId);
      return;
    }
    final params = <String, String>{};
    if (id != null) params['id'] = id;
    if (albumId != null) params['albumId'] = albumId;
    if (artistId != null) params['artistId'] = artistId;
    await _request('star', params);
  }

  Future<void> unstar({String? id, String? albumId, String? artistId}) async {
    if (_jellyfin != null) {
      await _jellyfin!.unstar(id: id, albumId: albumId, artistId: artistId);
      return;
    }
    if (_youtube != null) {
      await _youtube!.unstar(id: id, albumId: albumId, artistId: artistId);
      return;
    }
    final params = <String, String>{};
    if (id != null) params['id'] = id;
    if (albumId != null) params['albumId'] = albumId;
    if (artistId != null) params['artistId'] = artistId;
    await _request('unstar', params);
  }

  Future<void> setRating(String id, int rating) async {
    if (rating < 0 || rating > 5) {
      throw ArgumentError('Rating must be between 0 and 5');
    }
    await _request('setRating', {'id': id, 'rating': rating.toString()});
  }

  Future<SearchResult> getStarred() async {
    if (_jellyfin != null) return _jellyfin!.getStarred();
    if (_youtube != null) return _youtube!.getStarred();
    final response = await _request('getStarred2');
    final starred = response['starred2'];

    final artists = (starred?['artist'] as List?)
            ?.map((a) => Artist.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final albums = (starred?['album'] as List?)
            ?.map((a) => Album.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final songs = (starred?['song'] as List?)
            ?.map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList() ??
        [];

    return SearchResult(artists: artists, albums: albums, songs: songs);
  }

  Future<void> scrobble(String id, {bool submission = true}) async {
    if (_jellyfin != null) {
      await _jellyfin!.scrobble(id, submission: submission);
      return;
    }
    if (_youtube != null) {
      await _youtube!.scrobble(id, submission: submission);
      return;
    }
    await _request('scrobble', {'id': id, 'submission': submission.toString()});
  }

  Future<Map<String, dynamic>?> getLyrics({
    String? artist,
    String? title,
    String? id,
    int? duration,
  }) async {
    if (_jellyfin != null && id != null) {
      final result = await _jellyfin!.getLyrics(id);
      if (result != null && result.containsKey('value')) return result;
    }
    if (_youtube != null) {
      if (title != null && title.isNotEmpty) {
        final lrc = await LrcLibService().searchLyrics(
          artist: artist,
          title: title,
          durationSeconds: duration,
        );
        if (lrc != null) return lrc;
      }
      if (id != null && id.isNotEmpty) {
        return await getLyricsBySongId(id);
      }
      return null;
    }
    try {
      final params = <String, String>{};
      if (artist != null) params['artist'] = artist;
      if (title != null) params['title'] = title;

      final response = await _request('getLyrics', params);
      final lyrics = response['lyrics'] as Map<String, dynamic>?;
      if (lyrics != null && lyrics.isNotEmpty) return lyrics;
    } catch (_) {}

    if (title != null && title.isNotEmpty) {
      return await LrcLibService().searchLyrics(
        artist: artist,
        title: title,
        durationSeconds: duration,
      );
    }
    return null;
  }

  Future<Map<String, dynamic>?> getLyricsBySongId(String songId) async {
    if (_jellyfin != null) {
      final result = await _jellyfin!.getLyrics(songId);
      if (result != null && result.containsKey('structuredLyrics')) {
        return result;
      }
      return null;
    }
    if (_youtube != null) {
      final song = await LibraryDatabaseService().getSong(songId);
      if (song != null && song.title.isNotEmpty) {
        final lrc = await LrcLibService().searchLyrics(
          artist: song.artist,
          title: song.tagTitle,
          durationSeconds: song.duration,
        );
        if (lrc != null) return lrc;
      }
      final info = await YtDlpService().getVideoInfo(songId);
      if (info != null &&
          (info['title'] != null || info['fulltitle'] != null)) {
        final title = (info['title'] ?? info['fulltitle']) as String;
        final artist = info['artist'] ?? info['uploader'] ?? info['channel'];
        return await LrcLibService().searchLyrics(
          artist: artist as String?,
          title: title,
          durationSeconds: info['duration'] as int?,
        );
      }
      return null;
    }
    try {
      final response = await _request('getLyricsBySongId', {'id': songId});
      return response['lyricsList'] as Map<String, dynamic>?;
    } catch (e) {
      return null;
    }
  }

  Future<List<Genre>> getGenres() async {
    if (_jellyfin != null) return _jellyfin!.getGenres();
    if (_youtube != null) return _youtube!.getGenres();
    final response = await _request('getGenres');
    final genresData = response['genres']?['genre'];
    if (genresData is List) {
      return genresData
          .map((g) => Genre.fromJson(g as Map<String, dynamic>))
          .where((g) => g.value.isNotEmpty)
          .toList()
        ..sort((a, b) => a.value.compareTo(b.value));
    }
    return [];
  }

  Future<List<Song>> getSongsByGenre(
    String genre, {
    int count = 50,
    int offset = 0,
  }) async {
    if (_jellyfin != null) {
      return _jellyfin!.getSongsByGenre(genre, size: count, offset: offset);
    }
    if (_youtube != null) {
      return _youtube!.getSongsByGenre(genre, size: count, offset: offset);
    }
    final response = await _request('getSongsByGenre', {
      'genre': genre,
      'count': count.toString(),
      'offset': offset.toString(),
    });
    final songsData = response['songsByGenre']?['song'];
    if (songsData is List) {
      return songsData
          .map((s) => Song.fromJson(s as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<Album>> getAlbumsByGenre(
    String genre, {
    int size = 50,
    int offset = 0,
  }) async {
    if (_jellyfin != null) {
      return _jellyfin!.getAlbumsByGenre(genre, size: size, offset: offset);
    }
    if (_youtube != null) {
      return _youtube!.getAlbumsByGenre(genre, size: size, offset: offset);
    }
    try {
      final response = await _request('getAlbumList2', {
        'type': 'byGenre',
        'genre': genre,
        'size': size.toString(),
        'offset': offset.toString(),
      });
      final albumsData = response['albumList2']?['album'];
      if (albumsData is List) {
        return albumsData
            .map((a) => Album.fromJson(a as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  Future<Map<String, dynamic>> jukeboxControl(
    String action, {
    int? index,
    int? offset,
    List<String>? ids,
    double? gain,
  }) async {
    final params = <String, String>{'action': action};
    if (index != null) params['index'] = index.toString();
    if (offset != null) params['offset'] = offset.toString();
    if (gain != null) params['gain'] = gain.toStringAsFixed(2);

    String url = _buildUrl('jukeboxControl', params);
    if (ids != null) {
      for (final id in ids) {
        url += '&id=${Uri.encodeComponent(id)}';
      }
    }

    try {
      final response = await _dio.get(url);
      final data = response.data;
      final sr = data is String
          ? json.decode(data)['subsonic-response']
          : data['subsonic-response'];
      if (sr == null || sr['status'] != 'ok') {
        throw Exception(sr?['error']?['message'] ?? 'Jukebox error');
      }
      return sr['jukeboxStatus'] as Map<String, dynamic>? ??
          sr['jukeboxPlaylist'] as Map<String, dynamic>? ??
          {};
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status != null && status >= 500) {
        throw Exception(
            'Server error ($status). The server failed to process the request.');
      }
      throw Exception('Network error. Check your connection.');
    }
  }

  Future<Map<String, dynamic>> jukeboxGet() => jukeboxControl('get');
  Future<Map<String, dynamic>> jukeboxStatus() => jukeboxControl('status');
  Future<Map<String, dynamic>> jukeboxStart() => jukeboxControl('start');
  Future<Map<String, dynamic>> jukeboxStop() => jukeboxControl('stop');
  Future<Map<String, dynamic>> jukeboxSkip(int index, {int offset = 0}) =>
      jukeboxControl('skip', index: index, offset: offset);
  Future<Map<String, dynamic>> jukeboxAdd(List<String> ids) =>
      jukeboxControl('add', ids: ids);
  Future<Map<String, dynamic>> jukeboxClear() => jukeboxControl('clear');
  Future<Map<String, dynamic>> jukeboxSet(List<String> ids) =>
      jukeboxControl('set', ids: ids);
  Future<Map<String, dynamic>> jukeboxShuffle() => jukeboxControl('shuffle');
  Future<Map<String, dynamic>> jukeboxRemove(int index) =>
      jukeboxControl('remove', index: index);
  Future<Map<String, dynamic>> jukeboxSetGain(double gain) =>
      jukeboxControl('setGain', gain: gain);

  Future<List<RadioStation>> getInternetRadioStations() async {
    try {
      final response = await _request('getInternetRadioStations');
      final stationsData =
          response['internetRadioStations']?['internetRadioStation'];
      if (stationsData is List) {
        return stationsData
            .map((s) => RadioStation.fromJson(s as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  Future<void> createInternetRadioStation({
    required String name,
    required String streamUrl,
    String? homePageUrl,
  }) async {
    final params = <String, String>{'name': name, 'streamUrl': streamUrl};
    if (homePageUrl != null && homePageUrl.isNotEmpty) {
      params['homepageUrl'] = homePageUrl;
    }
    await _request('createInternetRadioStation', params);
  }

  Future<void> updateInternetRadioStation({
    required String id,
    required String name,
    required String streamUrl,
    String? homePageUrl,
  }) async {
    final params = <String, String>{
      'id': id,
      'name': name,
      'streamUrl': streamUrl,
    };
    if (homePageUrl != null && homePageUrl.isNotEmpty) {
      params['homepageUrl'] = homePageUrl;
    }
    await _request('updateInternetRadioStation', params);
  }

  Future<void> deleteInternetRadioStation(String id) async {
    await _request('deleteInternetRadioStation', {'id': id});
  }

  Future<List<Song>> getSimilarSongs(String id, {int count = 50}) async {
    if (_jellyfin != null) return _jellyfin!.getSimilarSongs(id, count: count);
    if (_youtube != null) return _youtube!.getSimilarSongs(id, count: count);
    try {
      final response = await _request('getSimilarSongs2', {
        'id': id,
        'count': count.toString(),
      });
      final songsData = response['similarSongs2']?['song'];
      if (songsData is List) {
        return songsData
            .map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      try {
        final response = await _request('getSimilarSongs', {
          'id': id,
          'count': count.toString(),
        });
        final songsData = response['similarSongs']?['song'];
        if (songsData is List) {
          return songsData
              .map((s) => Song.fromJson(s as Map<String, dynamic>))
              .toList();
        }
      } catch (_) {}
      return [];
    }
  }

  Future<List<Song>> getArtistTopSongs(
    String artistId, {
    int count = 50,
  }) async {
    if (_jellyfin != null) {
      return _jellyfin!.getArtistTopSongs(artistId, count: count);
    }
    if (_youtube != null) {
      return _youtube!.getArtistTopSongs(artistId, count: count);
    }
    try {
      final artist = await getArtist(artistId);

      final response = await _request('getTopSongs', {
        'artist': artist.name,
        'count': count.toString(),
      });
      final songsData = response['topSongs']?['song'];
      if (songsData is List) {
        return songsData
            .map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      try {
        final albums = await getArtistAlbums(artistId);
        if (albums.isEmpty) return [];

        final songs = <Song>[];
        for (final album in albums.take(3)) {
          final albumSongs = await getAlbumSongs(album.id);
          songs.addAll(albumSongs);
          if (songs.length >= count) break;
        }
        return songs.take(count).toList();
      } catch (_) {
        return [];
      }
    }
  }
}

class SearchResult {
  final List<Artist> artists;
  final List<Album> albums;
  final List<Song> songs;
  final List<Song>? youtubeVideos;

  SearchResult({
    required this.artists,
    required this.albums,
    required this.songs,
    this.youtubeVideos,
  });

  bool get isEmpty =>
      artists.isEmpty &&
      albums.isEmpty &&
      songs.isEmpty &&
      (youtubeVideos == null || youtubeVideos!.isEmpty);
}

class _TlsHttpOverrides extends HttpOverrides {
  final HttpClient Function() _factory;

  _TlsHttpOverrides(this._factory);

  @override
  HttpClient createHttpClient(SecurityContext? context) => _factory();
}

class _RealHttpOverrides extends HttpOverrides {}
