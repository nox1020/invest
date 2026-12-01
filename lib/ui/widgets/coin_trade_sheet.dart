import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:invest/domain/models/asset_kind.dart';
import 'package:invest/domain/models/asset_meta.dart';
import 'package:invest/domain/models/coin_type.dart';
import 'package:invest/domain/services/coin_trade.dart';
import 'package:invest/domain/services/live_toman_price.dart';
import 'package:invest/domain/utils/dates.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:invest/state/app_state.dart';
import 'package:invest/ui/gold/gold_format.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:invest/ui/widgets/app_date_picker.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';
import 'package:invest/ui/widgets/user_error.dart';
import 'package:provider/provider.dart';

/// Buy or sell coins inside «صندوق طلا».
Future<void> showCoinTradeSheet(
  BuildContext context, {
  required bool sell,
  CoinType? initialType,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: kSheetBg,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: _CoinTradeSheet(sell: sell, initialType: initialType),
    ),
  );
}

class _CoinTradeSheet extends StatefulWidget {
  const _CoinTradeSheet({required this.sell, this.initialType});

  final bool sell;
  final CoinType? initialType;

  @override
  State<_CoinTradeSheet> createState() => _CoinTradeSheetState();
}

class _CoinTradeSheetState extends State<_CoinTradeSheet> {
  late CoinType _type;
  late String _date;
  final _count = TextEditingController(text: '1');
  final _price = TextEditingController();
  final _note = TextEditingController();
  bool _priceTouched = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType ?? CoinType.emami;
    _date = todayIso();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prefillPrice());
  }

  @override
  void dispose() {
    _count.dispose();
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  void _prefillPrice() {
    if (!mounted || _priceTouched) return;
    final state = context.read<AppState>();
    final live = _livePrice(state, _type);
    final held = state.goldFund.coins.where((h) => h.type == _type);
    final stored = held.isEmpty ? 0.0 : held.first.asset.currentPrice;
    final p = (live != null && live > 0) ? live : (stored > 0 ? stored : null);
    if (p == null) return;
    _price.text = p.round().toString();
    setState(() {});
  }

  double? _livePrice(AppState state, CoinType type) => liveTomanPriceFor(
        name: type.holdingName,
        symbol: 'COIN',
        notes: encodeAssetNotes(
          kind: AssetKind.coin,
          meta: AssetMeta(coinType: type.id),
        ),
        quotes: state.commodityIndex,
        goldTmn: state.liveGold ?? state.settings.goldTmnPerGram,
      );

  int? get _countN => parseCoinCount(_count.text);

  double? get _priceN => parseFlexibleNumber(_price.text);

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final book = state.goldFund;
    final held = book.heldCoins(_type);
    final count = _countN;
    final price = _priceN;
    final calendar = state.settings.calendar;
    final live = _livePrice(state, _type);
    String? error = _error;
    if (widget.sell) {
      if (count != null && count > held + 1e-6) {
        error = 'بیشتر از موجودی سکه است.';
      } else if (count != null && price != null) {
        error = planCoinSell(
          openLots: book.openLotsOf(_type),
          count: count,
          pricePerCoin: price,
          sellDay: _date,
        ).error;
      }
    } else if (count == null && _count.text.trim().isNotEmpty) {
      error = 'تعداد باید عدد درست و بزرگ‌تر از صفر باشد.';
    } else if (price != null && price <= 0) {
      error = 'قیمت هر سکه باید بزرگ‌تر از صفر باشد.';
    }
    final shortfall = (!widget.sell && count != null && price != null)
        ? coinBuyShortfall(count: count, price: price, cash: book.cash)
        : 0.0;
    final canSubmit = !_busy &&
        state.canMutate &&
        count != null &&
        price != null &&
        price > 0 &&
        (error == null);

    return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(14, 4, 14, 12 + gSafeBottom(context)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.sell ? 'فروش سکه' : 'خرید سکه',
                style: const TextStyle(color: AppTheme.title, fontSize: 18, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final type in CoinType.values)
                    ChoiceChip(
                      key: ValueKey('ct-type-${type.id}'),
                      label: Text(type.label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      selected: _type == type,
                      selectedColor: kGold.withValues(alpha: 0.28),
                      labelStyle: TextStyle(color: _type == type ? kGoldText : AppTheme.text),
                      onSelected: _busy
                          ? null
                          : (_) {
                              setState(() {
                                _type = type;
                                _error = null;
                                _priceTouched = false;
                              });
                              _prefillPrice();
                            },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                widget.sell
                    ? 'موجودی ${gCount(held)}'
                    : (live != null ? 'نرخ زنده ${gToman(live)} تومان' : 'نرخ زنده در دسترس نیست'),
                key: const ValueKey('ct-held'),
                style: mutedStyle(11.5, FontWeight.w700),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('ct-count'),
                controller: _count,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹٠-٩]'))],
                decoration: const InputDecoration(labelText: 'تعداد (عدد)', isDense: true),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('ct-price'),
                controller: _price,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'قیمت هر سکه (تومان)', isDense: true),
                onChanged: (_) => setState(() {
                  _priceTouched = true;
                  _error = null;
                }),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: InkWell(
                    key: const ValueKey('ct-date'),
                    onTap: _busy
                        ? null
                        : () async {
                            final iso = await pickAppDate(
                              context,
                              calendar: calendar,
                              initialIso: _date,
                              helpText: 'تاریخ معامله',
                            );
                            if (iso != null) setState(() => _date = iso);
                          },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: 'تاریخ', isDense: true),
                      child: Text(formatDisplayDate(_date, calendar), maxLines: 1, style: const TextStyle(fontSize: 13)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    key: const ValueKey('ct-note'),
                    controller: _note,
                    enabled: !_busy,
                    maxLength: 120,
                    decoration: const InputDecoration(labelText: 'یادداشت', isDense: true, counterText: ''),
                  ),
                ),
              ]),
              if (error != null) ...[
                const SizedBox(height: 8),
                GNote(error, key: const ValueKey('ct-error'), color: AppTheme.negative, icon: Icons.error_outline),
              ],
              if (!widget.sell && shortfall > 0 && error == null) ...[
                const SizedBox(height: 8),
                GNote(
                  'نقد صندوق ${gToman(shortfall)} تومان کم است. «واریز کسری و ثبت خرید» مابه‌التفاوت را اول به‌عنوان واریز ثبت می‌کند.',
                  key: const ValueKey('ct-shortfall'),
                  color: kWarn,
                  icon: Icons.warning_amber_rounded,
                ),
              ],
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.only(top: 8),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppTheme.border)),
                ),
                child: FilledButton(
                  key: shortfall > 0 ? const ValueKey('ct-gap') : const ValueKey('ct-save'),
                  style: FilledButton.styleFrom(
                    backgroundColor: kGold,
                    foregroundColor: AppTheme.bg,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: canSubmit ? () => _submit(state, gap: shortfall) : null,
                  child: Text(
                    _busy
                        ? 'در حال ثبت…'
                        : (!widget.sell && shortfall > 0)
                            ? 'واریز کسری و ثبت خرید'
                            : (widget.sell ? 'ثبت فروش' : 'ثبت خرید'),
                  ),
                ),
              ),
            ],
          ),
        );
  }

  Future<void> _submit(AppState state, {double gap = 0}) async {
    final count = _countN;
    final price = _priceN;
    if (count == null || price == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = widget.sell
          ? await state.recordCoinSell(
              type: _type,
              count: count,
              pricePerCoin: price,
              date: _date,
              note: _note.text,
            )
          : await state.recordCoinBuy(
              type: _type,
              count: count,
              pricePerCoin: price,
              date: _date,
              note: _note.text,
              gapDeposit: gap,
            );
      if (!mounted) return;
      if (result.error != null) {
        setState(() {
          _busy = false;
          _error = formatUserError(result.error!);
        });
        return;
      }
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = formatUserError(e);
      });
    }
  }
}
