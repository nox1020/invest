import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest/config/app_config.dart';
import 'package:invest/data/bank_sms_store.dart';
import 'package:invest/domain/models/app_settings.dart';
import 'package:invest/domain/models/asset.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/price_alert.dart';
import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/services/bank_sms_parser.dart';
import 'package:invest/state/app_state.dart';
import 'package:invest/ui/pages/dashboard_page.dart';
import 'package:invest/ui/pages/price_alerts_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BankSmsStore.debugReset();
  });

  tearDown(BankSmsStore.debugReset);

  test('price-alert hits match the old today-strip rule', () {
    final quotes = [
      const CommodityQuote(id: 'usdt', name: 'تتر', symbol: 'USDT', unit: 'toman', price: 100),
    ];
    expect(
      dashboardPriceAlertHits(
        alerts: [PriceAlert(id: 'usdt', above: 90, enabled: true)],
        quotes: quotes,
      ),
      1,
    );
    expect(
      dashboardPriceAlertHits(
        alerts: [PriceAlert(id: 'usdt', above: 150, enabled: true)],
        quotes: quotes,
      ),
      0,
    );
    expect(
      dashboardPriceAlertHits(
        alerts: [PriceAlert(id: 'usdt', above: 90, enabled: false)],
        quotes: quotes,
      ),
      0,
    );
  });

  testWidgets('pending bank SMS is on the dashboard and opens review', (tester) async {
    BankSmsStore.instance
      ..enabled = true
      ..pending.add(BankSmsItem(
        fp: 'a' * 40,
        bank: 'ملت',
        toman: 2500000,
        at: DateTime(2026, 12, 1),
      ));
    final state = AppState()
      ..loading = false
      ..authenticated = true
      ..settings = AppSettings(calendar: AppConfig.calendarGregorian)
      ..assets = [
        Asset(id: 1, name: 'Cash', quantity: 1, avgBuyPrice: 1000, currentPrice: 1000),
      ]
      ..openTrades = [
        Trade(assetId: 1, status: AppConfig.tradeOpen, quantity: 1, buyPrice: 1000, currentPrice: 1000),
      ];
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: const MaterialApp(home: Scaffold(body: DashboardPage())),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bank-sms-card')), findsOneWidget);
    expect(find.text('برداشت‌های بانکی جدید'), findsOneWidget);
    expect(find.text('خواندن پیامک‌ها'), findsOneWidget);
    await tester.tap(find.text('ثبت'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sms-confirm')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a fired price alert opens the alert page from the dashboard', (tester) async {
    final state = AppState()
      ..loading = false
      ..authenticated = true
      ..settings = AppSettings(calendar: AppConfig.calendarGregorian)
      ..commodityIndex = [
        const CommodityQuote(id: 'usdt', name: 'تتر', symbol: 'USDT', unit: 'toman', price: 120),
      ]
      ..assets = [
        Asset(id: 1, name: 'Cash', quantity: 1, avgBuyPrice: 1, currentPrice: 1),
      ];
    state.settings.priceAlerts = [
      PriceAlert(id: 'usdt', name: 'تتر', above: 100, enabled: true),
    ];
    tester.view.physicalSize = const Size(420, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: const MaterialApp(home: Scaffold(body: DashboardPage())),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cd-sec-price-alerts')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('cd-sec-price-alerts')));
    await tester.pumpAndSettle();
    expect(find.byType(PriceAlertsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
