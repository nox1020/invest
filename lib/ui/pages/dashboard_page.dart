import 'package:flutter/material.dart';
import 'package:invest/config/app_config.dart';
import 'package:invest/data/bank_sms_store.dart';
import 'package:invest/data/biz_store.dart';
import 'package:invest/data/pwo_store.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/price_alert.dart';
import 'package:invest/domain/services/connection_status.dart';
import 'package:invest/domain/services/year_nav_compare.dart';
import 'package:invest/domain/services/dashboard_snapshot.dart';
import 'package:invest/domain/services/portfolio_trend.dart';
import 'package:invest/domain/services/portfolio_valuation.dart';
import 'package:invest/domain/utils/dates.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:invest/state/app_state.dart';
import 'package:invest/ui/layout/home_tabs.dart';
import 'package:invest/ui/layout/page_padding.dart';
import 'package:invest/ui/pages/biz_page.dart' show ensureBizReady, showAddAdsSheet;
import 'package:invest/ui/pages/capital_chart_page.dart';
import 'package:invest/ui/pages/checks_page.dart';
import 'package:invest/ui/pages/commodity_index_page.dart';
import 'package:invest/ui/pages/projects_page.dart';
import 'package:invest/ui/pages/pwo_page.dart';
import 'package:invest/ui/pages/trades_page.dart';
import 'package:invest/ui/pages/withdrawals_page.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:invest/ui/widgets/bank_sms_ui.dart';
import 'package:invest/ui/widgets/dash_speed_dial.dart';
import 'package:invest/ui/widgets/dashboard_compact.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';
import 'package:invest/ui/widgets/dashboard_sections.dart';
import 'package:invest/ui/widgets/portfolio_value_card.dart';
import 'package:provider/provider.dart';

/// Armed price alerts whose live quote has crossed the threshold.
int dashboardPriceAlertHits({
  required List<PriceAlert> alerts,
  required List<CommodityQuote> quotes,
}) {
  final prices = <String, double>{
    for (final q in quotes)
      if (q.price != null) q.id: q.price!,
  };
  var hit = 0;
  for (final a in alerts) {
    final v = prices[a.id];
    if (!a.isArmed || v == null) continue;
    final above = a.above != null && a.above! > 0 && v >= a.above!;
    final below = a.below != null && a.below! > 0 && v <= a.below!;
    if (above || below) hit++;
  }
  return hit;
}

/// Portfolio home — value card, then one section per figure.
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) => const _DashboardBody();
}

/// Kept so older widget tests can reset between cases. Sections no longer
/// collapse, so there is nothing to clear.
@visibleForTesting
void resetDashboardExpandCache() {}

class _DashboardBody extends StatefulWidget {
  const _DashboardBody();

  @override
  State<_DashboardBody> createState() => _DashboardBodyState();
}

class _DashboardBodyState extends State<_DashboardBody> {
  bool _sideScheduled = false;

  void _scheduleSide() {
    if (_sideScheduled) return;
    _sideScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ensureBizReady(context, BizStore.instance, refresh: false).catchError((_) {});
      ensurePwoReady(context, PwoStore.instance, refresh: false).catchError((_) {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return ListenableBuilder(
      listenable: Listenable.merge([
        PwoStore.instance,
        BizStore.instance,
        BankSmsStore.instance,
      ]),
      builder: (context, _) => _buildPage(context, state),
    );
  }

  Widget _buildPage(BuildContext context, AppState state) {
    final usdt = state.liveUsdt ?? state.settings.usdtTmnRate;
    CurrencyMode.update(
      currency: state.settings.currency,
      liveUsdt: usdt,
    );
    final snap = DashboardSnapshot.compute(
      assets: state.assets,
      openTrades: state.openTrades,
      closedTrades: state.closedTrades,
      usdtTmn: usdt,
      calendar: state.settings.calendar,
      metrics: state.metrics,
      checks: state.checks,
      goldFundCash: state.goldFundCash,
    );

    final alertHits = dashboardPriceAlertHits(
      alerts: state.settings.priceAlerts,
      quotes: [...state.commodityIndex, ...state.wallexMarkets],
    );
    if (snap.isEmpty && state.assets.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => state.refreshAll(),
        child: _EmptyDashboard(
          offline: state.offline,
          onRetry: () => state.tryGoOnline(),
          leading: [
            const BankSmsCard(),
            if (alertHits > 0) DashPriceAlertSection(count: alertHits),
          ],
        ),
      );
    }

    _scheduleSide();
    final today = todayIso();
    final trend = portfolioTrend30(
      snap: snap,
      growthSeries: state.metrics?.growthSeries ?? const [],
      today: today,
      openTrades: state.openTrades,
      closedTrades: state.closedTrades,
    );
    final conn = state.connectionStatus;
    final dial = [
      SpeedDialAction(
        id: 'qa-trade',
        icon: Icons.add_chart_rounded,
        label: 'ثبت معامله',
        onTap: () => showBuyTradeDialog(context),
      ),
      SpeedDialAction(
        id: 'qa-check',
        icon: Icons.receipt_rounded,
        label: 'ثبت تراکنش',
        onTap: () => openChecksPage(context),
      ),
      SpeedDialAction(
        id: 'qa-withdraw',
        icon: Icons.payments_rounded,
        label: 'ثبت برداشت',
        onTap: () => showWithdrawalChooser(context),
      ),
      SpeedDialAction(
        id: 'qa-ads',
        icon: Icons.campaign_rounded,
        label: 'ثبت مبلغ تبلیغات',
        onTap: () => showAddAdsSheet(context),
      ),
      SpeedDialAction(
        id: 'qa-project',
        icon: Icons.engineering_rounded,
        label: 'پروژه‌ها',
        onTap: () => openProjectsPage(context),
      ),
    ];
    final calendar = state.settings.calendar;
    return DashSpeedDial(
      key: const ValueKey('dash-dial'),
      enabled: state.canMutate,
      actions: dial,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF142820),
              AppTheme.bg,
              Color(0xFF0C1511),
            ],
            stops: [0, 0.28, 1],
          ),
        ),
        child: RefreshIndicator(
          color: AppTheme.positive,
          backgroundColor: AppTheme.card,
          onRefresh: () => state.refreshAll(includeQuotes: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: shellPagePadding().copyWith(
              bottom: kShellListBottomPadding + DashSpeedDial.reserve,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: SizedBox(
                  height: 32,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Center(
                        key: const ValueKey('dash-date-header'),
                        child: Text(
                          fa(formatDisplayDate(today, calendar).replaceFirst(RegExp(r'^0'), '')),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: mutedStyle(12),
                        ),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: _CurrencyToggleSwitch(
                          key: const ValueKey('dash-currency-toggle'),
                          isUsd: state.settings.currency == AppConfig.currencyUsd,
                          onChanged: (usd) async {
                            final picked = usd ? AppConfig.currencyUsd : AppConfig.currencyToman;
                            CurrencyMode.update(
                              currency: picked,
                              liveUsdt: state.liveUsdt ?? state.settings.usdtTmnRate,
                            );
                            final next = state.settings.copyWith(currency: picked);
                            await state.saveSettings(next);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ..._sections(
                context,
                state: state,
                snap: snap,
                trend: trend,
                alertHits: alertHits,
                offline: !conn.isOnline && conn != AppConnectionStatus.localOnly,
              ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _sections(
    BuildContext context, {
    required AppState state,
    required DashboardSnapshot snap,
    required PortfolioTrend trend,
    required int alertHits,
    required bool offline,
  }) {
    final rates = dashboardLiveRates(state.commodityIndex);
    final anyQuote = rates.isNotEmpty ||
        state.commodityIndex.any((q) => (q.price ?? 0) > 0) ||
        state.wallexMarkets.any((q) => (q.price ?? 0) > 0);
    final goldRows = goldClassRows(snap.holdings);
    final otherRows = otherAssetRows(snap.holdings);
    final fundCash = snap.valuation?.goldFundCash ?? 0;
    final showGold = goldRows.isNotEmpty ||
        snap.goldHoldingG > 0 ||
        snap.coinHolding > 0 ||
        fundCash.abs() >= 0.5;
    final yoy = YearNavCompare.fromHistory(
      currentNav: snap.marketValue,
      currentYearKey: snap.yearKey,
      history: state.settings.yearNavHistory,
      liveUsdt: state.liveUsdt ?? state.settings.usdtTmnRate,
    );
    final showPnl = snap.closedCount > 0 ||
        snap.realizedPnl.abs() >= 0.5 ||
        snap.yearRealizedPnl.abs() >= 0.5 ||
        yoy.hasPrior;
    final book = state.checkLedger;
    final showCheques = book.overdueCount > 0 ||
        book.dueSoonCount > 0 ||
        snap.chequeNav.affectsNav;
    final allowance = state.withdrawalAllowance;
    final pwoStore = PwoStore.instance;
    PwoMonthView? pwo;
    if (pwoStore.loaded) {
      final view = pwoDisplayedMonth(pwoStore.ledger, DateTime.now());
      if (view.hasFigure) pwo = view;
    }
    final yearLabel = snap.yearKey.isEmpty ? 'سود امسال' : fa('سود امسال ${snap.yearKey}');

    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: PortfolioValueCard(
          key: const ValueKey('cd-value-hero'),
          snap: snap,
          trend: trend,
          usdIsLive: state.usdtIsLive,
          pricesAsOf: state.pricesAsOf,
          offline: offline,
          refreshing: state.refreshing,
          onOpenCharts: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const CapitalChartPage()),
          ),
        ),
      ),
      const BankSmsCard(),
      if (alertHits > 0) DashPriceAlertSection(count: alertHits),
      if (anyQuote) DashIndexSection(rates: rates),
      if (showPnl)
        DashPnlSection(
          realized: snap.realizedPnl,
          yearRealized: snap.yearRealizedPnl,
          yearLabel: yearLabel,
          yearGrowth: yoy.hasPrior ? yoy.deltaToman : null,
          yearGrowthPct: yoy.hasPrior ? yoy.pct : null,
          priorYearKey: yoy.hasPrior ? yoy.priorYearKey : null,
        ),
      if (showGold)
        DashGoldSection(
          grams: snap.goldHoldingG,
          coins: snap.coinHolding,
          fundCash: fundCash,
          rows: goldRows,
          nav: snap.marketValue,
          onOpenHolding: () => openHomeTab(context, HomeTabs.trades),
        ),
      if (otherRows.isNotEmpty)
        DashOtherSection(
          rows: otherRows,
          nav: snap.marketValue,
          onOpen: () => openHomeTab(context, HomeTabs.trades),
        ),
      if (showCheques)
        DashChequesSection(
          overdue: book.overdueCount,
          thisWeek: book.dueSoonCount,
          net: snap.chequeNav.net,
        ),
      DashWithdrawSection(
        available: state.withdrawableAmount,
        quotaStatus: dashQuotaStatus(
          annualCap: allowance.annualCap,
          remainingAnnual: allowance.remainingAnnual,
        ),
      ),
      if (pwo != null) DashPwoSection(view: pwo),
      const DashPropertySection(),
      const DashLedgerSection(),
      LastUpdatedLine(at: state.lastSyncedAt),
    ];
  }
}

class _EmptyDashboard extends StatelessWidget {
  const _EmptyDashboard({
    required this.offline,
    required this.onRetry,
    this.leading = const [],
  });

  final bool offline;
  final Future<void> Function() onRetry;
  final List<Widget> leading;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: shellPagePadding(),
      children: [
        ...leading,
        SizedBox(height: MediaQuery.sizeOf(context).height * 0.16),
        Container(
          padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [Color(0xFF245A44), Color(0xFF13251C)],
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppTheme.border),
          ),
          child: Column(
            children: [
              Icon(
                offline ? Icons.cloud_off_outlined : Icons.account_balance_outlined,
                size: 42,
                color: AppTheme.muted,
              ),
              const SizedBox(height: 16),
              Text(
                offline ? 'هنوز داده‌ای برای نمایش آفلاین ذخیره نشده است' : 'پورتفوی خالی است',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.title,
                  fontWeight: FontWeight.w800,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                offline
                    ? 'پس از اتصال، دارایی‌ها اینجا جمع می‌شوند.'
                    : 'دارایی را از تب معاملات ثبت کنید تا ارزش، سود و ترکیب اینجا دیده شود.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppTheme.muted,
                  height: 1.45,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 20),
              if (offline)
                OutlinedButton(
                  onPressed: onRetry,
                  child: const Text('تلاش برای اتصال'),
                )
              else
                OutlinedButton(
                  onPressed: () => openHomeTab(context, HomeTabs.trades),
                  child: const Text('رفتن به معاملات'),
                ),
              const SizedBox(height: 8),
              TextButton.icon(
                key: const ValueKey('empty-open-index'),
                onPressed: () => openCommodityIndexPage(context),
                icon: const Icon(Icons.candlestick_chart_rounded, size: 18),
                label: const Text('شاخص بازار'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// «ثبت برداشت» shortcut: choose personal (PWO, per person this month) or
/// system (برداشت از سرمایه، against the annual allowance).
Future<void> showWithdrawalChooser(BuildContext context) {
  Widget option(
    BuildContext c,
    String key,
    IconData icon,
    String title,
    String sub,
    VoidCallback go,
  ) =>
      ListTile(
        key: ValueKey(key),
        leading: CircleAvatar(
          backgroundColor: AppTheme.negative.withValues(alpha: 0.15),
          child: Icon(icon, color: AppTheme.negative),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(sub, style: mutedStyle(12)),
        onTap: () {
          Navigator.of(c).pop();
          go();
        },
      );
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: AppTheme.card,
    builder: (c) => Directionality(
      textDirection: TextDirection.rtl,
      child: SafeArea(
        child: Column(
          key: const ValueKey('withdraw-chooser'),
          mainAxisSize: MainAxisSize.min,
          children: [
            option(
              c,
              'qa-withdraw-personal',
              Icons.person_rounded,
              'ثبت برداشت شخصی',
              'PWO · برداشت یک نفر در این ماه',
              () => showPwoPersonalWithdrawal(context),
            ),
            option(
              c,
              'qa-withdraw-system',
              Icons.account_balance_rounded,
              'ثبت برداشت سیستم',
              'برداشت از سرمایه · سهمیهٔ سالانه',
              () => showRecordWithdrawalDialog(context),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
}

class _CurrencyToggleSwitch extends StatelessWidget {
  const _CurrencyToggleSwitch({
    super.key,
    required this.isUsd,
    required this.onChanged,
  });

  final bool isUsd;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: isUsd ? 'واحد پول: دلار' : 'واحد پول: تومان',
      child: Container(
        height: 28,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          color: AppTheme.card.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.border.withValues(alpha: 0.8)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _chip(
              label: 'تومان',
              active: !isUsd,
              onTap: () => onChanged(false),
              key: const ValueKey('currency-toggle-toman'),
            ),
            _chip(
              label: 'دلار',
              active: isUsd,
              onTap: () => onChanged(true),
              key: const ValueKey('currency-toggle-usd'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool active,
    required VoidCallback onTap,
    required Key key,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        decoration: BoxDecoration(
          color: active ? AppTheme.positive.withValues(alpha: 0.25) : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: active
              ? Border.all(color: AppTheme.positive.withValues(alpha: 0.7), width: 1)
              : Border.all(color: Colors.transparent, width: 1),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? AppTheme.positive : AppTheme.muted,
            fontSize: 11,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
