import 'package:flutter_test/flutter_test.dart';
import 'package:invest/domain/services/home_price_widget_payload.dart';
import 'package:invest/domain/services/widget_launch.dart';
import 'package:invest/ui/gold/gold_format.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';

void main() {
  final morning = DateTime.utc(2026, 6, 1, 8);
  final later = morning.add(const Duration(minutes: 20));

  WidgetSnapshot at(
    WidgetMemory previous, {
    required DateTime now,
    double? gold,
    double? usdt,
    DateTime? observedAt,
  }) {
    return reduceWidget(
      previous: previous,
      now: now,
      gold: gold,
      usdt: usdt,
      observedAt: observedAt,
    );
  }

  test('empty memory renders dashes and is not stale', () {
    final face = renderWidget(WidgetMemory.empty, morning);
    expect(face.goldPrice, widgetDash);
    expect(face.usdtPrice, widgetDash);
    expect(face.goldChange, widgetDash);
    expect(face.usdtChange, widgetDash);
    expect(face.goldDir, widgetDirNone);
    expect(face.usdtDir, widgetDirNone);
    expect(face.goldStale, isFalse);
    expect(face.usdtStale, isFalse);
    expect(face.listStale, isFalse);
    expect(face.goldUpdated, widgetDash);
    expect(face.updatedLabel, 'آخرین به‌روزرسانی —');
    expect(face.goldPrice, isNot('۰'));
    expect(face.usdtPrice, isNot('0'));
  });

  test('first good prices use Persian digits and no change yet', () {
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000,
      usdt: 98500,
    );
    expect(snap.face.goldPrice, gToman(26850000));
    expect(snap.face.usdtPrice, gToman(98500));
    expect(snap.face.goldPrice, '۲۶٬۸۵۰٬۰۰۰');
    expect(snap.face.usdtPrice, '۹۸٬۵۰۰');
    expect(snap.face.goldPrice, isNot(contains(RegExp(r'[0-9]'))));
    expect(snap.face.goldChange, widgetDash);
    expect(snap.face.usdtChange, widgetDash);
    expect(snap.face.goldDir, widgetDirNone);
    expect(snap.memory.goldHasChange, isFalse);
    expect(snap.face.goldStale, isFalse);
    expect(snap.face.goldUpdated, tehranClockLabel(morning));
    expect(snap.face.goldUpdated, fa('11:30'));
  });

  test('change is up, down, or unchanged against the daily baseline', () {
    final first = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000,
      usdt: 98500,
    );
    final up = at(
      first.memory,
      now: later,
      observedAt: later,
      gold: 26975000,
      usdt: 99000,
    );
    expect(up.face.goldDir, widgetDirUp);
    expect(up.face.usdtDir, widgetDirUp);
    expect(up.face.goldChange, '\u2066▲ ${gToman(125000)}\u2069');
    expect(up.face.usdtChange, contains('▲'));
    expect(up.face.usdtChange, contains(gToman(500)));
    expect(up.face.goldChange, isNot(contains('-')));
    expect(up.memory.goldBase!.round(), 26850000);

    final down = at(
      up.memory,
      now: later.add(const Duration(minutes: 5)),
      observedAt: later.add(const Duration(minutes: 5)),
      gold: 26700000,
      usdt: 97000,
    );
    expect(down.face.goldDir, widgetDirDown);
    expect(down.face.usdtDir, widgetDirDown);
    expect(down.face.goldChange, contains('▼'));
    expect(down.face.goldChange, contains(gToman(150000)));
    expect(down.face.goldChange, isNot(contains('▲')));
    expect(down.memory.goldBase!.round(), 26850000);

    final flat = at(
      down.memory,
      now: later.add(const Duration(minutes: 10)),
      observedAt: later.add(const Duration(minutes: 10)),
      gold: 26850000.4,
      usdt: 98500.2,
    );
    expect(flat.face.goldDir, widgetDirFlat);
    expect(flat.face.usdtDir, widgetDirFlat);
    expect(flat.face.goldChange, gToman(0));
    expect(flat.face.goldChange, '۰');
    expect(flat.face.goldChange, isNot(contains('▲')));
    expect(flat.face.goldChange, isNot(contains('▼')));
  });

  test('a new Tehran day compares with the previous day close', () {
    final day1 = DateTime.utc(2026, 1, 1, 10);
    final day2 = DateTime.utc(2026, 1, 1, 21);
    expect(tehranDayKey(day1), '2026-01-01');
    expect(tehranDayKey(day2), '2026-01-02');
    expect(tehranClockLabel(day2), fa('00:30'));

    final first = at(
      WidgetMemory.empty,
      now: day1,
      observedAt: day1,
      gold: 26000000,
    );
    final sameDay = at(
      first.memory,
      now: day1.add(const Duration(hours: 2)),
      observedAt: day1.add(const Duration(hours: 2)),
      gold: 26100000,
    );
    expect(sameDay.face.goldDir, widgetDirUp);
    expect(sameDay.memory.goldBase!.round(), 26000000);

    final next = at(
      sameDay.memory,
      now: day2,
      observedAt: day2,
      gold: 26300000,
    );
    expect(next.face.goldDir, widgetDirUp);
    expect(next.memory.goldBase!.round(), 26100000);
    expect(next.face.goldChange, contains(gToman(200000)));
    expect(next.memory.goldBaseDay, '2026-01-02');
  });

  test('midnight boundary uses the Tehran offset, not UTC', () {
    final before = DateTime.utc(2026, 3, 20, 20, 29);
    final after = DateTime.utc(2026, 3, 20, 20, 30);
    expect(tehranClockLabel(before), fa('23:59'));
    expect(tehranClockLabel(after), fa('00:00'));
    expect(tehranDayKey(before), isNot(tehranDayKey(after)));
  });

  test('null, zero, NaN and tiny values keep the last good quote', () {
    final first = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000,
      usdt: 98500,
    );
    final bad = <double?>[
      null,
      0,
      -12,
      0.4,
      0.6,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ];
    for (final value in bad) {
      final kept = at(
        first.memory,
        now: morning.add(const Duration(minutes: 5)),
        observedAt: morning.add(const Duration(minutes: 5)),
        gold: value,
        usdt: value,
      );
      expect(kept.memory.gold, first.memory.gold, reason: '$value');
      expect(kept.memory.usdt, first.memory.usdt, reason: '$value');
      expect(kept.memory.goldAt, first.memory.goldAt, reason: '$value');
      expect(kept.face.goldPrice, first.face.goldPrice, reason: '$value');
      expect(kept.face.usdtPrice, isNot('۰'), reason: '$value');
      expect(kept.face.goldStale, isFalse, reason: '$value');
    }
  });

  test('a failed fetch keeps the price and becomes stale after an hour', () {
    final first = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000,
      usdt: 98500,
    );
    final almost = morning.add(widgetStaleAfter).subtract(const Duration(seconds: 1));
    final fresh = at(first.memory, now: almost);
    expect(fresh.face.goldStale, isFalse);
    expect(fresh.face.listStale, isFalse);
    expect(fresh.face.updatedLabel, isNot(contains('قدیمی')));

    final staleAt = morning.add(widgetStaleAfter);
    final stale = at(first.memory, now: staleAt);
    expect(stale.memory.gold, 26850000);
    expect(stale.memory.goldAt, morning.toUtc());
    expect(stale.face.goldPrice, gToman(26850000));
    expect(stale.face.goldStale, isTrue);
    expect(stale.face.usdtStale, isTrue);
    expect(stale.face.listStale, isTrue);
    expect(stale.face.goldUpdated, contains('قدیمی'));
    expect(stale.face.updatedLabel, contains('قدیمی'));
    expect(stale.face.updatedLabel, contains(tehranClockLabel(morning)));
  });

  test('one symbol can fail while the other updates', () {
    final old = morning.subtract(const Duration(hours: 3));
    final seeded = at(
      WidgetMemory.empty,
      now: old,
      observedAt: old,
      gold: 26000000,
      usdt: 90000,
    );
    final next = at(
      seeded.memory,
      now: morning,
      observedAt: morning,
      usdt: 91000,
    );
    expect(next.memory.gold, 26000000);
    expect(next.memory.goldAt, old.toUtc());
    expect(next.memory.usdt!.round(), 91000);
    expect(next.face.goldStale, isTrue);
    expect(next.face.usdtStale, isFalse);
    expect(next.face.listStale, isTrue);
    expect(next.face.updatedLabel, contains(tehranClockLabel(morning)));
    expect(next.face.updatedLabel, contains('قدیمی'));
    expect(next.face.usdtDir, widgetDirUp);
  });

  test('an older observation does not roll back a newer price', () {
    final newer = at(
      WidgetMemory.empty,
      now: later,
      observedAt: later,
      gold: 27000000,
    );
    final rolled = at(
      newer.memory,
      now: later,
      observedAt: morning,
      gold: 10000000,
    );
    expect(rolled.memory.gold, 27000000);
    expect(rolled.face.goldDir, widgetDirNone);
  });

  test('replaying the same instant stays idempotent', () {
    final first = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000,
    );
    final again = at(
      first.memory,
      now: morning,
      observedAt: morning,
      gold: 26850000.2,
    );
    expect(again.memory.goldHasChange, isFalse);
    expect(again.face.goldDir, widgetDirNone);
    expect(again.face.goldChange, widgetDash);
  });

  test('undated cache fills an empty widget and is marked stale', () {
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      gold: 27000000,
      usdt: 100000,
    );
    expect(snap.memory.gold, 27000000);
    expect(snap.memory.goldAt, isNull);
    expect(snap.face.goldPrice, gToman(27000000));
    expect(snap.face.goldDir, widgetDirNone);
    expect(snap.face.goldStale, isTrue);
    expect(snap.face.goldUpdated, 'قدیمی');
    expect(snap.face.listStale, isTrue);
  });

  test('undated cache does not replace a timestamped quote', () {
    final timed = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 27000000,
    );
    final kept = at(
      timed.memory,
      now: later,
      gold: 28000000,
    );
    expect(kept.memory.gold, 27000000);
    expect(kept.memory.goldAt, morning.toUtc());
  });

  test('a future timestamp is not stale', () {
    final atFuture = morning.add(const Duration(minutes: 5));
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: atFuture,
      gold: 27000000,
    );
    expect(snap.face.goldStale, isFalse);
  });

  test('garbage storage decodes to empty and does not throw', () {
    final mem = decodeWidgetMemory({
      WidgetStore.memGold: 'NaN',
      WidgetStore.memUsdt: 'Infinity',
      WidgetStore.memGoldAt: 'not-a-date',
      WidgetStore.memUsdtAt: '',
      WidgetStore.memGoldBase: '0',
      WidgetStore.memUsdtBase: '-3',
      WidgetStore.memGoldBaseDay: 'yesterday',
      WidgetStore.memUsdtBaseDay: '2026-13-99',
      WidgetStore.memGoldChg: 'yes',
      'mem_extra': '12',
    });
    expect(mem.gold, isNull);
    expect(mem.usdt, isNull);
    expect(mem.goldAt, isNull);
    expect(mem.goldBase, isNull);
    expect(mem.goldHasChange, isFalse);
    final face = renderWidget(mem, morning);
    expect(face.goldPrice, widgetDash);
    expect(face.usdtPrice, widgetDash);
  });

  test('encode and decode round-trip the baseline', () {
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000.6,
      usdt: 98500,
    );
    final second = at(
      snap.memory,
      now: later,
      observedAt: later,
      gold: 26860000,
    );
    final restored = decodeWidgetMemory(encodeWidget(second));
    expect(restored.gold, 26860000);
    expect(restored.usdt, 98500);
    expect(restored.goldBase, 26850001);
    expect(restored.goldHasChange, isTrue);
    expect(restored.goldBaseDay, tehranDayKey(later));
    expect(restored.goldAt, later.toUtc());
    final painted = renderWidget(restored, later);
    expect(painted.goldDir, widgetDirUp);
    expect(painted.goldPrice, isNot(contains(RegExp(r'[0-9]'))));
    final stored = encodeWidget(second);
    expect(stored.values, isNot(contains('NaN')));
    expect(stored.values, isNot(contains('null')));
  });

  test(
      'gold below the bazaar floor is rejected, tether only needs to be usable',
      () {
    expect(acceptWidgetGold(null), isNull);
    expect(acceptWidgetGold(0), isNull);
    expect(acceptWidgetGold(double.nan), isNull);
    expect(acceptWidgetGold(19999999), isNull);
    expect(acceptWidgetGold(20000000), 20000000);
    expect(acceptWidgetUsdt(null), isNull);
    expect(acceptWidgetUsdt(0), isNull);
    expect(acceptWidgetUsdt(double.nan), isNull);
    expect(acceptWidgetUsdt(98500), 98500);
  });

  test('only the index widget link opens the market page', () {
    expect(isIndexWidgetLaunch(null), isFalse);
    expect(isIndexWidgetLaunch(Uri.parse(indexWidgetUri)), isTrue);
    expect(isIndexWidgetLaunch(Uri.parse('invest://index')), isTrue);
    expect(isIndexWidgetLaunch(Uri.parse('invest://home')), isFalse);
    expect(isIndexWidgetLaunch(Uri.parse('https://index')), isFalse);
  });

  test('fingerprint collapses the same minute and ignores sub-toman noise', () {
    final now = DateTime.utc(2026, 6, 1, 8, 0, 10);
    final a = widgetPublishFingerprint(
      gold: 26000000.2,
      usdt: null,
      observedAt: now,
      now: now,
    );
    final b = widgetPublishFingerprint(
      gold: 26000000.4,
      usdt: null,
      observedAt: now.add(const Duration(seconds: 20)),
      now: now.add(const Duration(seconds: 20)),
    );
    final c = widgetPublishFingerprint(
      gold: 26000000.6,
      usdt: null,
      observedAt: now,
      now: now,
    );
    final d = widgetPublishFingerprint(
      gold: 26000000.2,
      usdt: 100,
      observedAt: now,
      now: now,
    );
    expect(a, b);
    expect(a, isNot(c));
    expect(a, isNot(d));
  });
}
