import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:invest/config/app_config.dart';
import 'package:invest/domain/models/app_settings.dart';
import 'package:invest/domain/models/commodity_quote.dart';
import 'package:invest/domain/models/price_alert.dart';
import 'package:invest/domain/models/profit_alert.dart';
import 'package:invest/domain/services/background_work_plan.dart';
import 'package:invest/domain/services/commodity_index_service.dart';
import 'package:invest/domain/services/home_price_widget.dart';
import 'package:invest/domain/services/live_toman_price.dart';
import 'package:invest/domain/services/notification_service.dart';
import 'package:invest/domain/services/price_alert_engine.dart';
import 'package:invest/domain/services/price_alert_prefs.dart';
import 'package:invest/domain/services/profit_alert_engine.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:workmanager/workmanager.dart';

const priceAlertPeriodicUniqueName = 'vplus_price_alerts';
const priceAlertOneOffUniqueName = 'vplus_price_alerts_once';
const priceAlertTaskName = 'priceAlertCheck';

@pragma('vm:entry-point')
void priceAlertCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      // Registers home_widget (and the other plugins) in this background isolate.
      DartPluginRegistrant.ensureInitialized();
      await BackgroundPriceMonitor.runOnce();
      return true;
    } catch (_) {
      return false;
    }
  });
}

/// Schedules OS-level periodic price checks while the app is killed.
class BackgroundPriceWorker {
  BackgroundPriceWorker._();

  static bool _initialized = false;
  static bool _periodicEnsured = false;
  static bool? _lastSyncedArmed;
  static Future<void>? _initializing;
  static Future<void>? _ensuring;

  static Future<void> initialize() {
    if (_initialized || kIsWeb) return Future<void>.value();
    if (!Platform.isAndroid) return Future<void>.value();
    final existing = _initializing;
    if (existing != null) return existing;
    final run = _initializeBody();
    _initializing = run;
    return run.whenComplete(() {
      if (!_initialized) _initializing = null;
    });
  }

  static Future<void> _initializeBody() async {
    try {
      await Workmanager().initialize(priceAlertCallbackDispatcher);
      _initialized = true;
    } catch (e, st) {
      debugPrint('Invest workmanager: $e\n$st');
    }
  }

  /// Keep the 15-minute task registered even when no price alert is armed.
  /// The same task still evaluates alerts, and also refreshes the home widget.
  static Future<void> ensureWidgetUpdates() {
    if (kIsWeb || !Platform.isAndroid) return Future<void>.value();
    final existing = _ensuring;
    if (existing != null) return existing;
    final run = _ensureBody();
    _ensuring = run;
    return run.whenComplete(() {
      if (!_periodicEnsured) _ensuring = null;
    });
  }

  static Future<void> _ensureBody() async {
    await initialize();
    if (!_initialized || _periodicEnsured) return;
    try {
      await _registerPeriodic();
      _periodicEnsured = true;
    } catch (e, st) {
      debugPrint('Invest widget schedule: $e\n$st');
    }
  }

  static Future<void> sync(AppSettings settings) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _sync(settings);
    } catch (e, st) {
      debugPrint('Invest local workmanager: $e\n$st');
    }
  }

  static Future<void> _sync(AppSettings settings) async {
    await ensureWidgetUpdates();
    final armed = alertsArmedFromSettings(settings);
    final plan = planBackgroundWork(
      alertsArmed: armed,
      lastSyncedArmed: _lastSyncedArmed,
      periodicEnsured: _periodicEnsured,
    );
    // The periodic unique name also feeds the home widget. Never cancel it
    // just because alerts were disarmed.
    assert(!plan.cancelPeriodic);
    if (!plan.hasWork) return;
    if (plan.ensurePeriodic) await ensureWidgetUpdates();
    if (plan.registerOneOff) {
      await Workmanager().registerOneOffTask(
        priceAlertOneOffUniqueName,
        priceAlertTaskName,
        existingWorkPolicy: ExistingWorkPolicy.replace,
        initialDelay: const Duration(seconds: 20),
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } else if (plan.cancelOneOff) {
      await Workmanager().cancelByUniqueName(priceAlertOneOffUniqueName);
    }
    _lastSyncedArmed = armed;
  }

  static Future<void> _registerPeriodic() {
    return Workmanager().registerPeriodicTask(
      priceAlertPeriodicUniqueName,
      priceAlertTaskName,
      frequency: const Duration(minutes: 15),
      initialDelay: const Duration(minutes: 1),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      constraints: Constraints(networkType: NetworkType.connected),
      backoffPolicy: BackoffPolicy.linear,
      backoffPolicyDelay: const Duration(minutes: 5),
    );
  }
}

class BackgroundPriceMonitor {
  BackgroundPriceMonitor._();

  static Future<void> runOnce() async {
    final snap = await PriceAlertPrefs.loadSnapshot();
    if (snap == null || !backgroundShouldCheckAlerts(snap)) {
      // Alerts are off: refresh the widget from gold and USDT only.
      await _refreshWidget(snap);
      return;
    }
    final wantPrices =
        snap.notifyPriceMoves && snap.alerts.any((e) => e.isArmed);
    final wantProfit =
        snap.notifyTrades && snap.profitAlerts.any((e) => e.isArmed);

    final MarketIndexBundle bundle;
    try {
      bundle = await CommodityIndexService().fetchAll(
        wallexUrl: snap.wallexUrl.trim().isEmpty
            ? AppConfig.defaultWallexUrl
            : snap.wallexUrl,
        goldUrl: snap.persianToolboxUrl,
      );
    } catch (e, st) {
      debugPrint('Invest alerts: $e\n$st');
      await _refreshWidget(snap);
      rethrow;
    }
    final prices = PriceAlertEngine.pricesFrom(
      quotes: [...bundle.essentials, ...bundle.wallexMarkets],
    );
    // Same payload the alerts just fetched. A widget failure stays here.
    try {
      await HomePriceWidgetUpdater.publish(
        gold: prices['gold'],
        usdt: prices['usdt'],
        observedAt: DateTime.now(),
      );
    } catch (e, st) {
      debugPrint('Invest widget: $e\n$st');
    }
    if (wantPrices && bundle.hasAnyPrice) {
      await dispatchHits(alerts: snap.alerts, prices: prices);
    }
    if (wantProfit) {
      var positions = await PriceAlertPrefs.loadPositions();
      if (bundle.hasAnyPrice) {
        final quotes = [...bundle.essentials, ...bundle.wallexMarkets];
        positions = [
          for (final p in positions)
            _revaluePosition(
                  p,
                  quotes,
                  usdt: prices['usdt'],
                  gold: prices['gold'],
                ) ??
                p,
        ];
        await PriceAlertPrefs.savePositions(positions);
      }
      await dispatchProfitHits(
        alerts: snap.profitAlerts,
        positions: {for (final p in positions) p.id: p},
      );
    }
  }

  static Future<void> _refreshWidget(PriceAlertSnapshot? snap) async {
    try {
      await HomePriceWidgetUpdater.refresh(
        wallexUrl: snap?.wallexUrl,
        goldUrl: snap?.persianToolboxUrl,
      );
    } catch (e, st) {
      debugPrint('Invest widget: $e\n$st');
    }
  }

  static ProfitPosition? _revaluePosition(
    ProfitPosition p,
    List<CommodityQuote> quotes, {
    double? usdt,
    double? gold,
  }) {
    final live = liveTomanPriceFor(
      name: p.name,
      symbol: p.symbol,
      quotes: quotes,
      usdtTmn: usdt,
      goldTmn: gold,
    );
    if (live == null || live <= 0) return null;
    return p.revalued(live);
  }

  static Future<List<ProfitAlertHit>> dispatchProfitHits({
    required List<ProfitAlert> alerts,
    required Map<String, ProfitPosition> positions,
  }) async {
    final latches = await PriceAlertPrefs.loadProfitLatches();
    final hits = ProfitAlertEngine.evaluate(
      alerts: alerts,
      positions: positions,
      latches: latches,
    );
    await PriceAlertPrefs.saveProfitLatches(latches);
    if (hits.isEmpty) return hits;
    await NotificationService.instance.init();
    for (final hit in hits) {
      try {
        final profit = hit.side == PriceAlertSide.above;
        await NotificationService.instance.show(
          title: profit
              ? 'سود ${hit.alert.displayName} به آستانه رسید'
              : 'زیان ${hit.alert.displayName} به آستانه رسید',
          body:
              '${formatMoney(hit.position.pnl, showSign: true)} (${formatPct(hit.position.pnlPct)})',
          kind: NotificationKind.trades,
          id: NotificationService.profitAlertId(hit.alert.id, hit.side.name),
        );
      } catch (_) {}
    }
    return hits;
  }

  static Future<List<PriceAlertHit>> dispatchHits({
    required List<PriceAlert> alerts,
    required Map<String, double> prices,
  }) async {
    final latches = await PriceAlertPrefs.loadLatches();
    final hits = PriceAlertEngine.evaluate(
      alerts: alerts,
      prices: prices,
      latches: latches,
    );
    await PriceAlertPrefs.saveLatches(latches);
    if (hits.isEmpty) return hits;

    await NotificationService.instance.init();
    for (final hit in hits) {
      try {
        await NotificationService.instance.show(
          title: hit.side == PriceAlertSide.above
              ? '${hit.alert.displayName} بالاتر از آستانه'
              : '${hit.alert.displayName} پایین‌تر از آستانه',
          body:
              '${_formatHitPrice(hit.price, hit.alert.unit)} — آستانه ${_formatHitPrice(hit.threshold, hit.alert.unit)}',
          kind: NotificationKind.prices,
          id: NotificationService.priceAlertId(hit.alert.id, hit.side.name),
        );
      } catch (_) {}
    }
    return hits;
  }
}

String _formatHitPrice(double v, String unit) {
  switch (unit) {
    case 'usd':
      return formatUsd(v);
    case 'toman_per_gram':
      return '${formatNumber(v, decimals: 0)} ت/گرم';
    default:
      return formatMoney(v);
  }
}
