import 'package:flutter_test/flutter_test.dart';
import 'package:invest/domain/models/app_settings.dart';
import 'package:invest/domain/models/price_alert.dart';
import 'package:invest/domain/models/profit_alert.dart';
import 'package:invest/domain/services/background_work_plan.dart';
import 'package:invest/domain/services/price_alert_prefs.dart';

void main() {
  PriceAlertSnapshot snap({
    bool notificationsEnabled = true,
    bool notifyPriceMoves = true,
    bool notifyTrades = true,
    bool notifyBackground = true,
    List<PriceAlert> alerts = const [],
    List<ProfitAlert> profitAlerts = const [],
  }) {
    return PriceAlertSnapshot(
      notificationsEnabled: notificationsEnabled,
      notifyPriceMoves: notifyPriceMoves,
      notifyTrades: notifyTrades,
      notifyBackground: notifyBackground,
      wallexUrl: '',
      persianToolboxUrl: '',
      alerts: alerts,
      profitAlerts: profitAlerts,
    );
  }

  test('periodic widget work is never cancelled', () {
    for (final armed in [true, false]) {
      for (final last in <bool?>[null, true, false]) {
        for (final ensured in [true, false]) {
          final plan = planBackgroundWork(
            alertsArmed: armed,
            lastSyncedArmed: last,
            periodicEnsured: ensured,
          );
          expect(plan.cancelPeriodic, isFalse,
              reason: 'armed=$armed last=$last ensured=$ensured');
        }
      }
    }
  });

  test('first launch schedules the 15-minute task with alerts off', () {
    final plan = planBackgroundWork(
      alertsArmed: false,
      lastSyncedArmed: null,
      periodicEnsured: false,
    );
    expect(plan.ensurePeriodic, isTrue);
    expect(plan.registerOneOff, isFalse);
    expect(plan.cancelOneOff, isTrue);
    expect(plan.cancelPeriodic, isFalse);
    expect(plan.hasWork, isTrue);
  });

  test('first launch with alerts armed also fires the one-off check', () {
    final plan = planBackgroundWork(
      alertsArmed: true,
      lastSyncedArmed: null,
      periodicEnsured: false,
    );
    expect(plan.ensurePeriodic, isTrue);
    expect(plan.registerOneOff, isTrue);
    expect(plan.cancelOneOff, isFalse);
  });

  test('an already ensured disarmed worker is left alone', () {
    final plan = planBackgroundWork(
      alertsArmed: false,
      lastSyncedArmed: false,
      periodicEnsured: true,
    );
    expect(plan, BackgroundWorkPlan.idle);
    expect(plan.hasWork, isFalse);
  });

  test('disarming alerts keeps the periodic task and drops the one-off', () {
    final plan = planBackgroundWork(
      alertsArmed: false,
      lastSyncedArmed: true,
      periodicEnsured: true,
    );
    expect(plan.ensurePeriodic, isFalse);
    expect(plan.registerOneOff, isFalse);
    expect(plan.cancelOneOff, isTrue);
    expect(plan.cancelPeriodic, isFalse);
  });

  test('arming alerts registers a one-off without dropping the periodic task',
      () {
    final plan = planBackgroundWork(
      alertsArmed: true,
      lastSyncedArmed: false,
      periodicEnsured: true,
    );
    expect(plan.ensurePeriodic, isFalse);
    expect(plan.registerOneOff, isTrue);
    expect(plan.cancelOneOff, isFalse);
    expect(plan.cancelPeriodic, isFalse);
  });

  test('staying armed does not schedule another one-off', () {
    final plan = planBackgroundWork(
      alertsArmed: true,
      lastSyncedArmed: true,
      periodicEnsured: true,
    );
    expect(plan.hasWork, isFalse);
    expect(plan.registerOneOff, isFalse);
  });

  test('a missing periodic task is repaired even when alerts did not change',
      () {
    final plan = planBackgroundWork(
      alertsArmed: true,
      lastSyncedArmed: true,
      periodicEnsured: false,
    );
    expect(plan.ensurePeriodic, isTrue);
    expect(plan.registerOneOff, isFalse);
    expect(plan.cancelPeriodic, isFalse);
  });

  test('alert checks stay gated the way they were before the widget', () {
    expect(backgroundShouldCheckAlerts(null), isFalse);
    expect(
      backgroundShouldCheckAlerts(snap(notificationsEnabled: false)),
      isFalse,
    );
    expect(
      backgroundShouldCheckAlerts(snap(notifyBackground: false, alerts: [
        PriceAlert(id: 'gold', above: 1),
      ])),
      isFalse,
    );
    expect(backgroundShouldCheckAlerts(snap()), isFalse);
    expect(
      backgroundShouldCheckAlerts(snap(alerts: [
        PriceAlert(id: 'gold', enabled: false, above: 1),
      ])),
      isFalse,
    );
    expect(
      backgroundShouldCheckAlerts(snap(notifyPriceMoves: false, alerts: [
        PriceAlert(id: 'gold', above: 1),
      ])),
      isFalse,
    );
    expect(
      backgroundShouldCheckAlerts(snap(alerts: [
        PriceAlert(id: 'gold', above: 1),
      ])),
      isTrue,
    );
    expect(
      backgroundShouldCheckAlerts(snap(profitAlerts: [
        ProfitAlert(id: 'asset:1', profitToman: 1),
      ])),
      isTrue,
    );
    expect(
      backgroundShouldCheckAlerts(snap(
        notifyTrades: false,
        profitAlerts: [ProfitAlert(id: 'asset:1', profitToman: 1)],
      )),
      isFalse,
    );
  });

  test('settings arming matches the snapshot gate', () {
    final price = PriceAlert(id: 'usdt', above: 1);
    final profit = ProfitAlert(id: 'trade:1', lossToman: 1);
    expect(alertsArmedFromSettings(AppSettings()), isFalse);
    expect(
      alertsArmedFromSettings(AppSettings(priceAlerts: [price])),
      isTrue,
    );
    expect(
      alertsArmedFromSettings(AppSettings(
        notifyBackground: false,
        priceAlerts: [price],
      )),
      isFalse,
    );
    expect(
      alertsArmedFromSettings(AppSettings(
        notificationsEnabled: false,
        priceAlerts: [price],
      )),
      isFalse,
    );
    expect(
      alertsArmedFromSettings(AppSettings(profitAlerts: [profit])),
      isTrue,
    );
    expect(
      backgroundShouldCheckAlerts(PriceAlertSnapshot(
        notificationsEnabled: true,
        notifyPriceMoves: true,
        notifyTrades: true,
        notifyBackground: true,
        wallexUrl: '',
        persianToolboxUrl: '',
        alerts: [price],
        profitAlerts: const [],
      )),
      alertsArmedFromSettings(AppSettings(priceAlerts: [price])),
    );
  });
}
