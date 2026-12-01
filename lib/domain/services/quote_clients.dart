import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:invest/config/app_config.dart';
import 'package:invest/domain/services/gold_quote_parser.dart';

/// 18k gold plus any live coin prints discovered on the same refresh.
class MetalsLive {
  const MetalsLive({required this.gold, required this.coins});

  final GoldLiveQuote gold;
  final List<CoinLiveQuote> coins;

  static const empty = MetalsLive(
    gold: (price: null, change24h: null, bid: null, ask: null),
    coins: [],
  );
}

/// Live 18k gold: mid price, 24h change and (WallGold only) the last
/// sell (`bid`) and buy (`ask`) prints, all Toman per gram.
typedef GoldLiveQuote = ({double? price, double? change24h, double? bid, double? ask});

class QuoteClients {
  QuoteClients({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<double?> fetchUsdtToman({String? wallexUrl}) async {
    final url = Uri.parse(wallexUrl?.isNotEmpty == true
        ? wallexUrl!
        : AppConfig.defaultWallexUrl);
    try {
      final res = await _client.get(url).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      // Wallex markets payload: result.symbols.USDTTMN or similar
      if (body is Map) {
        final result = body['result'];
        if (result is Map) {
          final symbols = result['symbols'];
          if (symbols is Map) {
            for (final key in ['USDTTMN', 'USDTTOM', 'USDTIRT']) {
              final m = symbols[key];
              if (m is Map && m['stats'] is Map) {
                final bid = m['stats']['bidPrice'] ?? m['stats']['lastPrice'];
                final v = double.tryParse('$bid');
                if (v != null && v > 0) return v;
              }
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Gold plus TGJU coin prints. WallGold has no coins, so TGJU is still
  /// read when gold already arrived from another host.
  Future<MetalsLive> fetchMetals({String? persianUrl}) async {
    final urls = _goldUrls(persianUrl);
    GoldQuoteParse? gold;
    var coins = <CoinLiveQuote>[];
    var triedTgju = false;
    for (final rawUrl in urls) {
      final host = Uri.parse(rawUrl).host.toLowerCase();
      if (host.contains('tgju')) triedTgju = true;
      final parsed = await _fetchFeed(rawUrl);
      if (parsed == null) continue;
      gold = _preferGold(gold, parsed.gold);
      if (coins.isEmpty && parsed.coins.isNotEmpty) coins = parsed.coins;
      if (gold != null && coins.isNotEmpty) break;
    }
    if (coins.isEmpty && !triedTgju) {
      for (final rawUrl in AppConfig.tgjuAjaxFallbackUrls) {
        final parsed = await _fetchFeed(rawUrl);
        if (parsed == null) continue;
        gold = _preferGold(gold, parsed.gold);
        if (parsed.coins.isNotEmpty) {
          coins = parsed.coins;
          break;
        }
      }
    }
    return MetalsLive(gold: _liveOf(gold), coins: coins);
  }

  /// Iranian 18k gold Toman/gram from free public feeds.
  ///
  /// Order: WallGold → TGJU → optional configured URL (toolbox / override).
  Future<GoldLiveQuote> fetchGoldToman({
    String? persianUrl,
  }) async {
    final configured = GoldQuoteParser.resolveConfiguredUrl(persianUrl);
    final urls = <String>{
      AppConfig.defaultGoldApiUrl,
      ...AppConfig.tgjuAjaxFallbackUrls,
      if (!GoldQuoteParser.isStaleGoldUrl(configured)) configured,
    }.toList();

    for (final rawUrl in urls) {
      final quote = await _fetchGoldFromUrl(rawUrl);
      if (quote == null) continue;
      // Never accept understated toolbox-style marks as the live 18k price.
      if (GoldQuoteParser.isUnderstated18kToman(quote.priceToman) &&
          quote.source == 'persiantoolbox') {
        continue;
      }
      return (
        price: quote.priceToman,
        change24h: quote.change24hPct,
        bid: quote.bidToman,
        ask: quote.askToman,
      );
    }
    return (price: null, change24h: null, bid: null, ask: null);
  }

  List<String> _goldUrls(String? persianUrl) {
    final configured = GoldQuoteParser.resolveConfiguredUrl(persianUrl);
    return <String>{
      AppConfig.defaultGoldApiUrl,
      ...AppConfig.tgjuAjaxFallbackUrls,
      if (!GoldQuoteParser.isStaleGoldUrl(configured)) configured,
    }.toList();
  }

  GoldQuoteParse? _preferGold(GoldQuoteParse? current, GoldQuoteParse? next) {
    if (next == null) return current;
    if (current != null) return current;
    if (GoldQuoteParser.isUnderstated18kToman(next.priceToman) &&
        next.source == 'persiantoolbox') {
      return null;
    }
    return next;
  }

  GoldLiveQuote _liveOf(GoldQuoteParse? quote) => (
        price: quote?.priceToman,
        change24h: quote?.change24hPct,
        bid: quote?.bidToman,
        ask: quote?.askToman,
      );

  Future<({GoldQuoteParse? gold, List<CoinLiveQuote> coins})?> _fetchFeed(
    String rawUrl,
  ) async {
    try {
      final res = await _client
          .get(
            Uri.parse(rawUrl),
            headers: const {
              'Accept': 'application/json, text/plain, */*',
              'User-Agent': 'V+/1.0',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      final host = Uri.parse(rawUrl).host.toLowerCase();
      if (host.contains('wallgold')) {
        return (gold: GoldQuoteParser.fromWallGold(body), coins: const <CoinLiveQuote>[]);
      }
      if (host.contains('tgju')) {
        return (
          gold: GoldQuoteParser.fromTgju(body),
          coins: GoldQuoteParser.coinsFromTgju(body),
        );
      }
      if (host.contains('persiantoolbox')) {
        return (
          gold: GoldQuoteParser.fromPersianToolbox(body),
          coins: const <CoinLiveQuote>[],
        );
      }
      return (
        gold: GoldQuoteParser.fromAny(body),
        coins: GoldQuoteParser.coinsFromTgju(body),
      );
    } catch (_) {
      return null;
    }
  }

  Future<GoldQuoteParse?> _fetchGoldFromUrl(String rawUrl) async {
    try {
      final res = await _client
          .get(
            Uri.parse(rawUrl),
            headers: const {
              'Accept': 'application/json, text/plain, */*',
              'User-Agent': 'V+/1.0',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      final host = Uri.parse(rawUrl).host.toLowerCase();
      if (host.contains('wallgold')) {
        return GoldQuoteParser.fromWallGold(body);
      }
      if (host.contains('tgju')) {
        return GoldQuoteParser.fromTgju(body);
      }
      if (host.contains('persiantoolbox')) {
        return GoldQuoteParser.fromPersianToolbox(body);
      }
      return GoldQuoteParser.fromAny(body);
    } catch (_) {
      return null;
    }
  }
}
