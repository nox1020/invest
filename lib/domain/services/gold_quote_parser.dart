import 'package:invest/config/app_config.dart';
import 'package:invest/domain/models/coin_type.dart';

/// One live coin print in toman per piece.
class CoinLiveQuote {
  const CoinLiveQuote({
    required this.type,
    required this.priceToman,
    required this.source,
    this.change24hPct,
  });

  final CoinType type;
  final double priceToman;

  /// `tgju` for the primary key, `tgju_retail` for the retail fallback.
  final String source;
  final double? change24hPct;
}

/// Parsed Iranian 18k gold quote in Toman per gram.
class GoldQuoteParse {
  const GoldQuoteParse({
    required this.priceToman,
    this.change24hPct,
    required this.source,
    this.bidToman,
    this.askToman,
  });

  final double priceToman;
  final double? change24hPct;
  final String source;

  /// Last sell / buy prints when the feed has both (WallGold). The lower
  /// one is what a seller gets ([bidToman]); the higher one what a buyer
  /// pays ([askToman]).
  final double? bidToman;
  final double? askToman;
}

/// Parse free / public gold JSON payloads into Toman/gram (18k).
class GoldQuoteParser {
  GoldQuoteParser._();

  static const wallGoldSymbol = 'GLD_18C_750TMN';

  /// WallGold public markets list (`/api/v1/markets`).
  static GoldQuoteParse? fromWallGold(dynamic body) {
    final markets = _marketsList(body);
    if (markets == null) return null;
    for (final item in markets) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final symbol = '${m['symbol'] ?? ''}'.toUpperCase();
      if (symbol != wallGoldSymbol) continue;
      final cap = m['marketCap'];
      final capMap = cap is Map ? Map<String, dynamic>.from(cap) : m;
      final price = _positive(_num(capMap['lastPrice']) ??
          _num(capMap['lastBuyPrice']) ??
          _num(capMap['lastSellPrice']));
      if (price == null) return null;
      // WallGold reports relative day change (0.02 → 2%).
      final rawChange = _num(capMap['24hChangePrice']);
      final change = rawChange == null
          ? null
          : (rawChange.abs() <= 1 ? rawChange * 100 : rawChange);
      final lastBuy = _positive(_num(capMap['lastBuyPrice']));
      final lastSell = _positive(_num(capMap['lastSellPrice']));
      double? bid, ask;
      if (lastBuy != null && lastSell != null) {
        bid = lastBuy < lastSell ? lastBuy : lastSell;
        ask = lastBuy < lastSell ? lastSell : lastBuy;
      }
      return GoldQuoteParse(
        priceToman: price,
        change24hPct: change,
        source: 'wallgold',
        bidToman: bid,
        askToman: ask,
      );
    }
    return null;
  }

  /// TGJU public ajax feed (`call1.tgju.org/ajax.json`).
  static GoldQuoteParse? fromTgju(dynamic body) {
    final geram = _tgjuCurrent(body)?['geram18'];
    if (geram is! Map) return null;
    final irr = _positive(_num(geram['p']));
    if (irr == null) return null;
    return GoldQuoteParse(
      priceToman: irr / 10.0,
      change24hPct: _num(geram['dp']),
      source: 'tgju',
    );
  }

  /// Live toman-per-coin prints from the same TGJU `current` object.
  ///
  /// Primary keys: `sekee` امامی, `sekeb` بهار, `nim`, `rob`, `gerami`
  /// (rial ÷ 10). Stale `*_buy` keys are ignored. `retail_*` is used only
  /// when the primary key is missing or fails the sanity band. `gold_mini_size`
  /// is a per-gram figure and is never read.
  ///
  /// Each price is checked against 18k melt from `geram18` in the same
  /// payload. Zero, NaN and absurd scale (a missed ÷10, or a gram price
  /// used as a coin) are dropped.
  static List<CoinLiveQuote> coinsFromTgju(dynamic body) {
    final current = _tgjuCurrent(body);
    if (current == null) return const [];
    final gold = fromTgju(body);
    final gold18 = gold?.priceToman;
    if (gold18 == null || isUnderstated18kToman(gold18)) return const [];
    final out = <CoinLiveQuote>[];
    for (final type in CoinType.values) {
      final primary = _coinPrint(current, type.tgjuKey, type, gold18, 'tgju');
      final quote = primary ??
          _coinPrint(current, 'retail_${type.tgjuKey}', type, gold18, 'tgju_retail') ??
          _coinPrint(current, '${type.tgjuKey}_retail', type, gold18, 'tgju_retail');
      if (quote != null) out.add(quote);
    }
    return out;
  }

  /// True when [price] toman per [type] is a plausible bazaar print given
  /// [gold18] toman per gram of 18k. Small coins (ربع، گرمی) may carry a
  /// wider premium. A 10× rial-as-toman mistake falls outside the band.
  static bool isSaneCoinToman(
    CoinType type,
    double? price, {
    required double? gold18,
  }) {
    if (price == null || !price.isFinite || price <= 0) return false;
    final g = gold18;
    if (g == null || !g.isFinite || isUnderstated18kToman(g)) return false;
    final melt = type.grams18 * g;
    if (!(melt > 0)) return false;
    final wide = type == CoinType.gerami || type == CoinType.rob;
    final lo = melt * 0.40;
    final hi = melt * (wide ? 8.0 : 4.0);
    return price >= lo && price <= hi;
  }

  static Map<String, dynamic>? _tgjuCurrent(dynamic body) {
    if (body is! Map) return null;
    final current = body['current'];
    if (current is! Map) return null;
    return Map<String, dynamic>.from(current);
  }

  static CoinLiveQuote? _coinPrint(
    Map<String, dynamic> current,
    String key,
    CoinType type,
    double gold18,
    String source,
  ) {
    // Never treat a dealer-buy key as the live print.
    if (key.endsWith('_buy')) return null;
    final row = current[key];
    if (row is! Map) return null;
    final irr = _positive(_num(row['p']));
    if (irr == null) return null;
    final toman = irr / 10.0;
    if (!isSaneCoinToman(type, toman, gold18: gold18)) return null;
    return CoinLiveQuote(
      type: type,
      priceToman: toman,
      change24hPct: _num(row['dp']),
      source: source,
    );
  }

  /// Legacy Persian Toolbox metal/market payloads (often 24k spot in IRR).
  ///
  /// When [assume24kSpot] is true (default), convert to 18k. Prefer WallGold /
  /// TGJU for Iranian bazaar 18k — this path is only a last-resort fallback.
  static GoldQuoteParse? fromPersianToolbox(
    dynamic body, {
    bool assume24kSpot = true,
  }) {
    if (body is! Map) return null;
    final root = Map<String, dynamic>.from(body);
    final payload = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;
    final gold = payload['gold'];
    if (gold is! Map) return null;
    final g = Map<String, dynamic>.from(gold);
    var price = _positive(_num(g['pricePerGram']));
    if (price == null) return null;
    final units = payload['units'];
    final unit = units is Map
        ? '${units['goldPricePerGram'] ?? 'IRR'}'.toUpperCase()
        : 'IRR';
    if (unit.contains('IRR') || unit.contains('RIAL') || unit.contains('RLS')) {
      price = price / 10.0;
    }
    if (assume24kSpot) {
      price = price * 0.75;
    }
    return GoldQuoteParse(
      priceToman: price,
      change24hPct: _num(g['change24h']),
      source: 'persiantoolbox',
    );
  }

  static GoldQuoteParse? fromAny(dynamic body) {
    return fromWallGold(body) ?? fromTgju(body) ?? fromPersianToolbox(body);
  }

  /// Persian Toolbox metal host is dead; its `/market` gold field is 24k spot
  /// on a non-bazaar FX and should not drive Iranian 18k holdings.
  static bool isStaleGoldUrl(String? url) {
    final u = (url ?? '').trim().toLowerCase();
    if (u.isEmpty) return true;
    if (u.contains('api.persiantoolbox.com')) return true;
    if (u.contains('persiantoolbox.ir') && u.contains('/market')) return true;
    return false;
  }

  static String resolveConfiguredUrl(String? configured) {
    final t = (configured ?? '').trim();
    if (isStaleGoldUrl(t)) return AppConfig.defaultGoldApiUrl;
    return t;
  }

  /// Vinor/toolbox often store ~13–18M Toman/g (24k spot × wrong FX × 0.75).
  /// Live Iranian 18k bazaar is far higher; reject those stale marks when a
  /// free-market quote is available (or when the candidate is obviously low).
  static bool isUnderstated18kToman(double? priceToman) {
    if (priceToman == null || !priceToman.isFinite || priceToman <= 0) {
      return true;
    }
    // Floor keeps a wide margin under today's ~26M bazaar 18k.
    return priceToman < 20000000;
  }

  /// Prefer [freeMarket] whenever the remote/server mark looks understated.
  static double? preferFreeMarketGold({
    required double? freeMarket,
    required double? remoteOrCached,
  }) {
    if (freeMarket != null &&
        freeMarket > 0 &&
        !isUnderstated18kToman(freeMarket)) {
      return freeMarket;
    }
    if (remoteOrCached != null &&
        remoteOrCached > 0 &&
        !isUnderstated18kToman(remoteOrCached)) {
      return remoteOrCached;
    }
    return freeMarket ?? remoteOrCached;
  }

  static List? _marketsList(dynamic body) {
    if (body is List) return body;
    if (body is! Map) return null;
    final result = body['result'];
    if (result is List) return result;
    if (body['data'] is List) return body['data'] as List;
    return null;
  }

  static double? _num(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    final t = '$v'.trim().replaceAll(',', '').replaceAll('٬', '');
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  static double? _positive(double? v) =>
      (v != null && v > 0 && v.isFinite) ? v : null;
}
