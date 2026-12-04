import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest/config/app_config.dart';
import 'package:invest/data/biz_store.dart';
import 'package:invest/data/pwo_store.dart';
import 'package:invest/domain/models/app_settings.dart';
import 'package:invest/domain/models/asset.dart';
import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/bank_check.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/gold_cash_entry.dart';
import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/services/holding_metrics.dart';
import 'package:invest/domain/services/pwo_ledger.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:invest/state/app_state.dart';
import 'package:invest/ui/pages/checks_page.dart';
import 'package:invest/ui/pages/dashboard_page.dart';
import 'package:invest/ui/widgets/dashboard_compact.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';
import 'package:invest/ui/widgets/dashboard_sections.dart';
import 'package:provider/provider.dart';
import 'package:shamsi_date/shamsi_date.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _iso(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CurrencyMode.reset();
    BizStore.instance.debugReset();
    PwoStore.instance.debugReset();
  });

  tearDown(() {
    CurrencyMode.reset();
    BizStore.instance.debugReset();
    PwoStore.instance.debugReset();
    resetDashboardExpandCache();
  });

  test('bazaar tiles skip crypto and keep each rate once', () {
    final rates = dashboardLiveRates(const [
      CommodityQuote(id: 'btc', name: 'بیت‌کوین', symbol: 'BTC', unit: 'toman', price: 8e9),
      CommodityQuote(id: 'gold', name: 'طلای ۱۸ عیار', symbol: 'GOLD', unit: 'toman', price: 7.2e6),
      CommodityQuote(id: 'usdt', name: 'تتر', symbol: 'USDT', unit: 'toman', price: 113850),
      CommodityQuote(id: 'eth', name: 'اتریوم', symbol: 'ETH', unit: 'toman', price: 1),
      CommodityQuote(id: 'usd', name: 'دلار آمریکا', symbol: 'USD', unit: 'toman', price: 113200),
      CommodityQuote(id: 'wallex_shib', name: 'شیبا', symbol: 'SHIB', unit: 'toman', price: 2),
      CommodityQuote(id: 'eur', name: 'یورو', symbol: 'EUR', unit: 'toman', price: 0),
    ]);
    expect(rates.map((q) => q.id).toList(), ['usd', 'usdt', 'gold']);
  });

  test('quota status is a word, not a second amount', () {
    expect(dashQuotaStatus(annualCap: 0, remainingAnnual: 0), 'سهمیه سالانه صفر است');
    expect(dashQuotaStatus(annualCap: 10, remainingAnnual: 4), 'سهمیه سالانه باقی‌مانده دارد');
    expect(dashQuotaStatus(annualCap: 10, remainingAnnual: 0), 'سهمیه سالانه تمام شده');
  });

  test('gold classes merge mints and leave currency in other', () {
    final gold = Asset(id: 1, name: 'سکه امامی', symbol: 'COIN', quantity: 2);
    final gold2 = Asset(id: 2, name: 'امامی دوم', symbol: 'COIN', quantity: 1);
    final bullion = Asset(id: 3, name: 'طلای آب‌شده', symbol: 'GOLD', quantity: 5);
    final cash = Asset(id: 4, name: 'دلار نقد', symbol: 'USD', quantity: 10, notes: '[kind:cash]');
    HoldingMetrics m(double qty, double value) => HoldingMetrics(
          quantity: qty,
          currentPrice: qty == 0 ? 0 : value / qty,
          avgBuyPrice: 1,
          costBasis: qty,
          marketValue: value,
          unrealizedPnl: value - qty,
        );
    final holdings = <DashHolding>[
      (asset: gold, metrics: m(2, 40)),
      (asset: gold2, metrics: m(1, 20)),
      (asset: bullion, metrics: m(5, 10)),
      (asset: cash, metrics: m(10, 7)),
    ];
    final classes = goldClassRows(holdings);
    expect(classes.map((r) => r.name).toList(), ['سکه امامی', 'طلای آب‌شده']);
    expect(classes.first.quantity, 3);
    expect(classes.first.value, 60);
    final other = otherAssetRows(holdings);
    expect(other.single.name, 'دلار نقد');
    expect(other.single.kind, AssetKind.cash);
    expect(dashUnits(15, AssetKind.stock), fa('15 سهم'));
  });

  testWidgets('each dashboard figure and section appears once', (tester) async {
    final now = DateTime.now();
    final today = _iso(now);
    final j = Jalali.fromDateTime(now);
    BizStore.instance.debugSet(BizSnapshot({
      'year': 1405,
      'trades': [
        {
          'id': 1,
          'buy_date': '1405/01/01',
          'sell_date': '1405/03/01',
          'buy_amount': 1000000,
          'sell_amount': 5000000,
        },
      ],
      'months': [
        {'year': 1405, 'month': 1, 'income': 2000000, 'staff': 0, 'ads': 0, 'pwo': 0},
        {'year': 1405, 'month': 3, 'income': 4000000, 'staff': 0, 'ads': 0, 'pwo': 0},
      ],
    }));
    PwoStore.instance.debugSetLoaded(PwoLedger(
      target: 20000000,
      people: [PwoPerson(id: 'p0', name: 'M')],
      months: {
        pwoMonthKey(j.year, j.month): PwoMonth(
          year: j.year,
          month: j.month,
          amounts: {'p0': 18000000},
        ),
      },
      tags: {pwoSeedTag},
    ));

    final settings = AppSettings(calendar: AppConfig.calendarGregorian)
      ..goldFundLedger = [
        const GoldCashEntry(id: 'c', kind: GoldCashKind.deposit, amount: 750000, date: '2026-01-01'),
      ];
    final state = AppState()
      ..loading = false
      ..authenticated = true
      ..offline = false
      ..pricesUpdatedAt = now.subtract(const Duration(hours: 3))
      ..settings = settings
      ..commodityIndex = [
        const CommodityQuote(id: 'usd', name: 'دلار آمریکا', symbol: 'USD', unit: 'toman', price: 113200, change24h: 0.4),
        const CommodityQuote(id: 'usdt', name: 'تتر', symbol: 'USDT', unit: 'toman', price: 113850, change24h: 0.8),
        const CommodityQuote(id: 'gold', name: 'طلای ۱۸ عیار', symbol: 'GOLD', unit: 'toman_per_gram', price: 7200000, change24h: 1.2),
        const CommodityQuote(id: 'coin', name: 'سکه امامی', symbol: 'COIN', unit: 'toman', price: 78500000, change24h: -0.2),
        const CommodityQuote(id: 'btc', name: 'بیت‌کوین', symbol: 'BTC', unit: 'toman', price: 8e9, change24h: 1),
      ]
      ..assets = [
        Asset(id: 1, name: 'طلای آب‌شده', symbol: 'GOLD', quantity: 12.4, avgBuyPrice: 800000, currentPrice: 1000000),
        Asset(id: 2, name: 'سکه امامی', symbol: 'COIN', quantity: 4, avgBuyPrice: 20000000, currentPrice: 30000000),
        Asset(id: 3, name: 'فولاد', symbol: 'فولاد', quantity: 15, avgBuyPrice: 10000, currentPrice: 20000, notes: '[kind:stock]'),
      ]
      ..openTrades = [
        Trade(assetId: 1, status: AppConfig.tradeOpen, quantity: 12.4, buyPrice: 800000, assetName: 'طلای آب‌شده', assetSymbol: 'GOLD', currentPrice: 1000000),
        Trade(assetId: 2, status: AppConfig.tradeOpen, quantity: 4, buyPrice: 20000000, assetName: 'سکه امامی', assetSymbol: 'COIN', currentPrice: 30000000),
        Trade(assetId: 3, status: AppConfig.tradeOpen, quantity: 15, buyPrice: 10000, assetName: 'فولاد', assetSymbol: 'فولاد', currentPrice: 20000),
      ]
      ..closedTrades = [
        Trade(assetId: 9, status: AppConfig.tradeClosed, quantity: 1, buyPrice: 1, sellPrice: 2, sellDate: '2020-01-15', realizedPnl: 8000000),
        Trade(assetId: 9, status: AppConfig.tradeClosed, quantity: 1, buyPrice: 1, sellPrice: 2, sellDate: today, realizedPnl: 1500000),
      ]
      ..checks = [
        BankCheck(
          direction: checkDirectionPayable,
          amount: 2000000,
          issueDate: _iso(now.subtract(const Duration(days: 40))),
          dueDate: _iso(now.subtract(const Duration(days: 2))),
        ),
        BankCheck(
          direction: checkDirectionReceivable,
          amount: 7000000,
          issueDate: today,
          dueDate: _iso(now.add(const Duration(days: 3))),
        ),
      ];

    tester.view.physicalSize = const Size(480, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: const MaterialApp(
          locale: Locale('fa', 'IR'),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: DashboardPage()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final order = <Key>[
      const ValueKey('cd-value-hero'),
      const ValueKey('cd-sec-index'),
      const ValueKey('cd-sec-pnl'),
      const ValueKey('cd-sec-gold'),
      const ValueKey('cd-sec-other'),
      const ValueKey('cd-sec-cheques'),
      const ValueKey('cd-sec-withdraw'),
      const ValueKey('cd-sec-pwo'),
      const ValueKey('cd-sec-property'),
      const ValueKey('cd-sec-ledger'),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        tester.getTopLeft(find.byKey(order[i])).dy,
        greaterThan(tester.getTopLeft(find.byKey(order[i - 1])).dy),
        reason: '${order[i]} below ${order[i - 1]}',
      );
    }

    final texts = tester.widgetList<Text>(find.byType(Text)).map((w) => w.data ?? '').toList();
    void once(String s) {
      expect(texts.where((t) => t == s).length, 1, reason: s);
    }

    once('شاخص بازار');
    once('سود و زیان');
    once('نیازمند توجه طلا و سکه');
    once('سایر دارایی‌ها');
    once('چک‌ها');
    once('برداشت');
    once('PWO');
    once('ملک');
    once('دفتر');
    once('ارزش پورتفو');
    once('دلار آمریکا');
    once('تتر');
    once('طلای ۱۸ عیار');
    once('صندوق طلا و ماشین‌حساب');
    // The mint name labels both the live rate and the holding class.
    expect(texts.where((t) => t == 'سکه امامی').length, 2);
    once('فولاد');
    once(fa('15 سهم'));
    expect(texts.where((t) => t.contains('سود باز')).length, 1);
    expect(texts.where((t) => t == 'قیمت‌ها قدیمی').length, 1);
    expect(find.text('بیت‌کوین'), findsNothing);
    expect(find.text('پروژه‌ها'), findsNothing);
    expect(find.text('ترکیب'), findsNothing);
    expect(find.textContaining('۲۰ هزار'), findsNothing);
    expect(find.byType(ChecksDashboardCard), findsNothing);
    expect(find.byKey(const ValueKey('cd-today-strip')), findsNothing);
    expect(find.byKey(const ValueKey('cd-rates')), findsNothing);
    expect(find.byKey(const ValueKey('cd-pwo')), findsNothing);
    expect(find.byKey(const ValueKey('cd-summary')), findsNothing);
    expect(find.byKey(const ValueKey('dash-upcoming')), findsNothing);
    expect(find.byKey(const ValueKey('dash-currency-toggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('currency-toggle-toman')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-pwo-total')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-withdrawable')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-pnl-realized')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-pnl-year')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-gold-cash')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-gold-coins')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-gold-grams')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-cheque-overdue')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-cheque-week')), findsOneWidget);
    expect(find.byKey(const ValueKey('dash-cheque-net')), findsOneWidget);
    expect(find.byTooltip('ماشین‌حساب طلا'), findsOneWidget);

    final realized = tester.widget<Text>(find.byKey(const ValueKey('dash-pnl-realized'))).data;
    final year = tester.widget<Text>(find.byKey(const ValueKey('dash-pnl-year'))).data;
    expect(realized, signedToman(9500000));
    expect(year, signedToman(1500000));
    expect(realized, isNot(year));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dash-gold-grams'))).data, fa(formatGrams(12.4)));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dash-gold-coins'))).data, fa('4'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dash-gold-cash'))).data, fa(formatCompactToman(750000)));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dash-cheque-overdue'))).data, fa('1 چک'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dash-cheque-week'))).data, fa('1 چک'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('dash-cheque-net'))).data, signedToman(5000000));
    expect(tester.widget<Text>(find.byKey(const ValueKey('biz-dash-profit'))).data, signedToman(4000000));
    final net = tester.widget<Text>(find.byKey(const ValueKey('biz-dash-net'))).data;
    expect(net, isNot(signedToman(4000000)));
    expect(find.textContaining('درآمد تکراری'), findsOneWidget);
    final pwoLine = tester.widget<Text>(find.byKey(const ValueKey('dash-pwo-total'))).data!;
    expect(pwoLine.contains(fa(formatCompactToman(18000000))), isTrue);
    expect(texts.where((t) => t == pwoLine).length, 1);
    // The month total stays inside the «از هدف» line. A person's own amount
    // may repeat that number when one person took the whole month.
    expect(find.text(fa(formatCompactToman(18000000))), findsOneWidget);
    expect(find.byKey(const ValueKey('cd-anchor-caption')), findsOneWidget);
    expect(find.byKey(const ValueKey('bank-sms-card')), findsNothing);
    final goldQuote = state.commodityIndex.firstWhere((q) => q.id == 'gold');
    expect(find.text(fa(goldQuote.formatPrice(compact: true))), findsOneWidget);
    expect(find.text(fa(formatCompactToman(7200000))), findsNothing);
  });

  testWidgets('sections with no data are left out', (tester) async {
    PwoStore.instance.debugSetLoaded(PwoLedger(
      target: 0,
      people: const [],
      months: const {},
      tags: {pwoSeedTag},
    ));
    final state = AppState()
      ..loading = false
      ..authenticated = true
      ..settings = AppSettings(calendar: AppConfig.calendarGregorian)
      ..assets = [
        Asset(id: 1, name: 'دلار نقد', symbol: 'USD', quantity: 10, avgBuyPrice: 1000, currentPrice: 1100, notes: '[kind:cash]'),
      ]
      ..openTrades = [
        Trade(assetId: 1, status: AppConfig.tradeOpen, quantity: 10, buyPrice: 1000, currentPrice: 1100, assetName: 'دلار نقد', assetSymbol: 'USD'),
      ];
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: const MaterialApp(home: Scaffold(body: DashboardPage())),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('cd-value-hero')), findsOneWidget);
    expect(find.byKey(const ValueKey('cd-sec-other')), findsOneWidget);
    expect(find.byKey(const ValueKey('cd-sec-withdraw')), findsOneWidget);
    for (final id in ['index', 'pnl', 'gold', 'cheques', 'pwo', 'property', 'ledger']) {
      expect(find.byKey(ValueKey('cd-sec-$id')), findsNothing, reason: id);
    }
  });
}
