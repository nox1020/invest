import 'dart:math' as math;

import 'package:invest/domain/models/asset.dart';
import 'package:invest/domain/models/asset_meta.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/gold_cash_entry.dart';
import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/services/gold_calc.dart';
import 'package:invest/domain/services/holding_metrics.dart';
import 'package:invest/domain/services/trade_service.dart';
import 'package:invest/domain/utils/gold_fund_tag.dart';
import 'package:invest/domain/utils/gold_purity.dart';

const _eps = 1e-9;

/// Live 18k quote with the two sides of the market.
///
/// WallGold sends a last buy and a last sell price; when they are missing or
/// implausible both sides are estimated as mid ± [defaultHalfSpreadPct].
class GoldQuote {
  const GoldQuote({
    required this.mid,
    required this.ask,
    required this.bid,
    this.estimated = true,
    this.change24hPct,
  });

  /// Half of the assumed bid/ask spread, percent of mid.
  static const defaultHalfSpreadPct = 0.5;

  static const none = GoldQuote(mid: 0, ask: 0, bid: 0);

  /// 18k Toman/gram (the app's single gold price).
  final double mid;

  /// Price you pay when buying (≥ mid).
  final double ask;

  /// Price you get when selling (≤ mid).
  final double bid;

  /// [ask]/[bid] are estimates, not market prints.
  final bool estimated;
  final double? change24hPct;

  bool get hasPrice => mid > 0;

  double get mazaneh => mazanehFromGram18(mid);

  /// Uses [bid]/[ask] when both are positive, ordered and within 5% of
  /// [mid]; otherwise estimates them.
  static GoldQuote resolve({
    required double? mid,
    double? bid,
    double? ask,
    double? change24hPct,
    double halfSpreadPct = defaultHalfSpreadPct,
  }) {
    final m = (mid != null && mid.isFinite && mid > 0) ? mid : 0.0;
    if (m <= 0) {
      return GoldQuote(mid: 0, ask: 0, bid: 0, change24hPct: change24hPct);
    }
    var lo = bid, hi = ask;
    if (lo != null && hi != null && lo > hi) {
      final t = lo;
      lo = hi;
      hi = t;
    }
    final ok = lo != null &&
        hi != null &&
        lo.isFinite &&
        hi.isFinite &&
        lo > 0 &&
        hi > 0 &&
        lo <= m * 1.0005 &&
        hi >= m * 0.9995 &&
        (hi - lo) / m <= 0.05;
    if (ok) {
      return GoldQuote(
        mid: m,
        ask: math.max(hi, m),
        bid: math.min(lo, m),
        estimated: false,
        change24hPct: change24hPct,
      );
    }
    final h = halfSpreadPct.isFinite && halfSpreadPct >= 0 ? halfSpreadPct / 100 : 0.0;
    return GoldQuote(
      mid: m,
      ask: roundToman(m * (1 + h)),
      bid: roundToman(m * (1 - h)),
      estimated: true,
      change24hPct: change24hPct,
    );
  }
}

/// One coin holding (pieces of a single mint) inside the fund.
class CoinHolding {
  const CoinHolding({
    required this.asset,
    required this.type,
    required this.lots,
    required this.metrics,
  });

  final Asset asset;
  final CoinType? type;
  final List<Trade> lots;
  final HoldingMetrics metrics;

  double get count => metrics.quantity;
  double get value => metrics.marketValue;
  double get cost => metrics.costBasis;
  double get unrealized => value - cost;
  double get unrealizedPct => cost <= _eps ? 0 : unrealized / cost * 100;

  /// Fee-inclusive average toman paid per coin.
  double get avgCost => count <= _eps ? 0 : cost / count;

  /// 18k-gram equivalent of the open pieces. A side figure, not the value.
  double get grams18 => type == null ? 0 : count * type!.grams18;
}

/// One gold asset (طلا, not سکه) with its open lots.
class GoldHolding {
  const GoldHolding({
    required this.asset,
    required this.purity,
    required this.lots,
    required this.metrics,
  });

  final Asset asset;

  /// Fraction of 24k (0.75 for 18k).
  final double purity;
  final List<Trade> lots;
  final HoldingMetrics metrics;

  double get grams => metrics.quantity;
  double get grams18 => grams * purity / k18GoldPurity;
  double get value => metrics.marketValue;
  double get cost => metrics.costBasis;

  /// Karat label like `۱۸` (Latin digits; callers apply `fa`).
  String get karatLabel =>
      (purity * 24).toStringAsFixed((purity * 24 - (purity * 24).roundToDouble()).abs() < 0.01 ? 0 : 1);

  List<GoldLot> get calcLots => [
        for (final t in lots)
          if (t.id != null && t.quantity > _eps)
            GoldLot(
              id: t.id!,
              grams: t.quantity,
              buyPrice: t.buyPrice,
              buyFee: t.buyFee,
              buyDate: t.buyDate,
            ),
      ];
}

enum GoldCashRowKind { manual, buy, sell }

/// One line of «گردش نقد صندوق».
class GoldCashRow {
  const GoldCashRow({
    required this.kind,
    required this.date,
    required this.amount,
    required this.balance,
    this.entry,
    this.grams = 0,
    this.pieces = 0,
    this.coinType,
    this.assetName = '',
    this.opId = '',
    this.tradeIds = const [],
    this.sortKey = '',
  });

  final GoldCashRowKind kind;
  final String date;

  /// Signed cash effect.
  final double amount;

  /// Fund cash after this row.
  final double balance;
  final GoldCashEntry? entry;
  final double grams;

  /// Piece count when this row is a coin buy or sell.
  final double pieces;
  final CoinType? coinType;
  final String assetName;
  final String opId;
  final List<int> tradeIds;
  final String sortKey;

  bool get isAuto => kind != GoldCashRowKind.manual;

  GoldCashRow withBalance(double b) => GoldCashRow(
        kind: kind,
        date: date,
        amount: amount,
        balance: b,
        entry: entry,
        grams: grams,
        pieces: pieces,
        coinType: coinType,
        assetName: assetName,
        opId: opId,
        tradeIds: tradeIds,
        sortKey: sortKey,
      );
}

/// Everything the «صندوق طلا» page shows, computed from the book.
class GoldFundBook {
  const GoldFundBook({
    required this.holdings,
    this.coins = const [],
    required this.quote,
    required this.cashRows,
    required this.realized,
    required this.sellCount,
    required this.inG18,
    required this.outG18,
    this.coinRealized = 0,
    this.coinSellCount = 0,
  });

  static const empty = GoldFundBook(
    holdings: [],
    coins: [],
    quote: GoldQuote.none,
    cashRows: [],
    realized: 0,
    sellCount: 0,
    inG18: 0,
    outG18: 0,
  );

  final List<GoldHolding> holdings;

  /// Open coin holdings, one asset per mint when the book can tell them apart.
  final List<CoinHolding> coins;
  final GoldQuote quote;

  /// Oldest first, each with the running balance.
  final List<GoldCashRow> cashRows;

  /// Σ realized P&L of closed gold lots.
  final double realized;

  /// Closed gold lots.
  final int sellCount;
  final double inG18;
  final double outG18;

  /// Σ realized P&L of closed coin lots.
  final double coinRealized;

  /// Closed coin lots.
  final int coinSellCount;

  double get holdingG18 => holdings.fold(0.0, (s, h) => s + h.grams18);
  double get value => holdings.fold(0.0, (s, h) => s + h.value);
  double get cost => holdings.fold(0.0, (s, h) => s + h.cost);
  double get unrealized => value - cost;
  double get unrealizedPct => cost <= _eps ? 0 : unrealized / cost * 100;

  double get coinCount => coins.fold(0.0, (s, h) => s + h.count);
  double get coinValue => coins.fold(0.0, (s, h) => s + h.value);
  double get coinCost => coins.fold(0.0, (s, h) => s + h.cost);
  double get coinUnrealized => coinValue - coinCost;

  /// 18k-gram equivalent of open coins. Side figure only.
  double get coinGrams18 => coins.fold(0.0, (s, h) => s + h.grams18);

  /// Fee-inclusive cost per 18k-equivalent gram.
  double get avgCost18 => holdingG18 <= _eps ? 0 : cost / holdingG18;

  double get cash => cashRows.isEmpty ? 0 : cashRows.last.balance;

  /// Bullion value + coin value + fund cash. Coins are not added again
  /// outside this book: portfolio NAV already counts them as holdings.
  double get total => value + coinValue + cash;
  double get totalUnrealized => unrealized + coinUnrealized;
  double get totalRealized => realized + coinRealized;
  double get totalPnl => totalUnrealized + totalRealized;

  /// Gold bullion's share of the fund (0–1); null when there is nothing.
  double? get goldShare {
    final t = value + coinValue + math.max(0, cash);
    if (t <= _eps) return null;
    return value / t;
  }

  bool get hasAnything =>
      holdings.isNotEmpty ||
      coins.isNotEmpty ||
      cashRows.isNotEmpty ||
      sellCount > 0 ||
      coinSellCount > 0;

  bool get hasCash => cashRows.isNotEmpty;

  /// Sell price per 18k gram at which the open gold is even after a sell
  /// fee of [sellFeePct].
  double breakEvenSell18(double sellFeePct) {
    final keep = 1 - (sellFeePct > 0 ? sellFeePct / 100 : 0);
    if (avgCost18 <= 0 || keep <= 0) return 0;
    return avgCost18 / keep;
  }

  /// 18k grams the fund cash buys at the ask after [feePct].
  double buyingPowerG18(double feePct) {
    if (cash <= 0 || quote.ask <= 0) return 0;
    return cash / (quote.ask * (1 + math.max(0, feePct) / 100));
  }

  GoldHolding? holdingFor(int assetId) => holdings.where((h) => h.asset.id == assetId).firstOrNull;

  CoinHolding? coinHoldingFor(int assetId) =>
      coins.where((h) => h.asset.id == assetId).firstOrNull;

  /// Open pieces of [type] (summed if several assets share the mint).
  double heldCoins(CoinType type) => coins
      .where((h) => h.type == type)
      .fold(0.0, (s, h) => s + h.count);

  List<Trade> openLotsOf(CoinType type) => [
        for (final h in coins)
          if (h.type == type)
            for (final t in h.lots) t,
      ];

  /// The biggest gold holding (default target of the calculator).
  GoldHolding? get mainHolding {
    if (holdings.isEmpty) return null;
    return ([...holdings]..sort((a, b) => b.grams18.compareTo(a.grams18))).first;
  }

  /// Rows that come from [trade] (for the delete warning).
  double cashEffectOf(Trade trade) {
    var v = 0.0;
    if (trade.buyFromGoldFund) v -= trade.buyCost;
    if (trade.soldToGoldFund && trade.sellPrice != null) {
      v += trade.quantity * trade.sellPrice! - trade.sellFee;
    }
    return v;
  }

  static GoldFundBook compute({
    required List<Asset> assets,
    required List<Trade> openTrades,
    required List<Trade> closedTrades,
    required List<GoldCashEntry> ledger,
    GoldQuote quote = GoldQuote.none,
  }) {
    bool isGold(Asset a) => TradeService.isGoldAsset(a.name, a.symbol, a.notes);
    bool isCoin(Asset a) => TradeService.isCoinAsset(a.name, a.symbol, a.notes);
    final gold = {
      for (final a in assets)
        if (a.id != null && isGold(a)) a.id!: a
    };
    final coinAssets = {
      for (final a in assets)
        if (a.id != null && isCoin(a)) a.id!: a
    };
    double purityOf(Asset a) => parseGoldPurityFraction(parseAssetNotes(a.notes).meta.purity) ?? k18GoldPurity;
    CoinType? typeOf(Asset a) => detectCoinType(name: a.name, symbol: a.symbol, notes: a.notes);

    final holdings = <GoldHolding>[];
    final coinHoldings = <CoinHolding>[];
    for (final h in HoldingMetrics.activeHoldings(assets: assets, openTrades: openTrades)) {
      final id = h.asset.id;
      if (id == null) continue;
      if (gold.containsKey(id)) {
        holdings.add(GoldHolding(
          asset: h.asset,
          purity: purityOf(h.asset),
          lots: [
            for (final t in openTrades)
              if (t.assetId == id && t.quantity > _eps) t,
          ],
          metrics: h.metrics,
        ));
      } else if (coinAssets.containsKey(id)) {
        coinHoldings.add(CoinHolding(
          asset: h.asset,
          type: typeOf(h.asset),
          lots: [
            for (final t in openTrades)
              if (t.assetId == id && t.quantity > _eps) t,
          ],
          metrics: h.metrics,
        ));
      }
    }
    holdings.sort((a, b) => b.grams18.compareTo(a.grams18));
    coinHoldings.sort((a, b) {
      final ai = a.type?.index ?? 99;
      final bi = b.type?.index ?? 99;
      if (ai != bi) return ai.compareTo(bi);
      return b.value.compareTo(a.value);
    });

    var inG = 0.0, outG = 0.0, realized = 0.0, sells = 0;
    var coinRealized = 0.0, coinSells = 0;
    for (final t in [...openTrades, ...closedTrades]) {
      if (t.quantity <= _eps) continue;
      final g = gold[t.assetId];
      if (g != null) {
        final g18 = t.quantity * purityOf(g) / k18GoldPurity;
        inG += g18;
        if (t.isClosed) {
          outG += g18;
          realized += t.realizedPnl ?? 0;
          sells++;
        }
        continue;
      }
      if (coinAssets.containsKey(t.assetId) && t.isClosed) {
        coinRealized += t.realizedPnl ?? 0;
        coinSells++;
      }
    }

    // Cash rows: manual entries + tagged gold and coin trades, grouped by
    // operation id. A tag on any other asset is still ignored.
    final rows = <GoldCashRow>[];
    for (final e in ledger) {
      if (e.deleted) continue;
      rows.add(GoldCashRow(
        kind: GoldCashRowKind.manual,
        date: e.date,
        amount: e.amount,
        balance: 0,
        entry: e,
        opId: e.opId,
        sortKey: '${e.date}|${e.kind == GoldCashKind.opening ? 0 : 1}|${e.createdAt}',
      ));
    }
    final buys = <String, _Agg>{};
    final sellsAgg = <String, _Agg>{};
    String nameOf(Trade t) {
      if (t.assetName.isNotEmpty) return t.assetName;
      return gold[t.assetId]?.name ?? coinAssets[t.assetId]?.name ?? '';
    }

    CoinType? coinOf(Trade t) {
      final a = coinAssets[t.assetId];
      if (a == null) return null;
      return typeOf(a);
    }

    for (final t in [...openTrades, ...closedTrades]) {
      final isG = gold.containsKey(t.assetId);
      final isC = coinAssets.containsKey(t.assetId);
      if (t.quantity <= _eps || (!isG && !isC)) continue;
      final mint = isC ? coinOf(t) : null;
      // Keep gold and coin pieces of one id apart so a mixed op still
      // shows the right unit.
      String keyFor(String id, String bare) =>
          id.isEmpty ? bare : (isC ? '$id#c' : id);
      final bId = goldFundTagId(t.buyNote);
      if (bId != null) {
        final key = keyFor(bId, 'b#${t.id}');
        final agg = buys[key] ??= _Agg(bId, t.buyDate, nameOf(t), t.createdAt);
        agg
          ..amount -= t.buyCost
          ..ids.add(t.id ?? 0);
        if (isC) {
          agg.pieces += t.quantity;
          agg.noteCoin(mint);
        } else {
          agg.grams += t.quantity;
        }
      }
      if (t.isClosed && t.sellPrice != null) {
        final sId = goldFundTagId(t.sellNote);
        if (sId != null) {
          final key = keyFor(sId, 's#${t.id}');
          final agg = sellsAgg[key] ??=
              _Agg(sId, t.sellDate ?? t.buyDate, nameOf(t), t.updatedAt);
          agg
            ..amount += t.quantity * t.sellPrice! - t.sellFee
            ..ids.add(t.id ?? 0);
          if (isC) {
            agg.pieces += t.quantity;
            agg.noteCoin(mint);
          } else {
            agg.grams += t.quantity;
          }
        }
      }
    }
    for (final a in buys.values) {
      rows.add(a.row(GoldCashRowKind.buy));
    }
    for (final a in sellsAgg.values) {
      rows.add(a.row(GoldCashRowKind.sell));
    }
    rows.sort((a, b) => a.sortKey.compareTo(b.sortKey));
    var bal = 0.0;
    final withBal = <GoldCashRow>[];
    for (final r in rows) {
      bal += r.amount;
      withBal.add(r.withBalance(bal.abs() < 0.5 ? 0 : bal));
    }

    return GoldFundBook(
      holdings: holdings,
      coins: coinHoldings,
      quote: quote,
      cashRows: withBal,
      realized: realized,
      sellCount: sells,
      inG18: inG,
      outG18: outG,
      coinRealized: coinRealized,
      coinSellCount: coinSells,
    );
  }
}

class _Agg {
  _Agg(this.op, String date, this.name, this.created) : date = date.length >= 10 ? date.substring(0, 10) : date;
  final String op;
  final String date;
  final String name;
  final String created;
  double amount = 0;
  double grams = 0;
  double pieces = 0;
  CoinType? coinType;
  bool mixedCoin = false;
  final List<int> ids = [];

  void noteCoin(CoinType? type) {
    if (mixedCoin) return;
    if (coinType == null) {
      coinType = type;
    } else if (type != coinType) {
      mixedCoin = true;
      coinType = null;
    }
  }

  GoldCashRow row(GoldCashRowKind kind) => GoldCashRow(
        kind: kind,
        date: date,
        amount: amount,
        balance: 0,
        grams: pieces > _eps ? 0 : grams,
        pieces: pieces,
        coinType: mixedCoin ? null : coinType,
        assetName: name,
        opId: op,
        tradeIds: List.unmodifiable(ids),
        // A gap deposit for a buy sorts before it (same date, «1|» < «2|»).
        // The op id keeps two same-day rows ordered.
        sortKey: '$date|${kind == GoldCashRowKind.buy ? 2 : 3}|$created|$op',
      );
}
