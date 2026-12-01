import 'dart:math' as math;

import 'package:invest/domain/models/trade.dart';
import 'package:invest/domain/utils/money.dart';

const _eps = 1e-6;

/// One lot closed by a coin sale.
class CoinSellTake {
  const CoinSellTake({required this.lot, required this.quantity});

  final Trade lot;
  final double quantity;

  bool get closesWholeLot => (lot.quantity - quantity).abs() <= _eps;
}

/// FIFO plan for selling [count] whole coins.
class CoinSellPlan {
  const CoinSellPlan({required this.takes, this.error});

  final List<CoinSellTake> takes;
  final String? error;

  bool get canRecord => error == null && takes.isNotEmpty;
}

/// Positive whole number of coins, or null.
int? parseCoinCount(String? raw) {
  final n = parseFlexibleNumber(raw);
  if (n == null || !n.isFinite) return null;
  if ((n - n.roundToDouble()).abs() > 1e-9) return null;
  final i = n.round();
  if (i <= 0 || i > 100000) return null;
  final text = (raw ?? '').replaceAll(',', '').replaceAll('٬', '').replaceAll(' ', '');
  if (text.contains('.') || text.contains('/') || text.contains('٫')) return null;
  return i;
}

String? validateCoinBuy({required int count, required double price}) {
  if (count <= 0) return 'تعداد باید عدد درست و بزرگ‌تر از صفر باشد.';
  if (!price.isFinite || price <= 0) return 'قیمت هر سکه باید بزرگ‌تر از صفر باشد.';
  return null;
}

/// Toman still needed after fund cash. Zero when the buy fits.
double coinBuyShortfall({
  required int count,
  required double price,
  required double cash,
}) {
  if (count <= 0 || !price.isFinite || price <= 0) return 0;
  final gap = count * price - cash;
  return gap > 0.5 ? gap : 0;
}

/// Oldest lot first. Refuses a sale larger than the open pieces.
CoinSellPlan planCoinSell({
  required List<Trade> openLots,
  required int count,
  required double pricePerCoin,
  String? sellDay,
}) {
  if (count <= 0) {
    return const CoinSellPlan(
      takes: [],
      error: 'تعداد باید عدد درست و بزرگ‌تر از صفر باشد.',
    );
  }
  if (!pricePerCoin.isFinite || pricePerCoin <= 0) {
    return const CoinSellPlan(
      takes: [],
      error: 'قیمت هر سکه باید بزرگ‌تر از صفر باشد.',
    );
  }
  final lots = [
    for (final t in openLots)
      if (t.id != null && t.quantity > _eps) t,
  ]..sort((a, b) {
      final c = a.buyDate.compareTo(b.buyDate);
      if (c != 0) return c;
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });
  final held = lots.fold<double>(0, (s, t) => s + t.quantity);
  if (count > held + _eps) {
    return const CoinSellPlan(takes: [], error: 'بیشتر از موجودی سکه است.');
  }
  var left = count.toDouble();
  final takes = <CoinSellTake>[];
  for (final lot in lots) {
    if (left <= _eps) break;
    final q = math.min(lot.quantity, left);
    takes.add(CoinSellTake(lot: lot, quantity: q));
    left -= q;
  }
  if (left > _eps || takes.isEmpty) {
    return const CoinSellPlan(takes: [], error: 'بیشتر از موجودی سکه است.');
  }
  if (sellDay != null && sellDay.length >= 10) {
    final day = sellDay.substring(0, 10);
    for (final t in takes) {
      final d = t.lot.buyDate.length >= 10 ? t.lot.buyDate.substring(0, 10) : t.lot.buyDate;
      if (d.isNotEmpty && d.compareTo(day) > 0) {
        return CoinSellPlan(
          takes: const [],
          error: 'تاریخ فروش نمی‌تواند قبل از تاریخ خرید لات ($d) باشد.',
        );
      }
    }
  }
  return CoinSellPlan(takes: takes);
}
