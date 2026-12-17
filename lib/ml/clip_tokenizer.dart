import 'dart:convert';
import 'dart:typed_data';

/// The byte-pair tokenizer used by CLIP and MobileCLIP.
///
/// The whole vocabulary follows from the ordered merge list: 256 byte symbols,
/// the same symbols with an end-of-word mark, one entry per merge, and two
/// special tokens.
class ClipTokenizer {
  ClipTokenizer(String mergesText) {
    final symbols = _byteSymbols();
    _byteToSymbol = symbols;
    // Vocabulary order lists the printable bytes first, then the remapped ones.
    final ordered = [...symbols]
      ..sort((a, b) => a.codeUnitAt(0).compareTo(b.codeUnitAt(0)));
    var next = 0;
    for (final s in ordered) {
      _ids[s] = next++;
    }
    for (final s in ordered) {
      _ids['$s$_endOfWord'] = next++;
    }
    var rank = 0;
    for (final line in const LineSplitter().convert(mergesText)) {
      if (line.isEmpty) continue;
      final space = line.indexOf(' ');
      _ranks[line] = rank++;
      _ids[line.substring(0, space) + line.substring(space + 1)] = next++;
    }
    startToken = next++;
    endToken = next;
  }

  static const contextLength = 77;
  static const _endOfWord = '</w>';
  static final _whitespace = RegExp(r'\s+');
  static final _words = RegExp(
    r"'s|'t|'re|'ve|'m|'ll|'d|[\p{L}]+|[\p{N}]|[^\s\p{L}\p{N}]+",
    unicode: true,
  );

  late final List<String> _byteToSymbol;
  final _ids = <String, int>{};
  final _ranks = <String, int>{};
  late final int startToken;
  late final int endToken;

  /// Token ids for [text], zero-padded to [contextLength].
  Int64List encode(String text) {
    final ids = <int>[];
    final clean = text.trim().replaceAll(_whitespace, ' ').toLowerCase();
    for (final match in _words.allMatches(clean)) {
      final symbols = [
        for (final byte in utf8.encode(match[0]!)) _byteToSymbol[byte],
      ];
      for (final piece in _merge(symbols)) {
        ids.add(_ids[piece]!);
      }
      if (ids.length >= contextLength - 2) break;
    }
    final count = ids.length.clamp(0, contextLength - 2);
    final output = Int64List(contextLength);
    output[0] = startToken;
    output.setRange(1, count + 1, ids);
    output[count + 1] = endToken;
    return output;
  }

  List<String> _merge(List<String> word) {
    word[word.length - 1] += _endOfWord;
    while (word.length > 1) {
      int? bestRank;
      var bestAt = 0;
      for (var i = 0; i < word.length - 1; i++) {
        final rank = _ranks['${word[i]} ${word[i + 1]}'];
        if (rank != null && (bestRank == null || rank < bestRank)) {
          bestRank = rank;
          bestAt = i;
        }
      }
      if (bestRank == null) break;
      word[bestAt] += word[bestAt + 1];
      word.removeAt(bestAt + 1);
    }
    return word;
  }

  /// GPT-2's reversible mapping from bytes to printable characters.
  static List<String> _byteSymbols() {
    bool printable(int b) =>
        (b >= 0x21 && b <= 0x7e) ||
        (b >= 0xa1 && b <= 0xac) ||
        (b >= 0xae && b <= 0xff);
    var extra = 0;
    return [
      for (var b = 0; b < 256; b++)
        String.fromCharCode(printable(b) ? b : 256 + extra++),
    ];
  }
}
