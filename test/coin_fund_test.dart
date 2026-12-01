import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest/config/app_config.dart';
import 'package:invest/domain/models/app_settings.dart';
import 'package:invest/domain/models/asset.dart';
import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/asset_meta.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/gold_cash_entry.dart';
import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/services/backup_payload.dart';
import 'package:invest/domain/services/coin_trade.dart';
import 'package:invest/domain/services/commodity_index_service.dart';
import 'package:invest/domain/services/gold_fund_book.dart';
import 'package:invest/domain/services/gold_quote_parser.dart';
import 'package:invest/domain/services/live_toman_price.dart';
import 'package:invest/domain/services/portfolio_valuation.dart';
import 'package:invest/state/app_state.dart';
import 'package:invest/ui/pages/gold_fund_page.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:provider/provider.dart';

void main() {
  const gold18 = 26455000.0;

  Map<String, dynamic> tgjuBody({
    String? sekee = '2850000000',
    String? sekeb = '2700000000',
    String? nim = '1500000000',
    String? rob = '800000000',
    String? gerami = '450000000',
    String? sekeeBuy,
    String? retailSekeb,
    bool mini = true,
  }) =>
      {
        'current': {
          'geram18': {'p': '264550000', 'dp': 0.4},
          if (sekee != null) 'sekee': {'p': sekee, 'dp': 1.1},
          if (sekeb != null) 'sekeb': {'p': sekeb, 'dp': 0.2},
          if (nim != null) 'nim': {'p': nim, 'dp': -0.3},
          if (rob != null) 'rob': {'p': rob},
          if (gerami != null) 'gerami': {'p': gerami, 'dp': 0.5},
          if (sekeeBuy != null) 'sekee_buy': {'p': sekeeBuy},
          if (retailSekeb != null) 'retail_sekeb': {'p': retailSekeb, 'dp': 0.9},
          if (mini) 'gold_mini_size': {'p': '264550000'},
        },
      };

  test('legacy سکه names map to a mint without touching explicit gold or پارسیان', () {
    expect(detectAssetKind(name: 'سکه امامی', symbol: 'GOLD'), AssetKind.coin);
    expect(detectCoinType(name: 'سکه امامی', symbol: 'GOLD'), CoinType.emami);
    expect(detectAssetKind(name: 'سکه بهار آزادی'), AssetKind.coin);
    expect(detectCoinType(name: 'سکه بهار آزادی'), CoinType.bahar);
    expect(detectCoinType(name: 'نیم‌سکه'), CoinType.nim);
    expect(detectCoinType(name: 'ربع سکه'), CoinType.rob);
    expect(detectCoinType(name: 'سکه گرمی'), CoinType.gerami);
    expect(detectCoinType(name: 'نیم سکه بهار آزادی'), CoinType.nim);
    expect(detectAssetKind(name: 'سکه طلا', symbol: 'COIN'), AssetKind.other);
    expect(detectAssetKind(name: 'سکه ناشناس', symbol: 'GOLD'), AssetKind.other);
    expect(detectAssetKind(name: 'سکه پارسیان', symbol: 'GOLD'), AssetKind.gold);
    expect(detectAssetKind(name: 'طلای پارسیان'), AssetKind.gold);
    expect(detectAssetKind(name: 'سکه امامی', notes: '[kind:gold]'), AssetKind.gold);
    expect(
      detectAssetKind(
        name: 'هدیه',
        notes: '[kind:coin] [meta:{"coinType":"rob"}]',
      ),
      AssetKind.coin,
    );
    expect(
      detectCoinType(name: 'هدیه', notes: '[meta:{"coinType":"rob"}]'),
      CoinType.rob,
    );
    final encoded = encodeAssetNotes(
      kind: AssetKind.coin,
      meta: const AssetMeta(coinType: 'nim'),
      freeNotes: 'هدیه',
    );
    final parts = parseAssetNotes(encoded);
    expect(parts.kind, AssetKind.coin);
    expect(parts.meta.coinType, 'nim');
    expect(parts.freeNotes, 'هدیه');
    expect(assetMetaCardSummary(AssetKind.coin, parts.meta), 'نیم سکه');
  });

  test('TGJU coin keys: good, missing, zero, absurd scale, buy and retail', () {
    final good = GoldQuoteParser.coinsFromTgju(tgjuBody());
    expect(good.map((c) => c.type), CoinType.values);
    expect(good.first.priceToman, 285000000);
    expect(good.first.change24hPct, closeTo(1.1, 1e-9));
    expect(good.first.source, 'tgju');
    final byType = {for (final c in good) c.type: c.priceToman};
    expect(byType[CoinType.bahar], 270000000);
    expect(byType[CoinType.nim], 150000000);
    expect(byType[CoinType.rob], 80000000);
    expect(byType[CoinType.gerami], 45000000);

    final missing = GoldQuoteParser.coinsFromTgju(tgjuBody(sekeb: null));
    expect(missing.map((c) => c.type), isNot(contains(CoinType.bahar)));

    final zero = GoldQuoteParser.coinsFromTgju(tgjuBody(sekee: '0'));
    expect(zero.map((c) => c.type), isNot(contains(CoinType.emami)));
    final nan = GoldQuoteParser.coinsFromTgju(tgjuBody(sekee: 'NaN'));
    expect(nan.map((c) => c.type), isNot(contains(CoinType.emami)));

    // Forgot to divide by 10 (10× toman) and a gram price used as a full coin.
    final scaled = GoldQuoteParser.coinsFromTgju(tgjuBody(sekee: '28500000000'));
    expect(scaled.map((c) => c.type), isNot(contains(CoinType.emami)));
    final gram = GoldQuoteParser.coinsFromTgju(tgjuBody(sekee: '${(gold18 * 10).round()}'));
    expect(gram.map((c) => c.type), isNot(contains(CoinType.emami)));

    final buyIgnored = GoldQuoteParser.coinsFromTgju(
      tgjuBody(sekee: '2850000000', sekeeBuy: '1'),
    );
    expect(buyIgnored.firstWhere((c) => c.type == CoinType.emami).priceToman, 285000000);
    final onlyBuy = GoldQuoteParser.coinsFromTgju(tgjuBody(sekee: null, sekeeBuy: '2850000000'));
    expect(onlyBuy.map((c) => c.type), isNot(contains(CoinType.emami)));

    final retail = GoldQuoteParser.coinsFromTgju(
      tgjuBody(sekeb: null, retailSekeb: '2700000000'),
    );
    final bahar = retail.firstWhere((c) => c.type == CoinType.bahar);
    expect(bahar.priceToman, 270000000);
    expect(bahar.source, 'tgju_retail');

    expect(GoldQuoteParser.coinsFromTgju({'current': {}}), isEmpty);
    expect(
      GoldQuoteParser.isSaneCoinToman(CoinType.emami, double.nan, gold18: gold18),
      isFalse,
    );
  });

  test('live emami replaces the melt index; holdings ignore the melt row', () {
    final gold = CommodityQuote(
      id: 'gold',
      name: 'طلای ۱۸ عیار',
      symbol: 'GOLD',
      unit: 'toman_per_gram',
      price: gold18,
      goldKarat: 18,
      change24h: 0.4,
    );
    final melt = CommodityQuote(
      id: 'coin',
      name: 'سکه',
      symbol: 'COIN',
      unit: 'toman',
      price: 1,
    );
    final melted = CommodityIndexService.alignDerivedQuotes([gold, melt]);
    final meltRow = melted.firstWhere((q) => q.id == 'coin');
    expect(meltRow.name, 'سکه تمام (تقریبی)');
    expect(meltRow.price, closeTo(gold18 * kFullCoin18kGrams, 1));

    final live = GoldQuoteParser.coinsFromTgju(tgjuBody());
    final aligned = CommodityIndexService.alignDerivedQuotes(
      CommodityIndexService.applyLiveCoinQuotes([gold, melt], live),
    );
    final emami = aligned.firstWhere((q) => q.id == 'coin');
    expect(emami.name, 'سکه امامی');
    expect(emami.unit, kLiveCoinUnit);
    expect(emami.price, 285000000);
    expect(aligned.map((q) => q.id), containsAll(['coin_bahar', 'coin_nim', 'coin_rob', 'coin_gerami']));

    const notes = '[kind:coin] [meta:{"coinType":"emami"}]';
    expect(
      liveTomanPriceFor(name: 'سکه امامی', symbol: 'COIN', notes: notes, quotes: [meltRow]),
      isNull,
    );
    expect(
      liveTomanPriceFor(name: 'سکه امامی', symbol: 'COIN', notes: notes, quotes: aligned),
      285000000,
    );
    expect(
      liveTomanPriceFor(
        name: 'نیم سکه',
        symbol: 'COIN',
        notes: '[kind:coin] [meta:{"coinType":"nim"}]',
        quotes: aligned,
      ),
      150000000,
    );
    expect(
      liveTomanPriceFor(name: 'سکه ناشناس', symbol: 'COIN', quotes: aligned),
      isNull,
    );
    expect(
      liveTomanPriceFor(name: 'طلای پارسیان', symbol: 'GOLD', quotes: aligned, goldTmn: gold18),
      gold18,
    );
  });

  test('valuation counts a coin once and the fund total adds cash beside it', () {
    final bullion = Asset(
      id: 1,
      name: 'طلای ۱۸',
      symbol: 'GOLD',
      quantity: 2,
      avgBuyPrice: 20000000,
      currentPrice: 26000000,
    );
    final coin = Asset(
      id: 2,
      name: 'سکه امامی',
      symbol: 'COIN',
      quantity: 2,
      avgBuyPrice: 200000000,
      currentPrice: 250000000,
      notes: encodeAssetNotes(kind: AssetKind.coin, meta: const AssetMeta(coinType: 'emami')),
    );
    const cash = 50000000.0;
    final v = PortfolioValuation.of(
      assets: [bullion, coin],
      openTrades: const [],
      goldFundCash: cash,
    );
    expect(v.goldValue, 2 * 26000000);
    expect(v.coinValue, 2 * 250000000);
    expect(v.coinCount, 2);
    expect(v.holdingsValue, v.goldValue + v.coinValue);
    expect(v.nav, v.holdingsValue + cash);
    expect(v.groups.map((g) => g.kind).toSet(), {AssetKind.gold, AssetKind.coin});

    final book = GoldFundBook.compute(
      assets: [bullion, coin],
      openTrades: [
        Trade(id: 1, assetId: 1, status: AppConfig.tradeOpen, quantity: 2, buyPrice: 20000000, assetName: 'طلای ۱۸'),
        Trade(
          id: 2,
          assetId: 2,
          status: AppConfig.tradeOpen,
          quantity: 2,
          buyPrice: 200000000,
          buyNote: '[gf:b1]',
          assetName: 'سکه امامی',
        ),
      ],
      closedTrades: const [],
      ledger: [
        const GoldCashEntry(id: 'c', kind: GoldCashKind.opening, amount: cash, date: '2026-01-01'),
      ],
    );
    expect(book.value, v.goldValue);
    expect(book.coinValue, v.coinValue);
    expect(book.cash, closeTo(cash - 2 * 200000000, 1));
    expect(book.total, closeTo(book.value + book.coinValue + book.cash, 1));
    expect(book.cashRows.last.coinType, CoinType.emami);
    expect(book.coins.single.grams18, closeTo(2 * CoinType.emami.grams18, 1e-6));
    expect(book.holdingG18, closeTo(2, 1e-9));
  });

  test('cannot sell more coins than are held', () {
    final lots = [
      Trade(id: 1, assetId: 1, status: AppConfig.tradeOpen, quantity: 2, buyPrice: 10, buyDate: '2026-01-01'),
      Trade(id: 2, assetId: 1, status: AppConfig.tradeOpen, quantity: 1, buyPrice: 12, buyDate: '2026-02-01'),
    ];
    final ok = planCoinSell(openLots: lots, count: 3, pricePerCoin: 20, sellDay: '2026-03-01');
    expect(ok.canRecord, isTrue);
    expect(ok.takes.map((t) => t.quantity), [2, 1]);
    expect(ok.takes.first.closesWholeLot, isTrue);
    final over = planCoinSell(openLots: lots, count: 4, pricePerCoin: 20);
    expect(over.canRecord, isFalse);
    expect(over.error, 'بیشتر از موجودی سکه است.');
    expect(planCoinSell(openLots: lots, count: 0, pricePerCoin: 20).canRecord, isFalse);
    expect(parseCoinCount('۳'), 3);
    expect(parseCoinCount('1.5'), isNull);
    expect(parseCoinCount('0'), isNull);
    final early = planCoinSell(openLots: lots, count: 1, pricePerCoin: 20, sellDay: '2025-12-01');
    expect(early.canRecord, isFalse);
    expect(early.error, contains('2026-01-01'));
  });

  test('backup round-trip keeps coin type in notes and the fund tag on the trade', () {
    final notes = encodeAssetNotes(
      kind: AssetKind.coin,
      meta: const AssetMeta(coinType: 'bahar'),
      freeNotes: 'ویترین',
    );
    final payload = BackupPayload(
      exportedAt: '2026-12-01T00:00:00',
      settings: AppSettings(),
      assets: [
        Asset(
          id: 7,
          name: 'سکه بهار آزادی',
          symbol: 'COIN',
          quantity: 4,
          avgBuyPrice: 200000000,
          currentPrice: 210000000,
          notes: notes,
        ),
      ],
      trades: [
        Trade(
          id: 9,
          assetId: 7,
          status: AppConfig.tradeOpen,
          quantity: 4,
          buyPrice: 200000000,
          buyNote: '[gf:opb] ویترین',
          assetName: 'سکه بهار آزادی',
          assetSymbol: 'COIN',
        ),
      ],
      withdrawals: const [],
    );
    final back = BackupPayload.fromJson(payload.toJson());
    final asset = back.assets.single;
    final parts = parseAssetNotes(asset.notes);
    expect(parts.kind, AssetKind.coin);
    expect(parts.meta.coinType, 'bahar');
    expect(parts.freeNotes, 'ویترین');
    expect(asset.quantity, 4);
    expect(back.trades.single.buyNote, '[gf:opb] ویترین');
    expect(detectAssetKind(name: asset.name, symbol: asset.symbol, notes: asset.notes), AssetKind.coin);
  });

  testWidgets('سکه tab lists holdings, profit colors, and blocks an oversell', (tester) async {
    final state = AppState()
      ..loading = false
      ..authenticated = true
      ..settings = AppSettings(calendar: AppConfig.calendarGregorian)
      ..commodityIndex = [
        const CommodityQuote(
          id: 'coin',
          name: 'سکه امامی',
          symbol: 'COIN',
          unit: kLiveCoinUnit,
          price: 250000000,
        ),
      ]
      ..assets = [
        Asset(
          id: 1,
          name: 'سکه امامی',
          symbol: 'COIN',
          quantity: 3,
          avgBuyPrice: 200000000,
          currentPrice: 250000000,
          notes: encodeAssetNotes(kind: AssetKind.coin, meta: const AssetMeta(coinType: 'emami')),
        ),
        Asset(
          id: 2,
          name: 'ربع سکه',
          symbol: 'COIN',
          quantity: 2,
          avgBuyPrice: 80000000,
          currentPrice: 60000000,
          notes: encodeAssetNotes(kind: AssetKind.coin, meta: const AssetMeta(coinType: 'rob')),
        ),
      ]
      ..openTrades = [
        Trade(
          id: 10,
          assetId: 1,
          status: AppConfig.tradeOpen,
          quantity: 3,
          buyPrice: 200000000,
          buyDate: '2026-01-01',
          assetName: 'سکه امامی',
        ),
        Trade(
          id: 11,
          assetId: 2,
          status: AppConfig.tradeOpen,
          quantity: 2,
          buyPrice: 80000000,
          buyDate: '2026-02-01',
          assetName: 'ربع سکه',
        ),
      ]
      ..settings.goldFundLedger = [
        const GoldCashEntry(id: 'a', kind: GoldCashKind.opening, amount: 100000000, date: '2026-01-01'),
      ];

    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: const MaterialApp(
        locale: Locale('fa', 'IR'),
        home: GoldFundPage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('gf-summary-total')), findsOneWidget);
    expect(find.byKey(const ValueKey('gf-tab-gold')), findsOneWidget);
    expect(find.text('جمع کل صندوق'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('gf-tab-coin')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gf-coin-card-emami')), findsOneWidget);
    expect(find.byKey(const ValueKey('gf-coin-card-rob')), findsOneWidget);
    expect(find.text('تمام امامی'), findsWidgets);
    expect(find.text('ربع سکه'), findsWidgets);
    expect(find.textContaining('عدد'), findsWidgets);
    final up = tester.widget<Text>(find.byKey(const ValueKey('gf-coin-pnl-emami')));
    final down = tester.widget<Text>(find.byKey(const ValueKey('gf-coin-pnl-rob')));
    expect(up.style?.color, AppTheme.positive);
    expect(down.style?.color, AppTheme.negative);

    await tester.ensureVisible(find.byKey(const ValueKey('gf-coin-sell')));
    await tester.tap(find.byKey(const ValueKey('gf-coin-sell')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ct-count')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ct-count')), '9');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ct-error')), findsOneWidget);
    expect(find.textContaining('بیشتر از موجودی'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('ct-save'))).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}
