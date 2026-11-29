import 'package:invest/domain/services/gold_quote_parser.dart';
import 'package:invest/ui/gold/gold_format.dart';

/// How long a stored quote may sit before the widget dims its price.
const widgetStaleAfter = Duration(hours: 1);

/// Iran has not observed daylight saving since 2022, so Tehran is a fixed
/// offset. Used only to bucket redundant widget writes.
const tehranOffset = Duration(hours: 3, minutes: 30);

const widgetDash = '—';

/// Keys shared with the Android RemoteViews binders.
abstract final class WidgetStore {
  static const goldPrice = 'gold_price';
  static const goldStale = 'gold_stale';
  static const usdtPrice = 'usdt_price';
  static const usdtStale = 'usdt_stale';

  static const memGold = 'mem_gold';
  static const memGoldAt = 'mem_gold_at';
  static const memUsdt = 'mem_usdt';
  static const memUsdtAt = 'mem_usdt_at';

  static const memoryKeys = <String>[
    memGold,
    memGoldAt,
    memUsdt,
    memUsdtAt,
  ];
}

/// Last good quote. A stale flag only dims the number; it does not replace it.
class WidgetMemory {
  const WidgetMemory({
    this.gold,
    this.goldAt,
    this.usdt,
    this.usdtAt,
  });

  final double? gold;
  final DateTime? goldAt;
  final double? usdt;
  final DateTime? usdtAt;

  static const empty = WidgetMemory();
}

/// What the home-screen widget paints: a price, or a dash, and whether to dim it.
class WidgetFace {
  const WidgetFace({
    required this.goldPrice,
    required this.goldStale,
    required this.usdtPrice,
    required this.usdtStale,
  });

  final String goldPrice;
  final bool goldStale;
  final String usdtPrice;
  final bool usdtStale;
}

class WidgetSnapshot {
  const WidgetSnapshot({required this.memory, required this.face});

  final WidgetMemory memory;
  final WidgetFace face;
}

/// Tehran wall clock for an absolute instant, encoded as a UTC [DateTime]
/// whose calendar fields are the Tehran date and time.
DateTime tehranWall(DateTime instant) => instant.toUtc().add(tehranOffset);

/// Finite price of at least 1 toman. Zero, NaN, infinity and negatives are absent.
double? usablePrice(double? v) {
  if (v == null || !v.isFinite || v < 1) return null;
  return v;
}

/// Bazaar 18k quotes below the app's understated floor are not shown.
double? acceptWidgetGold(double? price) {
  final v = usablePrice(price);
  if (v == null || GoldQuoteParser.isUnderstated18kToman(v)) return null;
  return v;
}

double? acceptWidgetUsdt(double? price) => usablePrice(price);

/// Same inputs in the same Tehran minute produce the same widget text, so the
/// app can skip a redundant binder update while quotes tick every few seconds.
String widgetPublishFingerprint({
  required double? gold,
  required double? usdt,
  required DateTime? observedAt,
  required DateTime now,
}) {
  String minute(DateTime? t) {
    if (t == null) return '';
    final w = tehranWall(t);
    return '${w.year}-${w.month}-${w.day}-${w.hour}-${w.minute}';
  }

  String n(double? v) {
    final p = usablePrice(v);
    return p == null ? '' : p.round().toString();
  }

  return '${n(gold)}|${n(usdt)}|${minute(observedAt)}|${minute(now)}';
}

/// Fold one fetch into [previous].
///
/// A null [gold] or [usdt] keeps that symbol's last good price and timestamp.
/// [observedAt] null means the number has no known age (settings cache): it
/// fills an empty slot and is shown dimmed, and it does not replace a
/// timestamped quote. An older [observedAt] than the one already stored is ignored.
WidgetSnapshot reduceWidget({
  required WidgetMemory previous,
  required DateTime now,
  double? gold,
  double? usdt,
  DateTime? observedAt,
}) {
  final nextGold = _foldSide(
    _Side(price: previous.gold, at: previous.goldAt),
    incoming: gold,
    observedAt: observedAt,
  );
  final nextUsdt = _foldSide(
    _Side(price: previous.usdt, at: previous.usdtAt),
    incoming: usdt,
    observedAt: observedAt,
  );
  final memory = WidgetMemory(
    gold: nextGold.price,
    goldAt: nextGold.at,
    usdt: nextUsdt.price,
    usdtAt: nextUsdt.at,
  );
  return WidgetSnapshot(memory: memory, face: renderWidget(memory, now));
}

WidgetFace renderWidget(WidgetMemory memory, DateTime now) {
  final gold = _paint(memory.gold, memory.goldAt, now);
  final usdt = _paint(memory.usdt, memory.usdtAt, now);
  return WidgetFace(
    goldPrice: gold.price,
    goldStale: gold.stale,
    usdtPrice: usdt.price,
    usdtStale: usdt.stale,
  );
}

Map<String, String> encodeWidget(WidgetSnapshot snapshot) {
  final m = snapshot.memory;
  final f = snapshot.face;
  return {
    WidgetStore.goldPrice: f.goldPrice,
    WidgetStore.goldStale: f.goldStale ? '1' : '0',
    WidgetStore.usdtPrice: f.usdtPrice,
    WidgetStore.usdtStale: f.usdtStale ? '1' : '0',
    WidgetStore.memGold: _storePrice(m.gold),
    WidgetStore.memGoldAt: _storeInstant(m.goldAt),
    WidgetStore.memUsdt: _storePrice(m.usdt),
    WidgetStore.memUsdtAt: _storeInstant(m.usdtAt),
  };
}

WidgetMemory decodeWidgetMemory(Map<String, String?> raw) {
  return WidgetMemory(
    gold: _parseStoredPrice(raw[WidgetStore.memGold]),
    goldAt: _parseInstant(raw[WidgetStore.memGoldAt]),
    usdt: _parseStoredPrice(raw[WidgetStore.memUsdt]),
    usdtAt: _parseInstant(raw[WidgetStore.memUsdtAt]),
  );
}

class _Side {
  const _Side({this.price, this.at});

  final double? price;
  final DateTime? at;
}

_Side _foldSide(
  _Side prev, {
  required double? incoming,
  required DateTime? observedAt,
}) {
  final price = usablePrice(incoming);
  if (price == null) return prev;
  if (observedAt == null) {
    if (prev.at != null) return prev;
    return _Side(price: price);
  }
  final at = observedAt.toUtc();
  if (prev.at != null && !at.isAfter(prev.at!)) {
    if (at.isBefore(prev.at!)) return prev;
    if (prev.price?.round() == price.round()) return prev;
    return _Side(price: price, at: prev.at);
  }
  return _Side(price: price, at: at);
}

class _Painted {
  const _Painted({required this.price, required this.stale});

  final String price;
  final bool stale;
}

_Painted _paint(double? price, DateTime? at, DateTime now) {
  final value = usablePrice(price);
  if (value == null) return const _Painted(price: widgetDash, stale: false);
  return _Painted(price: gToman(value), stale: _isStale(at, now));
}

bool _isStale(DateTime? at, DateTime now) {
  if (at == null) return true;
  final age = now.difference(at);
  if (age.isNegative) return false;
  return age >= widgetStaleAfter;
}

String _storePrice(double? v) {
  final p = usablePrice(v);
  if (p == null) return '';
  return p.round().toString();
}

String _storeInstant(DateTime? v) =>
    v == null ? '' : v.toUtc().toIso8601String();

double? _parseStoredPrice(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  if (t.isEmpty) return null;
  return usablePrice(double.tryParse(t));
}

DateTime? _parseInstant(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw.trim())?.toUtc();
}
