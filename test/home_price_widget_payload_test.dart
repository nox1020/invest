import 'package:flutter_test/flutter_test.dart';
import 'package:invest/domain/services/home_price_widget_payload.dart';
import 'package:invest/domain/services/widget_launch.dart';
import 'package:invest/ui/gold/gold_format.dart';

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

  test('empty memory renders dashes and is not dimmed', () {
    final face = renderWidget(WidgetMemory.empty, morning);
    expect(face.goldPrice, widgetDash);
    expect(face.usdtPrice, widgetDash);
    expect(face.goldStale, isFalse);
    expect(face.usdtStale, isFalse);
    expect(face.goldPrice, isNot('۰'));
    expect(face.usdtPrice, isNot('0'));
  });

  test('prices use the app Persian formatter and thousands separator', () {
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
    expect(snap.face.goldPrice, contains('٬'));
    expect(snap.face.goldStale, isFalse);
    expect(snap.face.usdtStale, isFalse);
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

  test('a failed fetch keeps the price and dims it after an hour', () {
    final first = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000,
      usdt: 98500,
    );
    final almost =
        morning.add(widgetStaleAfter).subtract(const Duration(seconds: 1));
    final fresh = at(first.memory, now: almost);
    expect(fresh.face.goldStale, isFalse);
    expect(fresh.face.usdtStale, isFalse);
    expect(fresh.face.goldPrice, gToman(26850000));

    final stale = at(first.memory, now: morning.add(widgetStaleAfter));
    expect(stale.memory.gold, 26850000);
    expect(stale.memory.goldAt, morning.toUtc());
    expect(stale.face.goldPrice, gToman(26850000));
    expect(stale.face.usdtPrice, gToman(98500));
    expect(stale.face.goldStale, isTrue);
    expect(stale.face.usdtStale, isTrue);
    expect(stale.face.goldPrice, isNot(contains('قدیمی')));
    expect(stale.face.usdtPrice, isNot(contains('قدیمی')));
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
    expect(next.face.goldPrice, gToman(26000000));
    expect(next.face.usdtPrice, gToman(91000));
    expect(next.face.goldStale, isTrue);
    expect(next.face.usdtStale, isFalse);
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
      gold: 20000000,
    );
    expect(rolled.memory.gold, 27000000);
    expect(rolled.face.goldPrice, gToman(27000000));
    expect(rolled.face.goldStale, isFalse);
  });

  test('replaying the same instant keeps the stored price', () {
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
    expect(again.memory.gold, 26850000);
    expect(again.face.goldPrice, gToman(26850000));
    expect(again.face.goldStale, isFalse);
  });

  test('undated cache fills an empty widget and is dimmed', () {
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      gold: 27000000,
      usdt: 100000,
    );
    expect(snap.memory.gold, 27000000);
    expect(snap.memory.goldAt, isNull);
    expect(snap.face.goldPrice, gToman(27000000));
    expect(snap.face.usdtPrice, gToman(100000));
    expect(snap.face.goldStale, isTrue);
    expect(snap.face.usdtStale, isTrue);
  });

  test('undated cache does not replace a timestamped quote', () {
    final timed = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 27000000,
    );
    final kept = at(timed.memory, now: later, gold: 28000000);
    expect(kept.memory.gold, 27000000);
    expect(kept.memory.goldAt, morning.toUtc());
    expect(kept.face.goldStale, isFalse);
  });

  test('a future timestamp is not dimmed', () {
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning.add(const Duration(minutes: 5)),
      gold: 27000000,
    );
    expect(snap.face.goldStale, isFalse);
    expect(snap.face.goldPrice, gToman(27000000));
  });

  test('garbage storage decodes to empty and does not throw', () {
    final mem = decodeWidgetMemory({
      WidgetStore.memGold: 'NaN',
      WidgetStore.memUsdt: 'Infinity',
      WidgetStore.memGoldAt: 'not-a-date',
      WidgetStore.memUsdtAt: '',
      'mem_gold_base': '26000000',
      'mem_extra': '12',
    });
    expect(mem.gold, isNull);
    expect(mem.usdt, isNull);
    expect(mem.goldAt, isNull);
    final face = renderWidget(mem, morning);
    expect(face.goldPrice, widgetDash);
    expect(face.usdtPrice, widgetDash);
    expect(face.goldStale, isFalse);
  });

  test('encode and decode round-trip the last good price', () {
    final snap = at(
      WidgetMemory.empty,
      now: morning,
      observedAt: morning,
      gold: 26850000.6,
      usdt: 98500,
    );
    final restored = decodeWidgetMemory(encodeWidget(snap));
    expect(restored.gold, 26850001);
    expect(restored.usdt, 98500);
    expect(restored.goldAt, morning.toUtc());
    final painted = renderWidget(restored, morning);
    expect(painted.goldPrice, gToman(26850001));
    expect(painted.goldPrice, isNot(contains(RegExp(r'[0-9]'))));
    expect(painted.goldStale, isFalse);
    final stored = encodeWidget(snap);
    expect(stored.keys, isNot(contains('gold_change')));
    expect(stored.keys, isNot(contains('updated_label')));
    expect(stored.values, isNot(contains('NaN')));
    expect(stored.values, isNot(contains('null')));
    expect(stored.values, isNot(contains('قدیمی')));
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
