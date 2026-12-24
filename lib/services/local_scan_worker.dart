import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// 1.29.0: Der Teil des lokalen Scans, der Dateien liest. Kommt ohne Flutter
/// aus und läuft in einem eigenen Isolate, damit die Oberfläche flüssig bleibt.

/// Dateiendungen, die der Scan als Musik aufnimmt.
const localAudioExtensions = {
  '.mp3', '.flac', '.m4a', '.m4b', '.aac', '.ogg', '.oga', '.opus', //
  '.wav', '.weba', '.mka', '.amr', '.ac3', '.wma',
};

/// Zusätzlich, wenn der Musly-Decoder gewählt ist. Android selbst spielt sie
/// nicht ab.
const localDecoderExtensions = {
  '.aif', '.aifc', '.aiff', '.alac', '.ape', '.au', '.awb', '.caf', //
  '.dff', '.dsf', '.dts', '.mpc', '.mp2', '.ra', '.tak', '.tta', '.wma',
  '.wv',
};

/// Zusätzlich, wenn "Videodateien scannen" an ist.
const localVideoExtensions = {
  '.mp4', '.m4v', '.mkv', '.webm', '.3gp', '.mov', '.ts', //
};

/// Die Angaben einer Datei, so wie sie in den Tags stehen.
class LocalTrack {
  final String path;
  final int size;
  final int modified;
  final String? title;
  final String? artist;
  final String? album;
  final String? albumArtist;
  final String? composer;
  final int? track;
  final int? year;
  final String? genre;
  final int? duration;
  final int? bitRate;

  /// Eingebettetes Cover, als Datei abgelegt.
  final String? cover;

  const LocalTrack({
    required this.path,
    required this.size,
    required this.modified,
    this.title,
    this.artist,
    this.album,
    this.albumArtist,
    this.composer,
    this.track,
    this.year,
    this.genre,
    this.duration,
    this.bitRate,
    this.cover,
  });

  factory LocalTrack.fromJson(Map<String, dynamic> j) => LocalTrack(
        path: j['p'] as String,
        size: j['s'] as int? ?? 0,
        modified: j['m'] as int? ?? 0,
        title: j['t'] as String?,
        artist: j['a'] as String?,
        album: j['al'] as String?,
        albumArtist: j['aa'] as String?,
        composer: j['c'] as String?,
        track: j['n'] as int?,
        year: j['y'] as int?,
        genre: j['g'] as String?,
        duration: j['d'] as int?,
        bitRate: j['b'] as int?,
        cover: j['i'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'p': path,
        's': size,
        'm': modified,
        if (title != null) 't': title,
        if (artist != null) 'a': artist,
        if (album != null) 'al': album,
        if (albumArtist != null) 'aa': albumArtist,
        if (composer != null) 'c': composer,
        if (track != null) 'n': track,
        if (year != null) 'y': year,
        if (genre != null) 'g': genre,
        if (duration != null) 'd': duration,
        if (bitRate != null) 'b': bitRate,
        if (cover != null) 'i': cover,
      };
}

/// Welche Ordner und Dateien der Scan berücksichtigt.
class LocalScanRules {
  final List<String> roots;
  final List<String> excluded;
  final bool hiddenFolders;
  final bool nomediaFolders;
  final bool videos;
  final bool muslyDecoder;

  const LocalScanRules({
    required this.roots,
    this.excluded = const [],
    this.hiddenFolders = false,
    this.nomediaFolders = false,
    this.videos = false,
    this.muslyDecoder = false,
  });

  bool isAudio(String path) {
    final ext = p.extension(path).toLowerCase();
    if (muslyDecoder && localDecoderExtensions.contains(ext)) return true;
    // WMA kann der Player von Android nicht abspielen.
    if (ext == '.wma' && Platform.isAndroid) return false;
    return localAudioExtensions.contains(ext) ||
        (videos && localVideoExtensions.contains(ext));
  }

  bool isExcluded(String path) => excluded.any((e) => _within(e, path));
  bool isInRoots(String path) => roots.any((r) => _within(r, path));

  static bool _within(String parent, String path) =>
      p.equals(parent, path) || p.isWithin(parent, path);
}

class LocalFileEntry {
  final String path;
  final int size;
  final int modified;
  const LocalFileEntry(this.path, this.size, this.modified);
}

class LocalWalkResult {
  final List<LocalFileEntry> files;

  /// Ordner -> Bilddatei wie folder.jpg oder cover.jpg.
  final Map<String, String> folderImages;
  const LocalWalkResult(this.files, this.folderImages);
}

/// Reihenfolge = Vorrang, wenn mehrere solche Bilder im Ordner liegen.
const _folderImageNames = ['folder', 'cover', 'albumart', 'front'];
const _folderImageExtensions = {'.jpg', '.jpeg', '.png', '.webp'};

/// Sammelt alle Musikdateien. Ordner, die sich nicht lesen lassen (z. B.
/// Android/data), werden übersprungen statt den ganzen Scan abzubrechen.
LocalWalkResult walkLocalFolders(LocalScanRules rules) {
  final files = <LocalFileEntry>[];
  final images = <String, String>{};
  final visited = <String>{};

  void walk(String dir, {required bool isRoot}) {
    if (!visited.add(p.normalize(dir)) || rules.isExcluded(dir)) return;
    if (!isRoot && !rules.hiddenFolders && p.basename(dir).startsWith('.')) {
      return;
    }
    final List<FileSystemEntity> entries;
    try {
      entries = Directory(dir).listSync(followLinks: false);
    } catch (_) {
      return;
    }
    if (!rules.nomediaFolders &&
        entries.any((e) => p.basename(e.path) == '.nomedia')) {
      return;
    }

    var bestImage = _folderImageNames.length;
    for (final entry in entries) {
      if (entry is Directory) {
        walk(entry.path, isRoot: false);
      } else if (entry is File) {
        final name = p.basename(entry.path);
        if (name.startsWith('.') && !rules.hiddenFolders) continue;
        if (rules.isAudio(name)) {
          final FileStat stat;
          try {
            stat = entry.statSync();
          } catch (_) {
            continue;
          }
          if (stat.type != FileSystemEntityType.file || stat.size == 0) {
            continue;
          }
          files.add(LocalFileEntry(
              entry.path, stat.size, stat.modified.millisecondsSinceEpoch));
        } else {
          final lower = name.toLowerCase();
          if (!_folderImageExtensions.contains(p.extension(lower))) continue;
          final rank =
              _folderImageNames.indexOf(p.basenameWithoutExtension(lower));
          if (rank >= 0 && rank < bestImage) {
            bestImage = rank;
            images[dir] = entry.path;
          }
        }
      }
    }
  }

  for (final root in rules.roots) {
    walk(root, isRoot: true);
  }
  return LocalWalkResult(files, images);
}

/// Liest die Tags der [files]; Cover landen in [artDir].
List<LocalTrack> readLocalTracks(List<LocalFileEntry> files, String? artDir) =>
    [for (final f in files) _readTrack(f, artDir)];

LocalTrack _readTrack(LocalFileEntry entry, String? artDir) {
  final file = File(entry.path);
  final t = _readTags(file, images: artDir != null);

  String? cover;
  final pictures = t?.pictures ?? const <Picture>[];
  if (artDir != null && pictures.isNotEmpty) {
    final picture = pictures.firstWhere(
        (e) => e.pictureType == PictureType.coverFront,
        orElse: () => pictures.first);
    if (picture.bytes.isNotEmpty) {
      // Gleiche Bilder (ein Album) teilen sich eine Datei.
      final ext = switch (picture.mimetype) {
        'image/png' => '.png',
        'image/webp' => '.webp',
        _ => '.jpg',
      };
      final target = File(p.join(artDir, '${md5.convert(picture.bytes)}$ext'));
      try {
        if (!target.existsSync()) target.writeAsBytesSync(picture.bytes);
        cover = target.path;
      } catch (_) {}
    }
  }

  return LocalTrack(
    path: entry.path,
    size: entry.size,
    modified: entry.modified,
    title: _clean(t?.title),
    artist: _clean(t?.artist),
    album: _clean(t?.album),
    albumArtist: _clean(t?.albumArtist),
    composer: _clean(t?.composer),
    track: t?.track,
    year: (t?.year ?? 0) > 0 ? t!.year : null,
    genre: _clean(t?.genre),
    duration: t?.duration?.inSeconds,
    bitRate: t?.bitRate,
    cover: cover,
  );
}

String? _clean(String? value) {
  final v = value?.replaceAll('\u0000', '').trim();
  return v == null || v.isEmpty ? null : v;
}

/// Eingebetteter Songtext der Datei oder null.
String? readEmbeddedLyrics(String path) =>
    _clean(_readTags(File(path), images: false)?.lyrics);

/// Songtext aus der .lrc-Datei mit demselben Namen im selben Ordner.
String? readLrcFile(String path) {
  final base = p.withoutExtension(path);
  for (final ext in const ['.lrc', '.LRC', '.Lrc']) {
    final file = File('$base$ext');
    try {
      if (!file.existsSync()) continue;
      final bytes = file.readAsBytesSync();
      var text = utf8.decode(bytes, allowMalformed: true);
      // Ältere Dateien sind oft Latin-1; dann sind Umlaute kein gültiges UTF-8.
      if (text.contains('\uFFFD')) text = latin1.decode(bytes);
      return _clean(text.replaceFirst('\uFEFF', ''));
    } catch (_) {}
  }
  return null;
}

class _Tags {
  String? title, artist, album, albumArtist, composer, genre, lyrics;
  int? track, year, bitRate;
  Duration? duration;
  List<Picture> pictures = const [];
}

_Tags? _readTags(File file, {required bool images}) {
  final ext = p.extension(file.path).toLowerCase();
  final out = _Tags();

  try {
    final Object tag; // ParserTag, vom Paket nicht exportiert
    try {
      tag = readAllMetadata(file, getImage: images);
    } catch (_) {
      // WAV kennt nur die einfache Variante.
      final m = readMetadata(file, getImage: images);
      return out
        ..title = m.title
        ..artist = m.artist
        ..album = m.album
        ..genre = m.genres.isEmpty ? null : m.genres.first
        ..track = m.trackNumber
        ..year = m.year?.year
        ..bitRate = m.bitrate
        ..duration = m.duration
        ..lyrics = m.lyrics
        ..pictures = m.pictures;
    }
    switch (tag) {
      case Mp3Metadata m:
        out
          ..title = m.songName
          ..artist = _clean(m.leadPerformer) ??
              _clean(m.bandOrOrchestra) ??
              m.originalArtist
          ..albumArtist = m.bandOrOrchestra
          ..composer = m.composer
          ..album = m.album
          ..genre = m.genres.isEmpty ? null : m.genres.first
          ..track = m.trackNumber
          ..year = m.originalReleaseYear ?? m.year
          ..bitRate = m.bitrate
          ..duration = m.duration
          ..lyrics = _clean(m.lyric) ??
              m.customMetadata.entries
                  .where((e) => e.key.toLowerCase().contains('lyrics'))
                  .map((e) => e.value)
                  .firstOrNull
          ..pictures = m.pictures;
      case VorbisMetadata m:
        out
          ..title = m.title.isEmpty ? null : m.title.first
          ..artist = m.artist.isEmpty ? null : m.artist.first
          ..composer = m.composer.isEmpty ? null : m.composer.join(', ')
          ..album = m.album.isEmpty ? null : m.album.first
          ..genre = m.genres.isEmpty ? null : m.genres.first
          ..track = m.trackNumber.isEmpty ? null : m.trackNumber.first
          ..year = m.date.isEmpty ? null : m.date.first.year
          ..bitRate = m.bitrate
          ..duration = m.duration
          ..lyrics = m.lyric
          ..pictures = m.pictures;
      case Mp4Metadata m:
        out
          ..title = m.title
          ..artist = m.artist
          ..album = m.album
          ..genre = m.genre
          ..track = m.trackNumber
          ..year = m.year?.year
          ..bitRate = m.bitrate
          ..duration = m.duration
          ..lyrics = m.lyrics
          ..pictures = [if (m.picture != null) m.picture!];
      default:
        break;
    }
  } catch (_) {
    return null;
  }

  // Das Paket trennt ARTIST und ALBUMARTIST bei FLAC/Ogg nicht und kennt bei
  // MP4 beides nicht. Diese Felder liest Musly deshalb selbst.
  final extra = readExtraTags(file, ext);
  if (extra != null) {
    final artists = extra['ARTIST'];
    if (artists != null && artists.isNotEmpty) out.artist = artists.join(', ');
    out.albumArtist = (extra['ALBUMARTIST'] ??
            extra['ALBUM ARTIST'] ??
            extra['ALBUM_ARTIST'])
        ?.join(', ');
    out.composer = extra['COMPOSER']?.join(', ') ?? out.composer;
    out.lyrics = _clean(out.lyrics) ??
        (extra['LYRICS'] ?? extra['UNSYNCEDLYRICS'])?.first;
  }
  return out;
}

/// Vorbis-Kommentare bzw. MP4-Felder in Großbuchstaben, oder null.
Map<String, List<String>>? readExtraTags(File file, String ext) {
  RandomAccessFile? raf;
  try {
    raf = file.openSync();
    switch (ext) {
      case '.flac':
        return _flacComments(raf);
      case '.ogg' || '.oga' || '.opus':
        return _oggComments(raf);
      case '.m4a' || '.m4b' || '.mp4' || '.m4v' || '.mov':
        return _mp4Fields(raf);
    }
  } catch (_) {
    // Beschädigte oder ungewöhnliche Datei: ohne Zusatzfelder weiter.
  } finally {
    try {
      raf?.closeSync();
    } catch (_) {}
  }
  return null;
}

const _maxTagBytes = 24 * 1024 * 1024;

Map<String, List<String>> _vorbisComments(Uint8List b, int offset) {
  final data = ByteData.sublistView(b);
  final out = <String, List<String>>{};
  var o = offset;
  o += 4 + data.getUint32(o, Endian.little); // Name des Programms
  final count = data.getUint32(o, Endian.little);
  o += 4;
  for (var i = 0; i < count && o + 4 <= b.length; i++) {
    final len = data.getUint32(o, Endian.little);
    o += 4;
    if (o + len > b.length) break;
    final eq = b.indexOf(0x3D, o);
    if (eq > o && eq < o + len) {
      final key = ascii
          .decode(b.sublist(o, eq), allowInvalid: true)
          .toUpperCase();
      if (key != 'METADATA_BLOCK_PICTURE') {
        final value =
            utf8.decode(b.sublist(eq + 1, o + len), allowMalformed: true);
        if (value.trim().isNotEmpty) {
          (out[key] ??= []).add(value.trim());
        }
      }
    }
    o += len;
  }
  return out;
}

Map<String, List<String>>? _flacComments(RandomAccessFile f) {
  if (ascii.decode(f.readSync(4), allowInvalid: true) != 'fLaC') return null;
  while (true) {
    final h = f.readSync(4);
    if (h.length < 4) return null;
    final len = (h[1] << 16) | (h[2] << 8) | h[3];
    if (h[0] & 0x7F == 4) return _vorbisComments(f.readSync(len), 0);
    if (h[0] & 0x80 != 0) return null;
    f.setPositionSync(f.positionSync() + len);
  }
}

Map<String, List<String>>? _oggComments(RandomAccessFile f) {
  // Die Kommentare sind das zweite Paket; es kann über mehrere Seiten gehen.
  final packet = BytesBuilder(copy: false);
  var index = 0;
  while (packet.length < _maxTagBytes) {
    final h = f.readSync(27);
    if (h.length < 27 || h[0] != 0x4F || h[1] != 0x67) return null;
    final lacing = f.readSync(h[26]);
    for (final size in lacing) {
      final part = f.readSync(size);
      if (index == 1) packet.add(part);
      if (size < 255) {
        if (index == 1) {
          final b = packet.takeBytes();
          final head = ascii.decode(b.sublist(0, 8), allowInvalid: true);
          if (head == 'OpusTags') return _vorbisComments(b, 8);
          if (head.substring(1, 7) == 'vorbis') return _vorbisComments(b, 7);
          return null;
        }
        index++;
      }
    }
  }
  return null;
}

Map<String, List<String>>? _mp4Fields(RandomAccessFile f) {
  // Sucht den Kasten [type] zwischen [start] und [end]: (Anfang, Ende) des
  // Inhalts.
  (int, int)? find(String type, int start, int end) {
    var pos = start;
    while (pos + 8 <= end) {
      f.setPositionSync(pos);
      final h = ByteData.sublistView(f.readSync(16));
      if (h.lengthInBytes < 8) return null;
      var size = h.getUint32(0);
      var head = 8;
      if (size == 1 && h.lengthInBytes >= 16) {
        size = h.getUint64(8);
        head = 16;
      } else if (size == 0) {
        size = end - pos;
      }
      if (size < head) return null;
      final name = latin1.decode(Uint8List.sublistView(h, 4, 8));
      if (name == type) return (pos + head, pos + size);
      pos += size;
    }
    return null;
  }

  var range = (0, f.lengthSync());
  for (final type in const ['moov', 'udta', 'meta', 'ilst']) {
    // "meta" hat vor seinen Kästen noch 4 Bytes Versionsangabe.
    final start = type == 'ilst' ? range.$1 + 4 : range.$1;
    final next = find(type, start, range.$2);
    if (next == null) return null;
    range = next;
  }

  const fields = {
    'aART': 'ALBUMARTIST',
    '\u00A9wrt': 'COMPOSER',
    '\u00A9ART': 'ARTIST',
    '\u00A9lyr': 'LYRICS',
  };
  final out = <String, List<String>>{};
  for (final MapEntry(key: type, value: name) in fields.entries) {
    final item = find(type, range.$1, range.$2);
    if (item == null) continue;
    final data = find('data', item.$1, item.$2);
    if (data == null || data.$2 - data.$1 <= 8) continue;
    f.setPositionSync(data.$1 + 8);
    final text = utf8.decode(f.readSync(data.$2 - data.$1 - 8),
        allowMalformed: true);
    if (text.trim().isNotEmpty) out[name] = [text.trim()];
  }
  return out;
}

/// Belegter und gesamter Platz in Bytes aus der Ausgabe von `df -P -k`.
({int used, int total})? parseDiskUsage(String output) {
  final lines =
      output.split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.length < 2) return null;
  final cells = lines.last.trim().split(RegExp(r'\s+'));
  if (cells.length < 6) return null;
  final total = int.tryParse(cells[1]);
  final free = int.tryParse(cells[3]);
  if (total == null || free == null || total <= 0) return null;
  return (used: (total - free) * 1024, total: total * 1024);
}

// ---- Extra-Infos in den Tags -----------------------------------------------

final _siteRegex = RegExp(
  r'(?:https?://|www\.)\S+'
  r'|\b(?:[a-z0-9-]+\.)*[a-z0-9-]{3,}\.(?:com|net|org|info|biz|xyz|online|site|club|fm|pk|ru)\b(?:/\S*)?',
  caseSensitive: false,
);
final _rateRegex = RegExp(r'\b\d{2,3}\s?kbps\b', caseSensitive: false);
final _bracketRegex = RegExp(r'\s*[(\[{]([^()\[\]{}]*)[)\]}]');
final _separatorRegex = RegExp(r'\s+[-–—~•:]+\s+|\s*\|+\s*');

/// Entfernt Webseiten und Angaben wie "320kbps" aus einem Tag. Bleibt dabei
/// nichts übrig, kommt der ursprüngliche Text zurück.
String hideTagExtras(String text) {
  bool isExtra(String s) => _siteRegex.hasMatch(s) || _rateRegex.hasMatch(s);
  if (!isExtra(text)) return text;

  // Klammern, in denen so etwas steht, verschwinden ganz.
  var s = text.replaceAllMapped(
      _bracketRegex, (m) => isExtra(m.group(1)!) ? '' : m.group(0)!);

  // Danach die betroffenen Abschnitte zwischen "-", "|" usw.
  final parts = <String>[];
  final separators = <String>[];
  var last = 0;
  for (final m in _separatorRegex.allMatches(s)) {
    parts.add(s.substring(last, m.start));
    separators.add(m.group(0)!);
    last = m.end;
  }
  parts.add(s.substring(last));

  final kept = StringBuffer();
  for (var i = 0; i < parts.length; i++) {
    if (parts[i].trim().isEmpty || isExtra(parts[i])) continue;
    if (kept.isNotEmpty) kept.write(i > 0 ? separators[i - 1] : ' ');
    kept.write(parts[i]);
  }
  s = kept.toString().trim();

  // Steht alles in einem Abschnitt, nur die Fundstellen selbst entfernen.
  if (s.isEmpty) {
    s = text
        .replaceAll(_siteRegex, '')
        .replaceAll(_rateRegex, '')
        .replaceAll(RegExp(r'[(\[{]\s*[)\]}]'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .replaceAll(RegExp(r'^[\s\-–—~•:|]+|[\s\-–—~•:|]+$'), '');
  }
  return s.isEmpty ? text : s;
}
