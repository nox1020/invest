import 'package:flutter_test/flutter_test.dart';
import 'package:invest/config/app_config.dart';
import 'package:invest/domain/models/metrics.dart';
import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/services/portfolio_valuation.dart';
import 'package:invest/ui/widgets/dashboard_compact.dart';

void main() {
  test('signed numbers are isolated left-to-right', () {
    expect(signedPct(6.2).startsWith('\u2066+'), isTrue);
    expect(signedToman(-1200000).startsWith('\u2066'), isTrue);
  });

  test('month P/L uses the close before the Jalali month and excludes buys', () {
    // 1405/08/01 = 2026-10-23; base must be 2026-10-22.
    final series = [
      const SeriesPoint(date: '2026-10-20', value: 900),
      const SeriesPoint(date: '2026-10-22', value: 1000),
      const SeriesPoint(date: '2026-10-24', value: 1200),
    ];
    final buy = Trade(
      assetId: 1,
      status: AppConfig.tradeOpen,
      quantity: 1,
      buyPrice: 150,
      buyDate: '2026-10-24',
    );
    final m = PortfolioTrend.window(
      series: series,
      todayValue: 1300,
      today: '2026-10-25',
      days: 3,
      openTrades: [buy],
    );
    expect(m.baseDate, '2026-10-22');
    expect(m.change, 1300 - 1000 - 150);
    final d = PortfolioTrend.window(
      series: series,
      todayValue: 1300,
      today: '2026-10-25',
      days: 1,
    );
    expect(d.baseDate, '2026-10-24');
    expect(d.change, 100);
    final empty = PortfolioTrend.window(
      series: const [],
      todayValue: 1300,
      today: '2026-10-25',
      days: 1,
    );
    expect(empty.change, isNull);
  });
}
