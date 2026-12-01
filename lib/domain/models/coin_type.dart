import 'package:invest/domain/models/commodity_quote.dart';

/// Minted Iranian coins held by the piece inside «صندوق طلا».
///
/// Parsian bullion (گرم، عیار ۱۸) is not a member of this enum.
enum CoinType {
  emami,
  bahar,
  nim,
  rob,
  gerami,
}

extension CoinTypeX on CoinType {
  String get id => name;

  /// TGJU `ajax.json` → `current` key. Values are rial; divide by 10.
  String get tgjuKey => switch (this) {
        CoinType.emami => 'sekee',
        CoinType.bahar => 'sekeb',
        CoinType.nim => 'nim',
        CoinType.rob => 'rob',
        CoinType.gerami => 'gerami',
      };

  /// Live quote id. Emami reuses `coin` (the alert id) when the print is live.
  String get liveQuoteId =>
      this == CoinType.emami ? 'coin' : 'coin_$id';

  /// Card / ledger name.
  String get label => switch (this) {
        CoinType.emami => 'تمام امامی',
        CoinType.bahar => 'تمام بهار آزادی',
        CoinType.nim => 'نیم سکه',
        CoinType.rob => 'ربع سکه',
        CoinType.gerami => 'سکه گرمی',
      };

  /// Default asset name when the fund creates a holding.
  String get holdingName => switch (this) {
        CoinType.emami => 'سکه امامی',
        CoinType.bahar => 'سکه بهار آزادی',
        CoinType.nim => 'نیم سکه',
        CoinType.rob => 'ربع سکه',
        CoinType.gerami => 'سکه گرمی',
      };

  /// Grams of 18k gold with the same fine weight. Display only — value is
  /// the live coin price, not this times the gram price.
  double get grams18 => switch (this) {
        CoinType.emami || CoinType.bahar => kFullCoin18kGrams,
        CoinType.nim => kFullCoin18kGrams / 2,
        CoinType.rob => kFullCoin18kGrams / 4,
        CoinType.gerami => kGeramiCoin18kGrams,
      };
}

CoinType? coinTypeById(String? raw) {
  final id = (raw ?? '').trim().toLowerCase();
  if (id.isEmpty) return null;
  for (final t in CoinType.values) {
    if (t.id == id) return t;
  }
  return null;
}

/// Bullion sold by the gram at 18k (طلای پارسیان / سکه پارسیان without a
/// mint keyword). A typed coin keyword still wins in [detectCoinType].
bool isParsianBullion(String name, [String symbol = '']) {
  final n = name;
  final lower = n.toLowerCase();
  if (!n.contains('پارسیان') && !lower.contains('parsian')) return false;
  if (n.contains('بانک') && !n.contains('طلا') && !n.contains('سکه')) {
    return false;
  }
  final sym = symbol.trim().toUpperCase();
  return n.contains('طلا') ||
      n.contains('سکه') ||
      n.contains('آب') ||
      sym == 'GOLD' ||
      sym == 'XAU' ||
      sym == 'GERAM' ||
      sym == 'GRAM';
}

final _coinMetaRe = RegExp(
  r'"(?:coinType|coin_type)"\s*:\s*"([a-zA-Z]+)"',
);

/// `coinType` stored in `[meta:{…}]`, if it names a known type.
CoinType? coinTypeFromNotes(String notes) {
  final m = _coinMetaRe.firstMatch(notes);
  if (m == null) return null;
  return coinTypeById(m.group(1));
}

String _foldCoinName(String name) => name
    .replaceAll('\u200c', '')
    .replaceAll('\u200d', '')
    .replaceAll('ي', 'ی')
    .replaceAll('ك', 'ک')
    .replaceAll('أ', 'ا')
    .replaceAll('إ', 'ا')
    .replaceAll('آ', 'ا')
    .toLowerCase();

bool _hasCoinAnchor(String folded, String symbol) {
  if (folded.contains('سکه')) return true;
  final sym = symbol.trim().toUpperCase();
  return sym == 'COIN' || sym == 'SEKKE' || sym == 'SEKEH' || sym == 'SEKE';
}

bool _token(String folded, String latin) =>
    RegExp('(^|[^a-z])$latin([^a-z]|\$)').hasMatch(folded);

/// Map a holding name to a mint. Unknown سکه names return null (kept as
/// other, so a live coin price is never stamped on them).
///
/// [notes] wins when it already stores `coinType`. Parsian without a mint
/// keyword is not a coin.
CoinType? detectCoinType({
  required String name,
  String symbol = '',
  String notes = '',
}) {
  final fromNotes = coinTypeFromNotes(notes);
  if (fromNotes != null) return fromNotes;
  final folded = _foldCoinName(name);
  if (!_hasCoinAnchor(folded, symbol)) return null;
  // Most specific mint first so «نیم سکه بهار» stays a half coin.
  if (folded.contains('گرمی') || _token(folded, 'gerami')) {
    return CoinType.gerami;
  }
  if (folded.contains('ربع') || _token(folded, 'rob') || folded.contains('quarter')) {
    return CoinType.rob;
  }
  if (folded.contains('نیم') || _token(folded, 'nim') || folded.contains('half')) {
    return CoinType.nim;
  }
  if (folded.contains('امامی') ||
      _token(folded, 'emami') ||
      folded.contains('سکه امام') ||
      folded.contains('امام سکه')) {
    return CoinType.emami;
  }
  if (folded.contains('بهار') || _token(folded, 'bahar')) {
    return CoinType.bahar;
  }
  return null;
}
