import 'package:invest/domain/services/gold_quote_parser.dart';
import 'package:invest/ui/gold/gold_format.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';

/// How long a stored quote may sit before the widget marks it stale.
const widgetStaleAfter = Duration(hours: 1);

/// Iran has not observed daylight saving since 2022, so Tehran is a fixed
/// offset. [DateTime] on the device may be any zone; wall-clock labels use this.
const tehranOffset = Duration(hours: 3, minutes: 30);

const widgetDash = '—';
const widgetDirUp = 'up';
const widgetDirDown = 'down';
const widgetDirFlat = 'flat';
const widgetDirNone = 'none';

/// Keys shared with the Android RemoteViews binders.
abstract final class WidgetStore {
  static const goldPrice = 'gold_price';
  static const goldChange = 'gold_change';
  static const goldDir = 'gold_dir';
  static const goldStale = 'gold_stale';
  static const goldUpdated = 'gold_updated';
  static const usdtPrice = 'usdt_price';
  static const usdtChange = 'usdt_change';
  static const usdtDir = 'usdt_dir';
  static const updatedLabel = 'updated_label';
  static const listStale = 'list_stale';

  static const memGold = 'mem_gold';
  static const memGoldAt = 'mem_gold_at';
  static const memGoldBase = 'mem_gold_base';
  static const memGoldBaseDay = 'mem_gold_base_day';
  static const memGoldChg = 'mem_gold_chg';
  static const memUsdt = 'mem_usdt';
  static const memUsdtAt = 'mem_usdt_at';
  static const memUsdtBase = 'mem_usdt_base';
  static const memUsdtBaseDay = 'mem_usdt_base_day';
  static const memUsdtChg = 'mem_usdt_chg';

  static const memoryKeys = <String>[
    memGold,
    memGoldAt,
    memGoldBase,
    memGoldBaseDay,
    memGoldChg,
    memUsdt,
    memUsdtAt,
    memUsdtBase,
    memUsdtBaseDay,
    memUsdtChg,
  ];
}

/// Last good quote plus the daily baseline used for the change arrow.
class WidgetMemory {
  const WidgetMemory({
    this.gold,
    this.goldAt,
    this.goldBase,
    this.goldBaseDay,
    this.goldHasChange = false,
    this.usdt,
    this.usdtAt,
    this.usdtBase,
    this.usdtBaseDay,
    this.usdtHasChange = false,
  });

  final double? gold;
  final DateTime? goldAt;
  final double? goldBase;
  final String? goldBaseDay;
  final bool goldHasChange;
  final double? usdt;
  final DateTime? usdtAt;
  final double? usdtBase;
  final String? usdtBaseDay;
  final bool usdtHasChange;

  static const empty = WidgetMemory();
}

/// Strings the home-screen widget paints. Never blank and never a zero price.
class WidgetFace {
  const WidgetFace({
    required this.goldPrice,
    required this.goldChange,
    required this.goldDir,
    required this.goldStale,
    required this.goldUpdated,
    required this.usdtPrice,
    required this.usdtChange,
    required this.usdtDir,
    required this.usdtStale,
    required this.updatedLabel,
    required this.listStale,
  });

  final String goldPrice;
  final String goldChange;
  final String goldDir;
  final bool goldStale;
  final String goldUpdated;
  final String usdtPrice;
  final String usdtChange;
  final String usdtDir;
  final bool usdtStale;
  final String updatedLabel;
  final bool listStale;
}

class WidgetSnapshot {
  const WidgetSnapshot({required this.memory, required this.face});

  final WidgetMemory memory;
  final WidgetFace face;
}

/// Tehran wall clock for an absolute instant, encoded as a UTC [DateTime]
/// whose calendar fields are the Tehran date and time.
DateTime tehranWall(DateTime instant) => instant.toUtc().add(tehranOffset);

String tehranDayKey(DateTime instant) {
  final t = tehranWall(instant);
  final y = t.year.toString().padLeft(4, '0');
  final m = t.month.toString().padLeft(2, '0');
  final d = t.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String tehranClockLabel(DateTime instant) {
  final t = tehranWall(instant);
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  return fa('$hh:$mm');
}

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
/// fills an empty slot and is shown as stale, and it does not replace a
/// timestamped quote. An older [observedAt] than the one already stored is ignored.
WidgetSnapshot reduceWidget({
  required WidgetMemory previous,
  required DateTime now,
  double? gold,
  double? usdt,
  DateTime? observedAt,
}) {
  final nextGold = _foldSide(
    _Side(
      price: previous.gold,
      at: previous.goldAt,
      base: previous.goldBase,
      baseDay: previous.goldBaseDay,
      hasChange: previous.goldHasChange,
    ),
    incoming: gold,
    observedAt: observedAt,
  );
  final nextUsdt = _foldSide(
    _Side(
      price: previous.usdt,
      at: previous.usdtAt,
      base: previous.usdtBase,
      baseDay: previous.usdtBaseDay,
      hasChange: previous.usdtHasChange,
    ),
    incoming: usdt,
    observedAt: observedAt,
  );
  final memory = WidgetMemory(
    gold: nextGold.price,
    goldAt: nextGold.at,
    goldBase: nextGold.base,
    goldBaseDay: nextGold.baseDay,
    goldHasChange: nextGold.hasChange,
    usdt: nextUsdt.price,
    usdtAt: nextUsdt.at,
    usdtBase: nextUsdt.base,
    usdtBaseDay: nextUsdt.baseDay,
    usdtHasChange: nextUsdt.hasChange,
  );
  return WidgetSnapshot(memory: memory, face: renderWidget(memory, now));
}

WidgetFace renderWidget(WidgetMemory memory, DateTime now) {
  final gold = _paintSide(
    price: memory.gold,
    at: memory.goldAt,
    base: memory.goldBase,
    hasChange: memory.goldHasChange,
    now: now,
  );
  final usdt = _paintSide(
    price: memory.usdt,
    at: memory.usdtAt,
    base: memory.usdtBase,
    hasChange: memory.usdtHasChange,
    now: now,
  );
  final listStale = gold.stale || usdt.stale;
  return WidgetFace(
    goldPrice: gold.price,
    goldChange: gold.change,
    goldDir: gold.dir,
    goldStale: gold.stale,
    goldUpdated: _goldUpdated(memory.goldAt, gold.stale, gold.hasPrice),
    usdtPrice: usdt.price,
    usdtChange: usdt.change,
    usdtDir: usdt.dir,
    usdtStale: usdt.stale,
    updatedLabel: _footer(memory.goldAt, memory.usdtAt, listStale),
    listStale: listStale,
  );
}

Map<String, String> encodeWidget(WidgetSnapshot snapshot) {
  final m = snapshot.memory;
  final f = snapshot.face;
  return {
    WidgetStore.goldPrice: f.goldPrice,
    WidgetStore.goldChange: f.goldChange,
    WidgetStore.goldDir: f.goldDir,
    WidgetStore.goldStale: f.goldStale ? '1' : '0',
    WidgetStore.goldUpdated: f.goldUpdated,
    WidgetStore.usdtPrice: f.usdtPrice,
    WidgetStore.usdtChange: f.usdtChange,
    WidgetStore.usdtDir: f.usdtDir,
    WidgetStore.updatedLabel: f.updatedLabel,
    WidgetStore.listStale: f.listStale ? '1' : '0',
    WidgetStore.memGold: _storePrice(m.gold),
    WidgetStore.memGoldAt: _storeInstant(m.goldAt),
    WidgetStore.memGoldBase: _storePrice(m.goldBase),
    WidgetStore.memGoldBaseDay: m.goldBaseDay ?? '',
    WidgetStore.memGoldChg: m.goldHasChange ? '1' : '0',
    WidgetStore.memUsdt: _storePrice(m.usdt),
    WidgetStore.memUsdtAt: _storeInstant(m.usdtAt),
    WidgetStore.memUsdtBase: _storePrice(m.usdtBase),
    WidgetStore.memUsdtBaseDay: m.usdtBaseDay ?? '',
    WidgetStore.memUsdtChg: m.usdtHasChange ? '1' : '0',
  };
}

WidgetMemory decodeWidgetMemory(Map<String, String?> raw) {
  final goldDay = _parseDay(raw[WidgetStore.memGoldBaseDay]);
  final usdtDay = _parseDay(raw[WidgetStore.memUsdtBaseDay]);
  return WidgetMemory(
    gold: _parseStoredPrice(raw[WidgetStore.memGold]),
    goldAt: _parseInstant(raw[WidgetStore.memGoldAt]),
    goldBase: goldDay == null
        ? null
        : _parseStoredPrice(raw[WidgetStore.memGoldBase]),
    goldBaseDay: goldDay,
    goldHasChange: raw[WidgetStore.memGoldChg] == '1',
    usdt: _parseStoredPrice(raw[WidgetStore.memUsdt]),
    usdtAt: _parseInstant(raw[WidgetStore.memUsdtAt]),
    usdtBase: usdtDay == null
        ? null
        : _parseStoredPrice(raw[WidgetStore.memUsdtBase]),
    usdtBaseDay: usdtDay,
    usdtHasChange: raw[WidgetStore.memUsdtChg] == '1',
  );
}

class _Side {
  const _Side({
    this.price,
    this.at,
    this.base,
    this.baseDay,
    this.hasChange = false,
  });

  final double? price;
  final DateTime? at;
  final double? base;
  final String? baseDay;
  final bool hasChange;

  _Side withPrice(double price) => _Side(
        price: price,
        at: at,
        base: hasChange ? base : price,
        baseDay: baseDay,
        hasChange: hasChange,
      );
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
    return prev.withPrice(price);
  }
  final day = tehranDayKey(at);
  if (prev.baseDay == day && prev.base != null) {
    return _Side(
      price: price,
      at: at,
      base: prev.base,
      baseDay: day,
      hasChange: true,
    );
  }
  if (prev.price != null && prev.at != null && tehranDayKey(prev.at!) != day) {
    return _Side(
      price: price,
      at: at,
      base: prev.price,
      baseDay: day,
      hasChange: true,
    );
  }
  return _Side(price: price, at: at, base: price, baseDay: day);
}

class _Painted {
  const _Painted({
    required this.price,
    required this.change,
    required this.dir,
    required this.stale,
    required this.hasPrice,
  });

  final String price;
  final String change;
  final String dir;
  final bool stale;
  final bool hasPrice;
}

_Painted _paintSide({
  required double? price,
  required DateTime? at,
  required double? base,
  required bool hasChange,
  required DateTime now,
}) {
  final value = usablePrice(price);
  if (value == null) {
    return const _Painted(
      price: widgetDash,
      change: widgetDash,
      dir: widgetDirNone,
      stale: false,
      hasPrice: false,
    );
  }
  final stale = _isStale(at, now);
  if (!hasChange || usablePrice(base) == null) {
    return _Painted(
      price: gToman(value),
      change: widgetDash,
      dir: widgetDirNone,
      stale: stale,
      hasPrice: true,
    );
  }
  final delta = value.round() - base!.round();
  final dir = delta > 0
      ? widgetDirUp
      : delta < 0
          ? widgetDirDown
          : widgetDirFlat;
  return _Painted(
    price: gToman(value),
    change: _changeLabel(delta, dir),
    dir: dir,
    stale: stale,
    hasPrice: true,
  );
}

bool _isStale(DateTime? at, DateTime now) {
  if (at == null) return true;
  final age = now.difference(at);
  if (age.isNegative) return false;
  return age >= widgetStaleAfter;
}

String _changeLabel(int delta, String dir) {
  if (dir == widgetDirFlat) return gToman(0);
  final arrow = dir == widgetDirUp ? '▲' : '▼';
  // Keep the arrow glued to the number in RTL.
  return '\u2066$arrow ${gToman(delta.abs())}\u2069';
}

String _goldUpdated(DateTime? at, bool stale, bool hasPrice) {
  if (!hasPrice) return widgetDash;
  if (at == null) return 'قدیمی';
  final clock = tehranClockLabel(at);
  return stale ? '$clock · قدیمی' : clock;
}

String _footer(DateTime? goldAt, DateTime? usdtAt, bool stale) {
  final at = _newest(goldAt, usdtAt);
  final clock = at == null ? widgetDash : tehranClockLabel(at);
  final line = 'آخرین به‌روزرسانی $clock';
  return stale ? '$line · قدیمی' : line;
}

DateTime? _newest(DateTime? a, DateTime? b) {
  if (a == null) return b;
  if (b == null) return a;
  return a.isAfter(b) ? a : b;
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

String? _parseDay(String? raw) {
  final t = raw?.trim() ?? '';
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(t)) return null;
  return t;
}
