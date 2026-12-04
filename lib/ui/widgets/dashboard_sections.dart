import 'package:flutter/material.dart';
import 'package:invest/data/biz_store.dart';
import 'package:invest/domain/models/asset.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/services/gold_calc.dart';
import 'package:invest/domain/services/index_analytics.dart';
import 'package:invest/domain/services/holding_metrics.dart';
import 'package:invest/domain/services/pwo_ledger.dart';
import 'package:invest/domain/services/trade_service.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:invest/ui/layout/home_tabs.dart';
import 'package:invest/ui/pages/biz_page.dart';
import 'package:invest/ui/pages/checks_page.dart';
import 'package:invest/ui/pages/commodity_index_page.dart';
import 'package:invest/ui/pages/gold_fund_page.dart';
import 'package:invest/ui/pages/monthly_performance_page.dart';
import 'package:invest/ui/pages/price_alerts_page.dart';
import 'package:invest/ui/pages/pwo_page.dart';
import 'package:invest/ui/pages/quote_detail_page.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:invest/ui/widgets/dashboard_compact.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';
import 'package:invest/ui/widgets/gold_calc_sheet.dart';
import 'package:shamsi_date/shamsi_date.dart';

/// One holding line on the dashboard (a gold class, or one other asset).
class DashRowData {
  DashRowData({required this.name, required this.kind});

  final String name;
  final AssetKind kind;
  double quantity = 0;
  double value = 0;
}

typedef DashHolding = ({Asset asset, HoldingMetrics metrics});

bool _goldClass(Asset a) =>
    TradeService.isCoinAsset(a.name, a.symbol, a.notes) ||
    TradeService.isGoldAsset(a.name, a.symbol, a.notes);

/// Gold and minted coins, one row per class (coin mint, or one bullion asset).
List<DashRowData> goldClassRows(List<DashHolding> holdings) {
  final map = <String, DashRowData>{};
  for (final h in holdings) {
    final a = h.asset;
    if (!_goldClass(a)) continue;
    final coin = TradeService.coinTypeOf(a.name, a.symbol, a.notes);
    final key = coin != null ? 'coin:${coin.id}' : 'gold:${a.id ?? a.name}';
    final row = map.putIfAbsent(
      key,
      () => DashRowData(
        name: coin != null ? coin.holdingName : a.name,
        kind: coin != null ? AssetKind.coin : AssetKind.gold,
      ),
    );
    row.quantity += h.metrics.quantity;
    row.value += h.metrics.marketValue;
  }
  final list = map.values.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return list;
}

/// Everything that is not gold or a minted coin. Currency lives here too.
List<DashRowData> otherAssetRows(List<DashHolding> holdings) {
  final out = <DashRowData>[];
  for (final h in holdings) {
    final a = h.asset;
    if (_goldClass(a)) continue;
    final kind = detectAssetKind(name: a.name, symbol: a.symbol, notes: a.notes);
    out.add(DashRowData(name: a.name, kind: kind)
      ..quantity = h.metrics.quantity
      ..value = h.metrics.marketValue);
  }
  out.sort((a, b) => b.value.compareTo(a.value));
  return out;
}

const dashBazaarRateOrder = <String>[
  'usd',
  'usdt',
  'coin',
  'gold',
  'coin_bahar',
  'coin_nim',
  'coin_rob',
  'coin_gerami',
  'eur',
  'gbp',
  'aed',
  'try',
  'ounce',
  'xau',
  'gold_ounce',
];

/// Crypto quotes stay on the full index page, not on the dashboard tiles.
bool dashRateIsCrypto(String id) =>
    id == 'btc' || id == 'eth' || id.startsWith('wallex_');

/// Live bazaar rates for «شاخص بازار», each instrument once.
List<CommodityQuote> dashboardLiveRates(Iterable<CommodityQuote> quotes) {
  final live = <CommodityQuote>[
    for (final q in quotes)
      if (!dashRateIsCrypto(q.id) && (q.price ?? 0) > 0) q,
  ];
  int rank(String id) {
    final i = dashBazaarRateOrder.indexOf(id);
    if (i >= 0) return i;
    if (id.startsWith('coin_')) return 4;
    return 40;
  }

  live.sort((a, b) {
    final c = rank(a.id).compareTo(rank(b.id));
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return live;
}

/// Share of [nav]. Null when the portfolio total is empty.
double? dashWeight(double value, double nav) =>
    nav.abs() < 1e-9 ? null : value / nav * 100;

String dashShareLabel(double pct) {
  final decimals =
      pct >= 10 || (pct - pct.roundToDouble()).abs() < 0.05 ? 0 : 1;
  return fa('${formatNumber(pct, decimals: decimals)}٪');
}

String dashUnits(double qty, AssetKind kind) {
  final whole = (qty - qty.roundToDouble()).abs() < 1e-9;
  final decimals = whole ? 0 : (qty.abs() < 10 ? 2 : 1);
  final n = formatNumber(qty, decimals: decimals);
  final u = kind.unitLabel;
  return fa(u.isEmpty ? n : '$n $u');
}

String dashCount(num n) {
  final whole = (n - n.round()).abs() < 1e-9;
  return fa(formatNumber(n, decimals: whole ? 0 : 2));
}

/// Annual quota as a status, not a second money figure.
String dashQuotaStatus({
  required double annualCap,
  required double remainingAnnual,
}) {
  if (annualCap <= 1e-6) return 'سهمیه سالانه صفر است';
  if (remainingAnnual > 1e-6) return 'سهمیه سالانه باقی‌مانده دارد';
  return 'سهمیه سالانه تمام شده';
}

/// The Jalali month on the phone, against the monthly PWO target.
class PwoPersonAmount {
  const PwoPersonAmount(this.name, this.amount);
  final String name;
  final double amount;
}

class PwoMonthView {
  const PwoMonthView({
    required this.year,
    required this.month,
    required this.total,
    required this.target,
    this.people = const [],
    this.monthsWithData = 0,
    this.monthsWithin = 0,
  });

  final int year;
  final int month;
  final double total;
  final double target;
  final List<PwoPersonAmount> people;
  final int monthsWithData;
  final int monthsWithin;

  double get ratio => target <= 0 ? 0 : total / target;
  bool get within => target <= 0 || total <= target;
  bool get hasFigure => target > 0 || total > 0;

  String get label =>
      pwoMonthLabel(PwoMonth(year: year, month: month));
}

PwoMonthView pwoDisplayedMonth(PwoLedger ledger, DateTime now) {
  final j = Jalali.fromDateTime(now);
  final row = ledger.months[pwoMonthKey(j.year, j.month)];
  final people = <PwoPersonAmount>[
    for (final p in ledger.people)
      if (p.active || (row?.of(p.id) ?? 0) > 0)
        PwoPersonAmount(p.name, row?.of(p.id) ?? 0),
  ];
  final months = [
    for (final m in ledger.months.values)
      if (m.total > 0) m,
  ];
  final within = ledger.target <= 0
      ? 0
      : months.where((m) => m.total <= ledger.target).length;
  return PwoMonthView(
    year: j.year,
    month: j.month,
    total: row?.total ?? 0,
    target: ledger.target,
    people: people,
    monthsWithData: months.length,
    monthsWithin: within,
  );
}

String pwoMonthLabel(PwoMonth m) =>
    fa('${pwoMonthNames[(m.month - 1).clamp(0, 11)]} ${m.year}');

class DashPanel extends StatelessWidget {
  const DashPanel({
    super.key,
    required this.id,
    required this.title,
    required this.child,
    this.onTap,
  });

  final String id;
  final String title;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CompactCard(
      key: ValueKey('cd-sec-$id'),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.text,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class DashTextLink extends StatelessWidget {
  const DashTextLink({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: AppTheme.positive,
        minimumSize: const Size(double.infinity, 48),
        alignment: AlignmentDirectional.centerStart,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Row(
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
          ),
          const Icon(Icons.chevron_left_rounded, size: 18),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.value,
    this.valueKey,
    this.color = AppTheme.title,
  });

  final String label;
  final String value;
  final Key? valueKey;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      decoration: BoxDecoration(
        color: AppTheme.bg.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mutedStyle(11),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              value,
              key: valueKey,
              maxLines: 1,
              style: TextStyle(
                color: color,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.valueKey, this.color = AppTheme.title});

  final String label;
  final String value;
  final Key? valueKey;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mutedStyle(12),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              key: valueKey,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: children[i]),
        ],
      ],
    );
  }
}

/// «صندوق طلا» opens the fund. The calculator is its own target and does
/// not repeat the fund-cash figure (that sits in the three stats).
class GoldFundEntryRow extends StatelessWidget {
  const GoldFundEntryRow({super.key, required this.onTap, this.onCalc});

  final VoidCallback onTap;
  final VoidCallback? onCalc;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Material(
            color: kGold.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: kGold.withValues(alpha: 0.5)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.account_balance_wallet_outlined, color: kGold, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'صندوق طلا و ماشین‌حساب',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: kGold,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_left, color: kGold, size: 20),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          key: const ValueKey('dash-gold-calc'),
          tooltip: 'ماشین‌حساب طلا',
          onPressed: onCalc ??
              () => showGoldCalcSheet(
                    context,
                    side: GoldSide.buy,
                    calcOnly: true,
                  ),
          icon: const Icon(Icons.calculate_outlined, color: kGold),
          style: IconButton.styleFrom(
            foregroundColor: kGold,
            backgroundColor: kGold.withValues(alpha: 0.12),
            minimumSize: const Size(48, 48),
            side: BorderSide(color: kGold.withValues(alpha: 0.5)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }
}

class DashIndexSection extends StatelessWidget {
  const DashIndexSection({super.key, required this.rates});

  final List<CommodityQuote> rates;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'index',
      title: 'شاخص بازار',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rates.isNotEmpty) _grid(context),
          if (_anchorCaption(rates) case final caption?)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                fa(caption),
                key: const ValueKey('cd-anchor-caption'),
                style: const TextStyle(color: AppTheme.muted, fontSize: 11, height: 1.4),
              ),
            ),
          DashTextLink(
            key: const ValueKey('cd-index-open'),
            label: 'شاخص کامل',
            onTap: () => openCommodityIndexPage(context),
          ),
        ],
      ),
    );
  }

  String? _anchorCaption(List<CommodityQuote> quotes) {
    final caption = indexAnchors(quotes).caption;
    if (caption == null || caption.trim().isEmpty) return null;
    return caption;
  }

  Widget _grid(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < rates.length; i += 2) {
      final right = rates[i];
      final left = i + 1 < rates.length ? rates[i + 1] : null;
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _tile(context, right)),
            const SizedBox(width: 8),
            Expanded(
              child: left == null ? const SizedBox(height: 72) : _tile(context, left),
            ),
          ],
        ),
      );
      rows.add(const SizedBox(height: 8));
    }
    return Column(children: rows);
  }

  Widget _tile(BuildContext context, CommodityQuote q) {
    final ch = q.change24h;
    final tone = ch == null ? AppTheme.muted : toneOf(ch);
    final price = fa(q.formatPrice(compact: true));
    final change = ch == null ? '—' : fa(formatPct(ch.abs()).replaceAll('+', ''));
    return Semantics(
      button: true,
      label: '${q.name}، $price، $change',
      excludeSemantics: true,
      child: Material(
        color: AppTheme.bg.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('cd-index-${q.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => openQuoteDetail(context, q),
          child: Container(
            constraints: const BoxConstraints(minHeight: 72),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  q.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mutedStyle(12),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    price,
                    maxLines: 1,
                    style: const TextStyle(
                      color: AppTheme.title,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Row(
                  children: [
                    if (ch != null && ch != 0) TrendArrow(ch, size: 18),
                    Flexible(
                      child: Text(
                        change,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tone,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DashPnlSection extends StatelessWidget {
  const DashPnlSection({
    super.key,
    required this.realized,
    required this.yearRealized,
    required this.yearLabel,
    this.yearGrowth,
    this.yearGrowthPct,
    this.priorYearKey,
  });

  final double realized;
  final double yearRealized;
  final String yearLabel;

  /// NAV change versus the saved prior year-end, when that figure exists.
  final double? yearGrowth;
  final double? yearGrowthPct;
  final String? priorYearKey;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'pnl',
      title: 'سود و زیان',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StatRow(
            children: [
              _Stat(
                label: 'تحقق‌یافته',
                value: signedToman(realized),
                valueKey: const ValueKey('dash-pnl-realized'),
                color: toneOf(realized),
              ),
              _Stat(
                label: yearLabel,
                value: signedToman(yearRealized),
                valueKey: const ValueKey('dash-pnl-year'),
                color: toneOf(yearRealized),
              ),
            ],
          ),
          if (yearGrowth != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _Line(
                priorYearKey == null || priorYearKey!.isEmpty
                    ? 'رشد سال'
                    : fa('رشد نسبت به پایان $priorYearKey'),
                yearGrowthPct == null
                    ? signedToman(yearGrowth!)
                    : '${signedToman(yearGrowth!)} · ${signedPct(yearGrowthPct!)}',
                valueKey: const ValueKey('dash-pnl-growth'),
                color: toneOf(yearGrowth!),
              ),
            ),
          DashTextLink(
            key: const ValueKey('cd-pnl-monthly'),
            label: 'عملکرد ماهانه',
            onTap: () => openMonthlyPerformancePage(
              context,
              store: BizStore.instance,
            ),
          ),
        ],
      ),
    );
  }
}

class DashGoldSection extends StatelessWidget {
  const DashGoldSection({
    super.key,
    required this.grams,
    required this.coins,
    required this.fundCash,
    required this.rows,
    required this.nav,
    required this.onOpenHolding,
  });

  final double grams;
  final double coins;
  final double fundCash;
  final List<DashRowData> rows;
  final double nav;
  final VoidCallback onOpenHolding;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'gold',
      title: 'نیازمند توجه طلا و سکه',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GoldFundEntryRow(
            key: const ValueKey('dash-gold-fund'),
            onTap: () => openGoldFundPage(context),
          ),
          const SizedBox(height: 10),
          _StatRow(
            children: [
              _Stat(
                label: 'نقد صندوق',
                value: fa(formatCompactToman(fundCash)),
                valueKey: const ValueKey('dash-gold-cash'),
              ),
              _Stat(
                label: 'تعداد سکه',
                value: dashCount(coins),
                valueKey: const ValueKey('dash-gold-coins'),
              ),
              _Stat(
                label: 'گرم طلا',
                value: fa(formatGrams(grams)),
                valueKey: const ValueKey('dash-gold-grams'),
              ),
            ],
          ),
          for (final row in rows)
            DashHoldingLine(
              row: row,
              nav: nav,
              showUnits: false,
              onTap: onOpenHolding,
            ),
        ],
      ),
    );
  }
}

class DashOtherSection extends StatelessWidget {
  const DashOtherSection({
    super.key,
    required this.rows,
    required this.nav,
    required this.onOpen,
  });

  final List<DashRowData> rows;
  final double nav;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'other',
      title: 'سایر دارایی‌ها',
      child: Column(
        children: [
          for (final row in rows)
            DashHoldingLine(
              row: row,
              nav: nav,
              showUnits: true,
              onTap: onOpen,
            ),
        ],
      ),
    );
  }
}

class DashHoldingLine extends StatelessWidget {
  const DashHoldingLine({
    super.key,
    required this.row,
    required this.nav,
    required this.showUnits,
    this.onTap,
  });

  final DashRowData row;
  final double nav;
  final bool showUnits;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final units = showUnits ? dashUnits(row.quantity, row.kind) : null;
    final value = fa(formatCompactToman(row.value));
    final share = dashWeight(row.value, nav);
    final shareText = share == null ? null : dashShareLabel(share);
    final label = [
      row.name,
      if (units != null) units,
      value,
      if (shareText != null) shareText,
    ].join('، ');
    return Semantics(
      button: onTap != null,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    row.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (units != null) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      units,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: mutedStyle(12),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: AppTheme.title,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (shareText != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    shareText,
                    style: const TextStyle(
                      color: AppTheme.text,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DashChequesSection extends StatelessWidget {
  const DashChequesSection({
    super.key,
    required this.overdue,
    required this.thisWeek,
    required this.net,
  });

  final int overdue;
  final int thisWeek;
  final double net;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'cheques',
      title: 'چک‌ها',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StatRow(
            children: [
              _Stat(
                label: 'سررسید گذشته',
                value: fa('$overdue چک'),
                valueKey: const ValueKey('dash-cheque-overdue'),
                color: overdue > 0 ? AppTheme.negative : AppTheme.title,
              ),
              _Stat(
                label: 'این هفته',
                value: fa('$thisWeek چک'),
                valueKey: const ValueKey('dash-cheque-week'),
                color: thisWeek > 0 ? kAmber : AppTheme.title,
              ),
              _Stat(
                label: 'اثر روی سبد',
                value: signedToman(net),
                valueKey: const ValueKey('dash-cheque-net'),
                color: toneOf(net),
              ),
            ],
          ),
          DashTextLink(
            key: const ValueKey('cd-cheques-open'),
            label: 'مدیریت تراکنش‌ها',
            onTap: () => openChecksPage(context),
          ),
        ],
      ),
    );
  }
}

/// Fired price threshold. Hidden by the caller when nothing has hit.
class DashPriceAlertSection extends StatelessWidget {
  const DashPriceAlertSection({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'price-alerts',
      title: 'هشدار قیمت',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PriceAlertsPage()),
      ),
      child: Text(
        fa('$count هشدار به آستانه رسیده'),
        key: const ValueKey('dash-price-alert-count'),
        style: const TextStyle(
          color: Color(0xFF5AC8FA),
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class DashWithdrawSection extends StatelessWidget {
  const DashWithdrawSection({
    super.key,
    required this.available,
    required this.quotaStatus,
  });

  final double available;
  final String quotaStatus;

  @override
  Widget build(BuildContext context) {
    return DashPanel(
      id: 'withdraw',
      title: 'برداشت',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Line(
            'قابل برداشت',
            fa(formatCompactToman(available)),
            valueKey: const ValueKey('dash-withdrawable'),
            color: available > 0 ? AppTheme.positive : AppTheme.title,
          ),
          _Line(
            'سهمیه سالانه',
            quotaStatus,
            valueKey: const ValueKey('dash-quota-status'),
            color: quotaStatus.contains('باقی')
                ? AppTheme.positive
                : quotaStatus.contains('تمام')
                    ? AppTheme.negative
                    : AppTheme.muted,
          ),
          DashTextLink(
            key: const ValueKey('cd-withdraw-open'),
            label: 'جزئیات برداشت',
            onTap: () => openHomeTab(context, HomeTabs.withdrawals),
          ),
        ],
      ),
    );
  }
}

class DashPwoSection extends StatelessWidget {
  const DashPwoSection({super.key, required this.view});

  final PwoMonthView view;

  @override
  Widget build(BuildContext context) {
    final within = view.within;
    final tone = view.target <= 0
        ? AppTheme.muted
        : (within ? AppTheme.positive : AppTheme.negative);
    final pct = view.target <= 0 ? 0 : (view.ratio * 100).round();
    return DashPanel(
      id: 'pwo',
      title: 'PWO',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(view.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: mutedStyle(12)),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  view.target > 0
                      ? fa('${formatCompactToman(view.total)} از ${formatCompactToman(view.target)}')
                      : fa(formatCompactToman(view.total)),
                  key: const ValueKey('dash-pwo-total'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppTheme.title,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (view.target > 0)
                Icon(
                  within ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  key: const ValueKey('dash-pwo-check'),
                  size: 18,
                  color: tone,
                ),
            ],
          ),
          if (view.target > 0) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                key: const ValueKey('cd-pwo-bar'),
                value: view.ratio.clamp(0.0, 1.0),
                minHeight: 10,
                color: tone,
                backgroundColor: AppTheme.border,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              fa('$pct٪ هدف · ${within ? 'در محدوده' : 'بالای هدف'}'),
              key: const ValueKey('dash-pwo-range'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: tone, fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
          ],
          for (final p in view.people)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 22, maxWidth: 72),
                  child: Text(p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppTheme.title, fontWeight: FontWeight.w800, fontSize: 12)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DashBar(
                    view.target > 0 ? p.amount / view.target : 0,
                    color: AppTheme.positive.withValues(alpha: 0.75),
                    height: 6,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(fa(formatCompactToman(p.amount)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: mutedStyle(11.5, FontWeight.w700)),
                ),
              ]),
            ),
          if (view.monthsWithData > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                fa('ماه‌های در محدودهٔ هدف ${view.monthsWithin} از ${view.monthsWithData}'),
                key: const ValueKey('dash-pwo-met'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mutedStyle(12),
              ),
            ),
          DashTextLink(
            key: const ValueKey('cd-pwo-open'),
            label: 'جدول ماهانه',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const PwoPage()),
            ),
          ),
        ],
      ),
    );
  }
}

class DashPropertySection extends StatelessWidget {
  const DashPropertySection({super.key, this.store, this.onOpen});

  final BizStore? store;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? BizStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final s = store.snap;
        if (!store.loaded || s.raw.isEmpty) return const SizedBox.shrink();
        if (!s.trades.any((t) => t.sold)) return const SizedBox.shrink();
        final profit = s.totalProfit;
        final year = s.year;
        return DashPanel(
          id: 'property',
          title: 'ملک',
          onTap: () => _openBiz(context, store),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'سود فروش امسال',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    if (year != null)
                      Text(
                        fa('$year'),
                        maxLines: 1,
                        style: mutedStyle(11),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  signedToman(profit),
                  key: const ValueKey('biz-dash-profit'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    color: toneOf(profit),
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _openBiz(BuildContext context, BizStore store) {
    final go = onOpen;
    if (go != null) {
      go();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => BizPage(store: store)),
    );
  }
}

bool dashLedgerHasData(BizSnapshot s) {
  if (bizMismatchMonths(s) > 0) return true;
  if ((s.monthTotals['net'] ?? 0).abs() >= 0.5) return true;
  for (final m in s.months) {
    if (!m.isEmpty ||
        m.income.abs() >= 0.5 ||
        m.staff.abs() >= 0.5 ||
        m.ads.abs() >= 0.5 ||
        m.net.abs() >= 0.5) {
      return true;
    }
  }
  return false;
}

class DashLedgerSection extends StatelessWidget {
  const DashLedgerSection({super.key, this.store, this.onOpen, this.onAlert});

  final BizStore? store;
  final VoidCallback? onOpen;
  final VoidCallback? onAlert;

  @override
  Widget build(BuildContext context) {
    final store = this.store ?? BizStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final s = store.snap;
        if (!store.loaded || s.raw.isEmpty || !dashLedgerHasData(s)) {
          return const SizedBox.shrink();
        }
        final net = s.monthTotals['net'] ?? 0;
        final mism = bizMismatchMonths(s);
        return DashPanel(
          id: 'ledger',
          title: 'دفتر',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (mism > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: AppTheme.negative.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      onTap: () => _alert(context),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline_rounded, color: AppTheme.negative, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    fa('$mism ماه درآمد تکراری'),
                                    key: const ValueKey('biz-dash-mismatch'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppTheme.negative,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const Text(
                                    'دفتر نیاز به اصلاح دارد',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: AppTheme.muted, fontSize: 11, fontWeight: FontWeight.w600),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'خالص دفتر امسال',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppTheme.muted, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      signedToman(net),
                      key: const ValueKey('biz-dash-net'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        color: toneOf(net),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              DashTextLink(
                key: const ValueKey('cd-ledger-open'),
                label: 'خلاصه دفتر امسال',
                onTap: () => _open(context, store),
              ),
            ],
          ),
        );
      },
    );
  }

  void _open(BuildContext context, BizStore store) {
    final go = onOpen;
    if (go != null) {
      go();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => BizPage(store: store)),
    );
  }

  void _alert(BuildContext context) {
    final go = onAlert;
    if (go != null) {
      go();
      return;
    }
    openHomeTab(context, HomeTabs.performance);
  }
}
