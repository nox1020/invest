import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/asset_meta.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/utils/gold_purity.dart';

/// Live **Toman** unit mark from the commodity/Wallex index.
///
/// Gold and cash (USDT) use the dedicated quotes/rates. Crypto uses the
/// matching TMN market when present; a USD-only quote is converted with
/// the live USDT/TMN rate. Returns null when there is no match — callers
/// must keep the stored price and must not invent a mark.
double? liveTomanPriceFor({
  required String name,
  String symbol = '',
  String notes = '',
  required Iterable<CommodityQuote> quotes,
  double? usdtTmn,
  double? goldTmn,
  bool includeGold = true,
  bool includeUsdt = true,
  bool includeCrypto = true,
}) {
  final kind = detectAssetKind(name: name, symbol: symbol, notes: notes);

  if (includeGold && kind == AssetKind.gold) {
    final quoted = _priceById(quotes, 'gold');
    final base = (quoted != null && quoted > 0)
        ? quoted
        : ((goldTmn != null && goldTmn > 0) ? goldTmn : null);
    if (base == null) return null;
    return scaleGoldPriceFrom18k(base, parseAssetNotes(notes).meta.purity);
  }

  // Live toman per coin. The melt «سکه تمام (تقریبی)» row is unit `toman`
  // and must not rewrite a holding.
  if (includeGold && kind == AssetKind.coin) {
    final type = detectCoinType(name: name, symbol: symbol, notes: notes);
    if (type == null) return null;
    return _liveCoinPrice(quotes, type);
  }

  if (includeUsdt && kind == AssetKind.cash) {
    final quoted = _priceById(quotes, 'usdt');
    if (quoted != null) return quoted;
    if (usdtTmn != null && usdtTmn > 0) return usdtTmn;
    return null;
  }

  if (!includeCrypto) return null;
  if (kind == AssetKind.property ||
      kind == AssetKind.vehicle ||
      kind == AssetKind.stock ||
      kind == AssetKind.coin) {
    return null;
  }
  if (kind == AssetKind.gold || kind == AssetKind.cash || kind == AssetKind.coin) {
    return null;
  }
  // An unclassified «سکه» must not inherit a coin-index print through the
  // crypto matcher (every mint quote shares the symbol COIN).
  final sym = symbol.trim().toUpperCase();
  if (name.contains('سکه') ||
      sym == 'COIN' ||
      sym == 'SEKKE' ||
      sym == 'SEKEH' ||
      sym == 'SEKE') {
    return null;
  }

  final ticker = cryptoTicker(name: name, symbol: symbol);
  if (ticker == null) return null;

  double? toman;
  double? usd;
  for (final q in quotes) {
    final p = q.price;
    if (p == null || p <= 0) continue;
    if (!_quoteMatchesTicker(q, ticker)) continue;
    if (q.unit.toLowerCase() == 'usd') {
      usd = p;
    } else {
      toman = p;
    }
  }
  if (toman != null) return toman;
  if (usd != null && usdtTmn != null && usdtTmn > 0) return usd * usdtTmn;
  return null;
}

/// Normalized crypto base ticker (`BTC`, `SOL`) from symbol or Persian name.
String? cryptoTicker({required String name, String symbol = ''}) {
  var s = symbol.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  if (s.endsWith('TMN') && s.length > 3) {
    s = s.substring(0, s.length - 3);
  } else if (s.endsWith('IRT') && s.length > 3) {
    s = s.substring(0, s.length - 3);
  } else if (s.endsWith('USDT') && s.length > 4) {
    s = s.substring(0, s.length - 4);
  }
  if (s.isNotEmpty &&
      s != 'TMN' &&
      s != 'IRT' &&
      s != 'USDT' &&
      s != 'USD' &&
      s != 'COIN' &&
      s != 'SEKKE' &&
      s != 'SEKEH' &&
      s != 'SEKE' &&
      s != 'GOLD' &&
      s != 'XAU') {
    return s;
  }

  final n = name.trim().toLowerCase();
  if (n.contains('bitcoin') || n.contains('بیت')) return 'BTC';
  if (n.contains('ethereum') || n.contains('اتریوم') || n.contains('اتـریوم')) {
    return 'ETH';
  }
  return null;
}

bool _quoteMatchesTicker(CommodityQuote q, String ticker) {
  final t = ticker.toUpperCase();
  final qs = q.symbol.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  final id = q.id.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9_]'), '');
  final mkt = (q.resolvedMarketSymbol ?? '')
      .trim()
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9]'), '');

  if (qs == t || qs == '${t}TMN') return true;
  if (id == t || id == 'WALLEX_${t}TMN' || id.endsWith('_${t}TMN')) {
    return true;
  }
  if (mkt == t || mkt == '${t}TMN') return true;
  return false;
}

double? _priceById(Iterable<CommodityQuote> quotes, String id) {
  for (final q in quotes) {
    if (q.id == id && q.price != null && q.price! > 0) return q.price;
  }
  return null;
}

/// Live toman per piece. Emami is the `coin` row only when it is a live
/// print (`toman_per_coin`); the melt fallback is ignored. Other mints use
/// `coin_<type>`.
double? _liveCoinPrice(Iterable<CommodityQuote> quotes, CoinType type) {
  if (type == CoinType.emami) {
    for (final q in quotes) {
      final p = q.price;
      if (p == null || !p.isFinite || p <= 0) continue;
      if (q.id == 'coin' && q.unit == kLiveCoinUnit) return p;
      if (q.id == 'coin_emami') return p;
    }
    return null;
  }
  return _priceById(quotes, 'coin_${type.id}');
}
