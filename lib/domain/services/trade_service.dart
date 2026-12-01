import 'package:invest/config/app_config.dart';
import 'package:invest/data/repositories.dart';
import 'package:invest/domain/models/asset.dart';
import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/asset_meta.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/metrics.dart';
import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/services/invest_mutations.dart';
import 'package:invest/domain/services/live_toman_price.dart';
import 'package:invest/domain/utils/buy_usd.dart';
import 'package:invest/domain/utils/dates.dart';
import 'package:invest/domain/utils/gold_purity.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:sqflite/sqflite.dart';

const _eps = 1e-9;

class TradeService implements InvestMutations {
  TradeService(Database db)
      : assets = AssetRepository(db),
        trades = TradeRepository(db);

  final AssetRepository assets;
  final TradeRepository trades;

  static bool isGoldAsset(String name,
      [String symbol = '', String notes = '']) {
    final sym = symbol.trim().toUpperCase();
    if (sym.startsWith('AYAR')) return false;
    return detectAssetKind(name: name, symbol: symbol, notes: notes) ==
        AssetKind.gold;
  }

  /// Minted coins (piece count). Unknown «سکه» names stay other, not coins,
  /// so they are neither priced as a mint nor folded into bullion grams.
  static bool isCoinAsset(String name,
      [String symbol = '', String notes = '']) {
    return detectAssetKind(name: name, symbol: symbol, notes: notes) ==
        AssetKind.coin;
  }

  static CoinType? coinTypeOf(String name,
      [String symbol = '', String notes = '']) {
    if (!isCoinAsset(name, symbol, notes)) return null;
    return detectCoinType(name: name, symbol: symbol, notes: notes);
  }

  static bool isUsdtAsset(String name, [String symbol = '']) {
    final sym = symbol.trim().toUpperCase();
    final nm = name.trim().toLowerCase();
    if ({'USDT', 'USD', 'DOLLAR', 'USDT.TMN', 'USDTTMN'}.contains(sym)) {
      return true;
    }
    if (name.contains('تتر')) return true;
    if ({'دلار', 'dollar', 'usd', 'usdt'}.contains(nm)) return true;
    return name.contains('دلار') && !name.contains('سکه');
  }

  Future<GoldFundMetrics> goldFundMetrics() async {
    var openG = 0.0;
    var closedG = 0.0;
    var openCoins = 0.0;
    var closedCoins = 0.0;
    final notesById = {
      for (final a in await assets.listAll())
        if (a.id != null) a.id!: a.notes,
    };
    final all = [...await trades.listOpen(), ...await trades.listClosed()];
    for (final t in all) {
      final notes = notesById[t.assetId] ?? '';
      final qty = t.quantity;
      if (qty <= _eps) continue;
      if (isCoinAsset(t.assetName, t.assetSymbol, notes)) {
        // Pieces, not grams — never added to the 18k gram totals.
        if (t.isClosed) {
          closedCoins += qty;
        } else {
          openCoins += qty;
        }
        continue;
      }
      if (!isGoldAsset(t.assetName, t.assetSymbol, notes)) {
        continue;
      }
      // 18k-equivalent grams so mixed karat inventory stays comparable.
      final frac = parseGoldPurityFraction(
            parseAssetNotes(notes).meta.purity,
          ) ??
          k18GoldPurity;
      final grams18k = qty * (frac / k18GoldPurity);
      if (t.isClosed) {
        closedG += grams18k;
      } else {
        openG += grams18k;
      }
    }
    double clean(double v) =>
        v.abs() < _eps ? 0.0 : double.parse(v.toStringAsFixed(8));
    return GoldFundMetrics(
      goldInG: clean(openG + closedG),
      goldOutG: clean(closedG),
      goldHoldingG: clean(openG),
      coinIn: clean(openCoins + closedCoins),
      coinOut: clean(closedCoins),
      coinHolding: clean(openCoins),
    );
  }

  Future<Asset> createAsset({
    required String name,
    String symbol = '',
    double quantity = 0,
    double avgBuyPrice = 0,
    double currentPrice = 0,
    String notes = '',
    String? buyDate,
  }) async {
    if (name.trim().isEmpty) throw ArgumentError('نام دارایی الزامی است.');
    if (quantity < 0) throw ArgumentError('مقدار نمی‌تواند منفی باشد.');
    if (quantity > _eps && avgBuyPrice <= 0) {
      throw ArgumentError('برای موجودی اولیه، قیمت خرید الزامی است.');
    }
    final existing = await assets.findByNameSymbol(name.trim(), symbol.trim());
    if (existing != null) {
      throw ArgumentError('دارایی با این نام و نماد از قبل وجود دارد.');
    }
    final price = currentPrice > 0 ? currentPrice : avgBuyPrice;
    var asset = Asset(
      name: name.trim(),
      symbol: symbol.trim(),
      quantity: 0,
      avgBuyPrice: 0,
      currentPrice: price,
      notes: notes,
    );
    asset = await assets.create(asset);
    if (quantity > _eps) {
      final usd = parseAssetNotes(notes).meta.buyPriceUsd;
      final fx = parseAssetNotes(notes).meta.buyUsdTmn;
      final date = (buyDate != null && buyDate.trim().isNotEmpty)
          ? buyDate.trim()
          : todayIso();
      await trades.create(Trade(
        assetId: asset.id!,
        status: AppConfig.tradeOpen,
        quantity: quantity,
        buyPrice: avgBuyPrice,
        buyPriceUsd: (usd != null && usd > 0) ? usd : null,
        buyUsdTmn: (fx != null && fx > 0) ? fx : null,
        buyDate: date,
        buyNote: 'موجودی اولیه',
      ));
      asset = await _syncInventory(asset.id!);
    }
    return asset;
  }

  @override
  Future<void> updateAsset(Asset asset) => assets.update(asset);

  Future<Trade> registerBuy({
    int? assetId,
    String? name,
    String symbol = '',
    required double quantity,
    required double buyPrice,
    double? buyPriceUsd,
    double? buyUsdTmn,
    double buyFee = 0,
    String? buyDate,
    String buyNote = '',
    double? currentPrice,
  }) async {
    if (quantity <= 0) throw ArgumentError('مقدار باید بزرگ‌تر از صفر باشد.');
    if (buyPrice <= 0)
      throw ArgumentError('قیمت خرید باید بزرگ‌تر از صفر باشد.');
    if (buyFee < 0) throw ArgumentError('کارمزد نمی‌تواند منفی باشد.');
    if (buyPriceUsd != null && buyPriceUsd < 0) {
      throw ArgumentError('بهای دلاری خرید نمی‌تواند منفی باشد.');
    }

    final asset = await _resolveAsset(
      assetId: assetId,
      name: name,
      symbol: symbol,
      buyPrice: buyPrice,
      currentPrice: currentPrice,
    );
    if (currentPrice != null && currentPrice > 0) {
      asset.currentPrice = currentPrice;
    } else if (asset.currentPrice <= 0) {
      asset.currentPrice = buyPrice;
    }
    await assets.update(asset);

    final trade = await trades.create(Trade(
      assetId: asset.id!,
      status: AppConfig.tradeOpen,
      quantity: quantity,
      buyPrice: buyPrice,
      buyPriceUsd:
          (buyPriceUsd != null && buyPriceUsd > 0) ? buyPriceUsd : null,
      buyUsdTmn: (buyUsdTmn != null && buyUsdTmn > 0) ? buyUsdTmn : null,
      buyFee: buyFee,
      buyDate: buyDate ?? todayIso(),
      buyNote: buyNote,
    ));
    await _syncInventory(asset.id!);
    return trade;
  }

  Future<Trade> updateOpenTrade({
    required int tradeId,
    required double quantity,
    required double buyPrice,
    double? buyPriceUsd,
    double? buyUsdTmn,
    double buyFee = 0,
    String? buyDate,
    String? buyNote,
  }) async {
    final trade = await trades.get(tradeId);
    if (trade == null) throw ArgumentError('معامله یافت نشد.');
    if (!trade.isOpen) {
      throw ArgumentError('فقط معاملات باز را می‌توان ویرایش کرد.');
    }
    if (quantity <= 0) throw ArgumentError('مقدار باید بزرگ‌تر از صفر باشد.');
    if (buyPrice <= 0) {
      throw ArgumentError('قیمت خرید باید بزرگ‌تر از صفر باشد.');
    }
    if (buyFee < 0) throw ArgumentError('کارمزد نمی‌تواند منفی باشد.');
    if (buyPriceUsd != null && buyPriceUsd < 0) {
      throw ArgumentError('بهای دلاری خرید نمی‌تواند منفی باشد.');
    }

    trade
      ..quantity = quantity
      ..buyPrice = buyPrice
      ..buyPriceUsd =
          (buyPriceUsd != null && buyPriceUsd > 0) ? buyPriceUsd : null
      ..buyUsdTmn = (buyUsdTmn != null && buyUsdTmn > 0) ? buyUsdTmn : null
      ..buyFee = buyFee;
    if (buyDate != null && buyDate.trim().isNotEmpty) {
      trade.buyDate = buyDate.trim();
    }
    if (buyNote != null) {
      trade.buyNote = encodeBuyNoteUsd(
        usd: trade.buyPriceUsd,
        fx: trade.buyUsdTmn,
        note: buyNote,
      );
    } else {
      trade.buyNote = encodeBuyNoteUsd(
        usd: trade.buyPriceUsd,
        fx: trade.buyUsdTmn,
        note: parseBuyNoteUsd(trade.buyNote).note,
      );
    }
    await trades.update(trade);
    await _syncInventory(trade.assetId);
    return (await trades.get(trade.id!))!;
  }

  Future<Trade> closeTrade({
    required int tradeId,
    required double sellPrice,
    double sellFee = 0,
    String? sellDate,
    String sellNote = '',
    double? quantity,
    double? sellUsdTmn,
  }) async {
    final trade = await trades.get(tradeId);
    if (trade == null) throw ArgumentError('معامله یافت نشد.');
    if (!trade.isOpen) throw ArgumentError('این معامله قبلاً بسته شده است.');
    if (sellPrice <= 0)
      throw ArgumentError('قیمت فروش باید بزرگ‌تر از صفر باشد.');
    if (sellFee < 0) throw ArgumentError('کارمزد نمی‌تواند منفی باشد.');

    final closeQty = quantity ?? trade.quantity;
    if (closeQty <= 0)
      throw ArgumentError('مقدار فروش باید بزرگ‌تر از صفر باشد.');
    if (closeQty > trade.quantity + _eps) {
      throw ArgumentError('مقدار فروش از مقدار معامله باز بیشتر است.');
    }

    final asset = await assets.get(trade.assetId);
    if (asset == null) throw ArgumentError('دارایی مرتبط یافت نشد.');

    final sellD = sellDate ?? todayIso();
    if (sellD.substring(0, 10).compareTo(trade.buyDate.substring(0, 10)) < 0) {
      throw ArgumentError('تاریخ فروش نمی‌تواند قبل از تاریخ خرید باشد.');
    }

    final packedNote = encodeSellNoteFx(fx: sellUsdTmn, note: sellNote);

    if (closeQty >= trade.quantity - _eps) {
      return _closeFull(trade, asset, sellPrice, sellFee, sellD, packedNote);
    }
    return _closePartial(
      trade,
      asset,
      closeQty,
      sellPrice,
      sellFee,
      sellD,
      packedNote,
    );
  }

  Future<Trade> _closeFull(
    Trade trade,
    Asset asset,
    double sellPrice,
    double sellFee,
    String sellDate,
    String sellNote,
  ) async {
    final pnl = realizedPnl(
      qty: trade.quantity,
      buyPrice: trade.buyPrice,
      sellPrice: sellPrice,
      buyFee: trade.buyFee,
      sellFee: sellFee,
    );
    final pct = returnPct(
      qty: trade.quantity,
      buyPrice: trade.buyPrice,
      sellPrice: sellPrice,
      buyFee: trade.buyFee,
      sellFee: sellFee,
    );
    trade
      ..status = AppConfig.tradeClosed
      ..sellPrice = sellPrice
      ..sellFee = sellFee
      ..sellDate = sellDate
      ..sellNote = sellNote
      ..realizedPnl = pnl
      ..returnPct = pct
      ..holdingDays = holdingDays(trade.buyDate, sellDate);
    await trades.update(trade);
    final synced = await _syncInventory(asset.id!);
    // Keep prior mark (live quote path updates prices). Do not stamp sell
    // print onto remaining inventory — matches Vinor/Python close.
    await assets.update(synced);
    return (await trades.get(trade.id!))!;
  }

  Future<Trade> _closePartial(
    Trade trade,
    Asset asset,
    double closeQty,
    double sellPrice,
    double sellFee,
    String sellDate,
    String sellNote,
  ) async {
    final ratio = closeQty / trade.quantity;
    final buyFeeClosed = trade.buyFee * ratio;
    final buyFeeRemain = trade.buyFee - buyFeeClosed;
    final pnl = realizedPnl(
      qty: closeQty,
      buyPrice: trade.buyPrice,
      sellPrice: sellPrice,
      buyFee: buyFeeClosed,
      sellFee: sellFee,
    );
    final pct = returnPct(
      qty: closeQty,
      buyPrice: trade.buyPrice,
      sellPrice: sellPrice,
      buyFee: buyFeeClosed,
      sellFee: sellFee,
    );
    final closed = await trades.create(Trade(
      assetId: trade.assetId,
      status: AppConfig.tradeClosed,
      quantity: closeQty,
      buyPrice: trade.buyPrice,
      buyPriceUsd: trade.buyPriceUsd,
      buyUsdTmn: trade.buyUsdTmn,
      buyFee: buyFeeClosed,
      buyDate: trade.buyDate,
      buyNote: trade.buyNote,
      sellPrice: sellPrice,
      sellFee: sellFee,
      sellDate: sellDate,
      sellNote: sellNote,
      realizedPnl: pnl,
      returnPct: pct,
      holdingDays: holdingDays(trade.buyDate, sellDate),
    ));
    trade
      ..quantity = trade.quantity - closeQty
      ..buyFee = buyFeeRemain;
    await trades.update(trade);
    final synced = await _syncInventory(asset.id!);
    await assets.update(synced);
    return closed;
  }

  Future<Asset> _syncInventory(int assetId) async {
    final asset = await assets.get(assetId);
    if (asset == null) throw ArgumentError('دارایی یافت نشد.');
    final openLots = await trades.listByAsset(assetId, AppConfig.tradeOpen);
    final totalQty = openLots.fold<double>(0, (s, t) => s + t.quantity);
    if (totalQty <= _eps) {
      asset.quantity = 0;
      asset.avgBuyPrice = 0;
    } else {
      // Fee-inclusive average — matches Vinor / desktop inventory sync.
      final cost = openLots.fold<double>(
        0,
        (s, t) => s + t.quantity * t.buyPrice + t.buyFee,
      );
      asset.quantity = totalQty;
      asset.avgBuyPrice = cost / totalQty;
    }
    await assets.update(asset);
    return asset;
  }

  @override
  Future<void> deleteAsset(int assetId) async {
    for (final t in [...await trades.listOpen(), ...await trades.listClosed()]) {
      if (t.assetId == assetId && t.id != null) await trades.delete(t.id!);
    }
    await assets.delete(assetId);
  }

  Future<void> deleteClosedTrade(int tradeId) async {
    final trade = await trades.get(tradeId);
    if (trade == null) throw ArgumentError('معامله یافت نشد.');
    if (!trade.isClosed) {
      throw ArgumentError(
          'فقط معاملات بسته‌شده را می‌توان از تاریخچه حذف کرد.');
    }
    await trades.delete(tradeId);
  }

  Future<Asset> _resolveAsset({
    int? assetId,
    String? name,
    String symbol = '',
    required double buyPrice,
    double? currentPrice,
  }) async {
    if (assetId != null) {
      final a = await assets.get(assetId);
      if (a == null) throw ArgumentError('دارایی یافت نشد.');
      return a;
    }
    if (name == null || name.trim().isEmpty) {
      throw ArgumentError('دارایی یا نام الزامی است.');
    }
    return createAsset(
      name: name,
      symbol: symbol,
      avgBuyPrice: buyPrice,
      currentPrice: currentPrice ?? buyPrice,
    );
  }

  Future<int> applyLivePrices({
    double? usdtTmn,
    double? goldTmn,
    bool updateUsdt = true,
    bool updateGold = true,
    bool updateCrypto = true,
    List<CommodityQuote> quotes = const [],
  }) async {
    var count = 0;
    for (final asset in await assets.listAll()) {
      final newPrice = liveTomanPriceFor(
        name: asset.name,
        symbol: asset.symbol,
        notes: asset.notes,
        quotes: quotes,
        usdtTmn: usdtTmn,
        goldTmn: goldTmn,
        includeGold: updateGold,
        includeUsdt: updateUsdt,
        includeCrypto: updateCrypto,
      );
      if (newPrice == null) continue;
      if (!_livePriceMoved(asset.currentPrice, newPrice)) continue;
      asset.currentPrice = newPrice;
      await assets.update(asset);
      count++;
    }
    return count;
  }
}

bool _livePriceMoved(double oldPrice, double nextPrice) {
  final diff = (oldPrice - nextPrice).abs();
  if (diff < 1e-9) return false;
  final scale = oldPrice.abs() < 1 ? 1.0 : oldPrice.abs();
  // Ignore FX noise on huge Toman marks; still catch SHIB-sized ticks.
  if (diff < 0.01 && diff / scale < 1e-4) return false;
  return true;
}
