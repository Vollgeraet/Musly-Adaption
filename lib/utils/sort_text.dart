import '../services/advanced_settings.dart';

/// Text zum Sortieren nach den Regeln aus dem Tab "Erweitert": ohne
/// Groß-/Kleinschreibung, auf Wunsch ohne "The", "Der", … am Anfang und mit
/// Zahlen nach ihrem Wert.
class SortText implements Comparable<SortText> {
  final String text;
  final bool _natural;

  SortText(String? value, SortField field)
      : text = _strip((value ?? '').toLowerCase(), field),
        _natural = AdvancedSettings.instance.naturalSort;

  static String _strip(String text, SortField field) {
    final settings = AdvancedSettings.instance;
    final words = settings.ignoredWords;
    if (words.isEmpty || !settings.ignoreIn.contains(field)) return text;
    for (final word in words) {
      if (text.length > word.length + 1 && text.startsWith('$word ')) {
        return text.substring(word.length + 1).trimLeft();
      }
    }
    return text;
  }

  @override
  int compareTo(SortText other) =>
      _natural ? compareNatural(text, other.text) : text.compareTo(other.text);

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static int compareNatural(String a, String b) {
    var i = 0, j = 0;
    while (i < a.length && j < b.length) {
      final x = a.codeUnitAt(i), y = b.codeUnitAt(j);
      if (!_isDigit(x) || !_isDigit(y)) {
        if (x != y) return x - y;
        i++;
        j++;
        continue;
      }
      // Führende Nullen zählen nicht, danach gewinnt die längere Zahl. So
      // gehen auch Zahlen, die für int zu lang sind.
      while (i < a.length && a.codeUnitAt(i) == 0x30) {
        i++;
      }
      while (j < b.length && b.codeUnitAt(j) == 0x30) {
        j++;
      }
      final si = i, sj = j;
      while (i < a.length && _isDigit(a.codeUnitAt(i))) {
        i++;
      }
      while (j < b.length && _isDigit(b.codeUnitAt(j))) {
        j++;
      }
      if (i - si != j - sj) return (i - si) - (j - sj);
      final c = a.substring(si, i).compareTo(b.substring(sj, j));
      if (c != 0) return c;
    }
    final rest = (a.length - i) - (b.length - j);
    return rest != 0 ? rest : a.compareTo(b);
  }
}
