/// Typo-tolerant word matching for Search (kept local to avoid an extra package).
///
/// Each query word is compared with the words of a listing. A word counts as a
/// match when it is the same, the singular or plural ("candles" → "candle"), a
/// prefix ("bouq" → "bouquet"), contained in a longer word ("carved" →
/// "handcarved"), only a few typos away ("boquet", "candel", "keychian"), or
/// the start of a word typed with a typo ("boqu" → "bouquet"). Short words must
/// match exactly so "mug" does not also find "bag".
abstract final class Fuzzy {
  static const _fold = {
    'á': 'a', 'à': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i', 'ó': 'o', 'ò': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
    'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u', 'ñ': 'n', 'ç': 'c',
  };
  static final _nonWord = RegExp(r'[^a-z0-9]+');

  /// Words skipped in a multi-word query ("bouquet for mom" → bouquet, mom).
  static const stopWords = {'a', 'an', 'the', 'of', 'for', 'and', 'with', 'in', 'to', 'by', 'ng', 'sa', 'na', 'at'};

  /// Lower case, accents removed (Niño → nino), punctuation turned into spaces.
  static String normalize(String s) {
    final lower = s.toLowerCase();
    final buf = StringBuffer();
    for (final ch in lower.split('')) {
      buf.write(_fold[ch] ?? ch);
    }
    return buf.toString().replaceAll(_nonWord, ' ').trim();
  }

  static List<String> words(String s) {
    final n = normalize(s);
    return n.isEmpty ? const [] : n.split(' ');
  }

  static bool isStopWord(String w) => stopWords.contains(w);

  /// Query words worth matching: stop words are dropped unless they are all
  /// there is. A lone letter ("t-shirt", "mom's") means nothing by itself, so it
  /// is dropped too, unless it is the last word: that may be a word still being
  /// typed ("crochet k").
  static List<String> queryWords(String q) {
    final all = words(q);
    final kept = all.where((w) => !isStopWord(w)).toList();
    if (kept.isEmpty) return all;
    final useful = [
      for (var i = 0; i < kept.length; i++)
        if (kept[i].length > 1 || _digit.hasMatch(kept[i]) || i == kept.length - 1) kept[i],
    ];
    return useful.isEmpty ? kept : useful;
  }

  static final _digit = RegExp(r'^[0-9]$');

  /// The singular of a plural word: candles → candle, boxes → box,
  /// glasses → glass, pouches → pouch. Other words are returned as they are.
  static String stem(String w) {
    if (w.length > 4 && (w.endsWith('sses') || w.endsWith('ches') || w.endsWith('shes') || w.endsWith('xes') || w.endsWith('zes'))) {
      return w.substring(0, w.length - 2);
    }
    if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
    return w;
  }

  /// How many typos a query word of [length] letters may have.
  static int allowedTypos(int length) => length <= 3 ? 0 : (length <= 6 ? 1 : 2);

  /// Edit distance where swapping two neighbouring letters counts as one typo
  /// (optimal string alignment). Returns [max] + 1 as soon as it is clear the
  /// distance is larger than [max].
  static int distance(String a, String b, {int max = 1 << 20}) {
    if (a == b) return 0;
    if ((a.length - b.length).abs() > max) return max + 1;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev2 = List<int>.filled(b.length + 1, 0);
    var prev = List<int>.generate(b.length + 1, (j) => j);
    var cur = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      cur[0] = i;
      var rowMin = cur[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var v = prev[j] + 1;
        if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
        if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
        if (i > 1 && j > 1 && a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) && a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1) && prev2[j - 2] + 1 < v) {
          v = prev2[j - 2] + 1;
        }
        cur[j] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > max) return max + 1;
      final t = prev2;
      prev2 = prev;
      prev = cur;
      cur = t;
    }
    return prev[b.length];
  }

  /// Fewest typos that turn [q] into the start of [w], for a word still being
  /// typed ("boqu" → "bouquet": 1). Same rules as [distance], including the
  /// early return of [max] + 1.
  static int prefixDistance(String q, String w, {required int max}) {
    if (q.isEmpty) return 0;
    if (w.isEmpty) return q.length;
    var prev2 = List<int>.filled(w.length + 1, 0);
    var prev = List<int>.generate(w.length + 1, (j) => j);
    var cur = List<int>.filled(w.length + 1, 0);
    for (var i = 1; i <= q.length; i++) {
      cur[0] = i;
      var rowMin = cur[0];
      for (var j = 1; j <= w.length; j++) {
        final cost = q.codeUnitAt(i - 1) == w.codeUnitAt(j - 1) ? 0 : 1;
        var v = prev[j] + 1;
        if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
        if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
        if (i > 1 && j > 1 && q.codeUnitAt(i - 1) == w.codeUnitAt(j - 2) && q.codeUnitAt(i - 2) == w.codeUnitAt(j - 1) && prev2[j - 2] + 1 < v) {
          v = prev2[j - 2] + 1;
        }
        cur[j] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > max) return max + 1;
      final t = prev2;
      prev2 = prev;
      prev = cur;
      cur = t;
    }
    // The best place in [w] for the typed part to end.
    var best = prev[0];
    for (final v in prev) {
      if (v < best) best = v;
    }
    return best;
  }

  /// 0 (no match) to 1 (same word). [q] and [w] must already be normalized.
  static double wordScore(String q, String w) {
    if (q.isEmpty || w.isEmpty) return 0;
    if (q == w) return 1;
    final sq = stem(q), sw = stem(w);
    if (sq == sw) return 0.95; // candles = candle
    if (w.startsWith(q)) return 0.9; // still typing: "bouq", or one letter: "k"
    if (q.length >= 4 && w.contains(q)) return 0.7;
    final typos = allowedTypos(q.length);
    // No typos against tiny words: "cand" must not find "and".
    if (typos == 0 || w.length <= 3) return 0;
    // In short words the first letter must be right: "wood" is not "good".
    if (q.length <= 5 && q.codeUnitAt(0) != w.codeUnitAt(0)) return 0;
    final d = _min(distance(q, w, max: typos), distance(sq, sw, max: typos));
    if (d <= typos) return 0.85 - 0.15 * d;
    // Still typing a word with a typo in it: "boqu" → "bouquet".
    if (w.length > q.length && q.codeUnitAt(0) == w.codeUnitAt(0)) {
      final dp = prefixDistance(q, w, max: typos);
      if (dp <= typos) return 0.65 - 0.15 * dp;
    }
    return 0;
  }

  static int _min(int a, int b) => a < b ? a : b;

  /// Best score of [q] against any of [words].
  static double bestScore(String q, Iterable<String> words) {
    var best = 0.0;
    for (final w in words) {
      final s = wordScore(q, w);
      if (s > best) {
        best = s;
        if (best == 1) break;
      }
    }
    return best;
  }
}
