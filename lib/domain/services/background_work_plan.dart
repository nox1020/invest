import 'package:invest/domain/models/app_settings.dart';
import 'package:invest/domain/models/price_alert.dart';
import 'package:invest/domain/models/profit_alert.dart';
import 'package:invest/domain/services/price_alert_prefs.dart';

/// What [BackgroundPriceWorker.sync] should do.
///
/// The periodic task is also the home-widget refresh, so it is never cancelled
/// when price alerts are disarmed. [cancelPeriodic] stays false.
class BackgroundWorkPlan {
  const BackgroundWorkPlan({
    required this.ensurePeriodic,
    required this.registerOneOff,
    required this.cancelOneOff,
    required this.cancelPeriodic,
  });

  final bool ensurePeriodic;
  final bool registerOneOff;
  final bool cancelOneOff;
  final bool cancelPeriodic;

  bool get hasWork => ensurePeriodic || registerOneOff || cancelOneOff;

  static const idle = BackgroundWorkPlan(
    ensurePeriodic: false,
    registerOneOff: false,
    cancelOneOff: false,
    cancelPeriodic: false,
  );
}

/// Schedule the 15-minute worker even when alerts are off, and keep the
/// one-off alert check only for the transition into an armed state.
BackgroundWorkPlan planBackgroundWork({
  required bool alertsArmed,
  required bool? lastSyncedArmed,
  required bool periodicEnsured,
}) {
  final armChanged = lastSyncedArmed != alertsArmed;
  if (!armChanged && periodicEnsured) return BackgroundWorkPlan.idle;
  return BackgroundWorkPlan(
    ensurePeriodic: !periodicEnsured,
    registerOneOff: alertsArmed && armChanged,
    cancelOneOff: !alertsArmed && armChanged,
    cancelPeriodic: false,
  );
}

/// Same condition the worker used before the widget existed: notifications,
/// background checks, and at least one armed price or profit alert.
bool backgroundShouldCheckAlerts(PriceAlertSnapshot? snap) {
  if (snap == null) return false;
  if (!snap.notificationsEnabled || !snap.notifyBackground) return false;
  final wantPrices =
      snap.notifyPriceMoves && snap.alerts.any((PriceAlert e) => e.isArmed);
  final wantProfit =
      snap.notifyTrades && snap.profitAlerts.any((ProfitAlert e) => e.isArmed);
  return wantPrices || wantProfit;
}

/// Whether [BackgroundPriceWorker.sync] should treat alerts as armed.
/// Matches the previous `notifyBackground && (price || profit)` check.
bool alertsArmedFromSettings(AppSettings settings) {
  final armedPrices =
      settings.priceAlertsOn && settings.priceAlerts.any((e) => e.isArmed);
  final armedProfit =
      settings.tradesAlertsOn && settings.profitAlerts.any((e) => e.isArmed);
  return settings.notifyBackground && (armedPrices || armedProfit);
}
