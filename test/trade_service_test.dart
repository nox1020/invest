import 'package:flutter_test/flutter_test.dart';
import 'package:invest/data/app_database.dart';
import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/asset_meta.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/gold_cash_entry.dart';
import 'package:invest/domain/services/gold_fund_book.dart';
import 'package:invest/domain/services/trade_service.dart';
import 'package:invest/domain/utils/gold_fund_tag.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;
  late TradeService service;

  setUp(() async {
    // Unique DB path per test so data does not leak across cases.
    final path =
        '${inMemoryDatabasePath}_${DateTime.now().microsecondsSinceEpoch}';
    db = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        singleInstance: false,
        onCreate: (db, version) async {
          await AppDatabase.migrateFresh(db);
        },
      ),
    );
    service = TradeService(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('isGoldAsset heuristics', () {
    expect(TradeService.isGoldAsset('طلا', 'GOLD'), isTrue);
    expect(TradeService.isGoldAsset('طلای ۱۸ عیار', ''), isTrue);
    expect(TradeService.isGoldAsset('آبشده', '', '[kind:gold]'), isTrue);
    expect(TradeService.isGoldAsset('سکه طلا', 'COIN'), isFalse);
    expect(TradeService.isGoldAsset('سکه امامی', 'GOLD'), isFalse);
    expect(TradeService.isCoinAsset('سکه امامی', 'GOLD'), isTrue);
    expect(TradeService.isCoinAsset('سکه طلا', 'COIN'), isFalse);
    expect(TradeService.coinTypeOf('نیم سکه', 'COIN'), CoinType.nim);
    expect(TradeService.isGoldAsset('عیار - 200', 'AYAR200'), isFalse);
    expect(TradeService.isGoldAsset('بیت‌کوین', 'BTC'), isFalse);
  });

  test('gold fund metrics from buy and partial sell', () async {
    final asset = await service.createAsset(
      name: 'طلا',
      symbol: 'GOLD',
      quantity: 0,
      avgBuyPrice: 0,
      currentPrice: 30000000,
    );
    await service.registerBuy(
      assetId: asset.id,
      quantity: 10,
      buyPrice: 30000000,
    );
    final open = await service.trades.listOpen();
    expect(open.length, 1);
    await service.closeTrade(
      tradeId: open.first.id!,
      sellPrice: 31000000,
      quantity: 4,
      sellUsdTmn: 60000,
    );

    final m = await service.goldFundMetrics();
    expect(m.goldInG, 10);
    expect(m.goldOutG, 4);
    expect(m.goldHoldingG, 6);
    expect(m.goldInG - m.goldOutG, m.goldHoldingG);

    final refreshed = await service.assets.get(asset.id!);
    expect(refreshed!.quantity, 6);
    // Remaining inventory keeps prior mark, not the sell print.
    expect(refreshed.currentPrice, 30000000);

    final closed = await service.trades.listClosed();
    expect(closed.single.sellNote, contains('[sell_fx:60000]'));
    expect(closed.single.sellUsdTmn, closeTo(60000, 1e-9));
  });

  test('gold fund ignores non-gold', () async {
    await service.createAsset(
      name: 'بیت‌کوین',
      symbol: 'BTC',
      quantity: 2,
      avgBuyPrice: 100,
      currentPrice: 110,
    );
    await service.createAsset(
      name: 'سکه طلا',
      symbol: 'COIN',
      quantity: 1,
      avgBuyPrice: 50000000,
      currentPrice: 50000000,
    );
    final m = await service.goldFundMetrics();
    expect(m.goldInG, 0);
    expect(m.goldOutG, 0);
    expect(m.goldHoldingG, 0);
  });

  test('deleteClosedTrade removes history without changing inventory',
      () async {
    final asset = await service.createAsset(
      name: 'طلا',
      symbol: 'GOLD',
      quantity: 0,
      avgBuyPrice: 0,
      currentPrice: 30000000,
    );
    await service.registerBuy(
      assetId: asset.id,
      quantity: 10,
      buyPrice: 30000000,
    );
    final open = await service.trades.listOpen();
    await service.closeTrade(
      tradeId: open.first.id!,
      sellPrice: 31000000,
      quantity: 4,
    );
    final closed = await service.trades.listClosed();
    expect(closed.length, 1);

    await service.deleteClosedTrade(closed.first.id!);
    expect(await service.trades.listClosed(), isEmpty);

    final remainingOpen = await service.trades.listOpen();
    expect(remainingOpen.single.quantity, 6);
    final refreshed = await service.assets.get(asset.id!);
    expect(refreshed!.quantity, 6);

    await expectLater(
      service.deleteClosedTrade(remainingOpen.single.id!),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('updateOpenTrade changes lot and resyncs inventory', () async {
    final asset = await service.createAsset(
      name: 'BTC',
      symbol: 'BTC',
      quantity: 0,
    );
    await service.registerBuy(
      assetId: asset.id,
      quantity: 2,
      buyPrice: 100,
      buyFee: 10,
    );
    final open = await service.trades.listOpen();
    final updated = await service.updateOpenTrade(
      tradeId: open.first.id!,
      quantity: 5,
      buyPrice: 80,
      buyFee: 4,
    );
    expect(updated.quantity, 5);
    expect(updated.buyPrice, 80);
    expect(updated.buyFee, 4);

    final refreshed = await service.assets.get(asset.id!);
    expect(refreshed!.quantity, 5);
    // (5 * 80 + 4) / 5 — buy fee is part of average cost.
    expect(refreshed.avgBuyPrice, closeTo(80.8, 1e-9));
  });

  test('avg buy price includes fees across open lots', () async {
    final asset = await service.createAsset(
      name: 'SOL',
      symbol: 'SOL',
      quantity: 0,
    );
    await service.registerBuy(
      assetId: asset.id,
      quantity: 10,
      buyPrice: 100,
      buyFee: 20,
    );
    final refreshed = await service.assets.get(asset.id!);
    expect(refreshed!.avgBuyPrice, closeTo(102, 1e-9));
    expect(refreshed.quantity, 10);
  });

  test('updateOpenTrade rejects closed lots', () async {
    final asset =
        await service.createAsset(name: 'ETH', symbol: 'ETH', quantity: 0);
    await service.registerBuy(assetId: asset.id, quantity: 1, buyPrice: 50);
    final lot = (await service.trades.listOpen()).single;
    await service.closeTrade(tradeId: lot.id!, sellPrice: 60);
    final closed = (await service.trades.listClosed()).single;
    await expectLater(
      service.updateOpenTrade(
        tradeId: closed.id!,
        quantity: 1,
        buyPrice: 50,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('applyLivePrices updates crypto from Wallex TMN quotes', () async {
    final btc = await service.createAsset(
      name: 'Bitcoin',
      symbol: 'BTC',
      quantity: 1,
      avgBuyPrice: 1e9,
      currentPrice: 1e9,
    );
    await service.createAsset(
      name: 'آپارتمان',
      symbol: 'REAL',
      quantity: 1,
      avgBuyPrice: 10,
      currentPrice: 10,
    );
    final n = await service.applyLivePrices(
      usdtTmn: 100000,
      quotes: const [
        CommodityQuote(
          id: 'wallex_BTCTMN',
          name: 'بیت‌کوین',
          symbol: 'BTC',
          unit: 'toman',
          price: 8e9,
          marketSymbol: 'BTCTMN',
        ),
      ],
    );
    expect(n, 1);
    expect((await service.assets.get(btc.id!))!.currentPrice, 8e9);
  });

  test('coin buy and sell move fund cash and stay out of gram totals', () async {
    final notes = encodeAssetNotes(
      kind: AssetKind.coin,
      meta: const AssetMeta(coinType: 'emami'),
    );
    final coin = await service.createAsset(
      name: 'سکه امامی',
      symbol: 'COIN',
      notes: notes,
      currentPrice: 280000000,
    );
    await service.createAsset(
      name: 'طلا',
      symbol: 'GOLD',
      quantity: 2,
      avgBuyPrice: 30000000,
      currentPrice: 30000000,
    );
    await service.registerBuy(
      assetId: coin.id,
      quantity: 3,
      buyPrice: 250000000,
      buyNote: withGoldFundTag('بازار', 'opc'),
      buyDate: '2026-04-01',
    );
    final open = await service.trades.listOpen();
    final lot = open.singleWhere((t) => t.assetId == coin.id);
    await service.closeTrade(
      tradeId: lot.id!,
      sellPrice: 270000000,
      quantity: 1,
      sellDate: '2026-05-01',
      sellNote: withGoldFundTag('فروش', 'ops'),
    );
    final m = await service.goldFundMetrics();
    expect(m.goldHoldingG, 2);
    expect(m.coinHolding, 2);
    expect(m.coinIn, 3);
    expect(m.coinOut, 1);
    final assets = await service.assets.listAll();
    final book = GoldFundBook.compute(
      assets: assets,
      openTrades: await service.trades.listOpen(),
      closedTrades: await service.trades.listClosed(),
      ledger: const <GoldCashEntry>[],
    );
    expect(book.holdingG18, closeTo(2, 1e-9));
    expect(book.coinCount, 2);
    expect(book.cashRows.map((r) => r.kind), [GoldCashRowKind.buy, GoldCashRowKind.sell]);
    expect(book.cashRows.first.coinType, CoinType.emami);
    expect(book.cashRows.first.pieces, 3);
    expect(book.cashRows.first.amount, closeTo(-3 * 250000000, 1));
    expect(book.cashRows.last.pieces, 1);
    expect(book.cash, closeTo(-3 * 250000000 + 270000000, 1));
    expect(book.total, closeTo(book.value + book.coinValue + book.cash, 1));
    await expectLater(
      service.closeTrade(
        tradeId: (await service.trades.listOpen()).firstWhere((t) => t.assetId == coin.id).id!,
        sellPrice: 270000000,
        quantity: 5,
      ),
      throwsA(isA<ArgumentError>()),
    );
  });
}
