import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:http/http.dart' as http;
import 'package:invest/domain/services/gold_quote_parser.dart';
import 'package:invest/domain/services/home_price_widget_payload.dart';
import 'package:invest/domain/services/quote_clients.dart';

const goldWidgetProvider = 'com.nox1020.invest.GoldPriceWidgetProvider';
const listWidgetProvider = 'com.nox1020.invest.MarketListWidgetProvider';

/// Pushes gold and Tether into the Android home widgets.
///
/// Failures are swallowed: a missing plugin, a background isolate, or a
/// launcher without the widget must not break quote refresh or alerts.
class HomePriceWidgetUpdater {
  HomePriceWidgetUpdater._();

  static Future<void> _chain = Future<void>.value();
  static String? _fingerprint;

  /// Fetch only 18k gold and USDT, then paint whatever is still trustworthy.
  static Future<void> refresh({
    String? wallexUrl,
    String? goldUrl,
    QuoteClients? quotes,
    DateTime? now,
  }) async {
    if (!_onAndroid) return;
    final owned = quotes == null;
    final client = owned ? http.Client() : null;
    double? gold;
    double? usdt;
    try {
      final q = quotes ?? QuoteClients(client: client);
      try {
        final live = await q.fetchGoldToman(persianUrl: _cleanUrl(goldUrl));
        gold = live.price;
      } catch (e, st) {
        debugPrint('Invest widget gold: $e\n$st');
      }
      try {
        usdt = await q.fetchUsdtToman(wallexUrl: _cleanUrl(wallexUrl));
      } catch (e, st) {
        debugPrint('Invest widget usdt: $e\n$st');
      }
    } finally {
      client?.close();
    }
    // Understated 18k marks are not a successful fetch.
    if (GoldQuoteParser.isUnderstated18kToman(gold)) gold = null;
    await publish(gold: gold, usdt: usdt, observedAt: now ?? DateTime.now());
  }

  /// [gold] and [usdt] are raw quotes. Null, zero, NaN and understated gold
  /// keep the previous good value. [observedAt] is the age of a real fetch;
  /// leave it null for an undated settings cache.
  static Future<void> publish({
    double? gold,
    double? usdt,
    DateTime? observedAt,
    DateTime? now,
  }) {
    if (!_onAndroid) return Future<void>.value();
    final run = _chain.then((_) => _publish(
          gold: acceptWidgetGold(gold),
          usdt: acceptWidgetUsdt(usdt),
          observedAt: observedAt,
          now: now ?? DateTime.now(),
        ));
    // Return the recovered future so a launcher/plugin failure is not an
    // uncaught async error on the quote path.
    _chain = run.catchError((Object e, StackTrace st) {
      debugPrint('Invest widget publish: $e\n$st');
    });
    return _chain;
  }

  static Future<void> _publish({
    required double? gold,
    required double? usdt,
    required DateTime? observedAt,
    required DateTime now,
  }) async {
    final finger = widgetPublishFingerprint(
      gold: gold,
      usdt: usdt,
      observedAt: observedAt,
      now: now,
    );
    if (finger == _fingerprint) return;

    final raw = await _readMemory();
    if (raw == null && gold == null && usdt == null) return;
    final previous = raw == null ? WidgetMemory.empty : decodeWidgetMemory(raw);
    final snapshot = reduceWidget(
      previous: previous,
      now: now,
      gold: gold,
      usdt: usdt,
      observedAt: observedAt,
    );
    final encoded = encodeWidget(snapshot);
    var saved = true;
    for (final entry in encoded.entries) {
      try {
        final ok =
            await HomeWidget.saveWidgetData<String>(entry.key, entry.value);
        if (ok == false) saved = false;
      } catch (e, st) {
        saved = false;
        debugPrint('Invest widget save ${entry.key}: $e\n$st');
      }
    }
    await _update(goldWidgetProvider);
    await _update(listWidgetProvider);
    if (saved) _fingerprint = finger;
  }

  static Future<void> _update(String qualified) async {
    final short = qualified.split('.').last;
    try {
      await HomeWidget.updateWidget(
        name: short,
        androidName: short,
        qualifiedAndroidName: qualified,
      );
    } catch (e, st) {
      debugPrint('Invest widget update $short: $e\n$st');
    }
  }

  static Future<Map<String, String?>?> _readMemory() async {
    try {
      final out = <String, String?>{};
      for (final key in WidgetStore.memoryKeys) {
        out[key] = await HomeWidget.getWidgetData<String>(key);
      }
      return out;
    } catch (e, st) {
      debugPrint('Invest widget read: $e\n$st');
      return null;
    }
  }

  static bool get _onAndroid {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  static String? _cleanUrl(String? url) {
    final t = url?.trim();
    if (t == null || t.isEmpty) return null;
    return t;
  }
}
