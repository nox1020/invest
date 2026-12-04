import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:invest/data/bank_sms_store.dart';
import 'package:invest/data/biz_store.dart';
import 'package:invest/data/pwo_store.dart';
import 'package:invest/data/write_queue.dart';
import 'package:invest/domain/services/bank_sms_parser.dart';
import 'package:invest/domain/services/pwo_ledger.dart';
import 'package:invest/domain/utils/dates.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:invest/state/app_state.dart';
import 'package:invest/ui/pages/biz_page.dart' show ensureBizReady;
import 'package:invest/ui/pages/permissions_page.dart';
import 'package:invest/ui/pages/pwo_page.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:invest/ui/widgets/dashboard_compact.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';
import 'package:provider/provider.dart';

enum BankSmsTarget { personal, system }

/// Short user-facing text; platform/stack details go to the diagnostics line.
String bankSmsFriendlyError(Object e) {
  if (e is ArgumentError || e is StateError) {
    return e
        .toString()
        .replaceFirst('Invalid argument(s): ', '')
        .replaceFirst('Bad state: ', '');
  }
  var m = e.toString().replaceAll(RegExp(r'\s+'), ' ');
  final first =
      RegExp(r'[A-Za-z_.]*(Exception|Error)[A-Za-z_.]*').firstMatch(m);
  final kind = 'save: ${first?.group(0) ?? e.runtimeType}';
  BankSmsStore.instance.lastError =
      kind.length > 120 ? kind.substring(0, 120) : kind;
  if (m.length > 80 || m.contains('Exception') || m.contains('Error')) {
    return 'ثبت انجام نشد؛ دوباره تلاش کنید. (جزئیات در تنظیمات › پیامک بانک)';
  }
  return m;
}

String _when(DateTime d) {
  final j = BankSmsItem(fp: '', bank: '', toman: 0, at: d).jalali;
  String two(int v) => v.toString().padLeft(2, '0');
  return fa(
      '${j.year}/${two(j.month)}/${two(j.day)} · ${two(d.hour)}:${two(d.minute)}');
}

/// Same SMS amount already recorded nearby (manual entry) → warn.
String? bankSmsDuplicateHint(
    BankSmsItem it, BankSmsTarget target, AppState? app, PwoStore pwo) {
  if (target == BankSmsTarget.personal) {
    final j = it.jalali;
    final txs =
        pwo.ledger.months[pwoMonthKey(j.year, j.month)]?.txs ?? const <PwoTx>[];
    if (txs.any((t) => (t.amount - it.toman).abs() < 1)) {
      return 'برداشتی با همین مبلغ در این ماه ثبت شده؛ احتمالاً تکراری است.';
    }
    return null;
  }
  for (final w in app?.withdrawals ?? const []) {
    if ((w.amount - it.toman).abs() >= 1) continue;
    final iso = tryNormalizeToIso(w.createdAt);
    if (iso == null) {
      return 'برداشتی با همین مبلغ قبلاً ثبت شده؛ احتمالاً تکراری است.';
    }
    final d = parseIsoDate(iso);
    if (d.difference(it.at).inHours.abs() <= 36) {
      return 'برداشتی با همین مبلغ در همین روزها ثبت شده؛ احتمالاً تکراری است.';
    }
  }
  return null;
}

/// Any recorded withdrawal (PWO single tx or system) carrying [tag].
bool bankSmsIsRecorded(String tag, AppState? app, PwoStore pwo) {
  for (final m in pwo.ledger.months.values) {
    if (m.txs.any((t) => t.note.contains(tag))) return true;
  }
  for (final w in app?.withdrawals ?? const []) {
    if (w.note.contains(tag)) return true;
  }
  for (final m in BizStore.instance.snap.months) {
    if (m.note.contains(tag)) return true; // recorded as advertising
  }
  return false;
}

/// Prefilled one-tap confirm. Returns true when recorded.
Future<bool> showBankSmsConfirm(BuildContext context, BankSmsItem it) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: AppTheme.card,
    builder: (_) => Directionality(
        textDirection: TextDirection.rtl, child: BankSmsConfirmSheet(item: it)),
  );
  return r == true;
}

class BankSmsConfirmSheet extends StatefulWidget {
  const BankSmsConfirmSheet({super.key, required this.item, this.pwo});
  final BankSmsItem item;
  final PwoStore? pwo;

  @override
  State<BankSmsConfirmSheet> createState() => _BankSmsConfirmSheetState();
}

class _BankSmsConfirmSheetState extends State<BankSmsConfirmSheet> {
  late final PwoStore _pwo = widget.pwo ?? PwoStore.instance;
  var _target = BankSmsTarget.personal;

  /// Under «سیستم»: record as an advertising cost (monthly table) instead
  /// of a system withdrawal. Never both.
  bool _ads = false;
  String? _person;
  late final _amount =
      TextEditingController(text: widget.item.toman.toStringAsFixed(0));
  late final _note = TextEditingController(text: widget.item.note);
  bool _busy = false;
  String? _error;

  AppState? get _app {
    try {
      return Provider.of<AppState>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await ensurePwoReady(context, _pwo, refresh: false);
      } catch (_) {}
      if (mounted) setState(_pickPerson);
    });
    _pickPerson();
  }

  void _pickPerson() {
    final people = _pwo.ledger.activePeople;
    if (_person != null && people.any((p) => p.id == _person)) return;
    final card = widget.item.card;
    final mapped = card == null ? null : BankSmsStore.instance.cardPerson[card];
    _person = (mapped != null && people.any((p) => p.id == mapped))
        ? mapped
        : (people.isNotEmpty ? people.first.id : null);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _reject() async {
    await BankSmsStore.instance.markHandled(widget.item.fp);
    if (mounted) Navigator.of(context).pop(false);
  }

  Future<void> _save() async {
    if (_busy) return;
    final v =
        double.tryParse(normalizeSmsText(_amount.text).replaceAll(',', ''));
    if (v == null || v <= 0) {
      setState(() => _error = 'مبلغ نامعتبر است.');
      return;
    }
    final it = widget.item;
    if (bankSmsIsRecorded(it.tag, _app, _pwo)) {
      await BankSmsStore.instance.markHandled(it.fp, status: 'recorded');
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
          content: Text('این پیامک قبلاً ثبت شده بود؛ دوباره ثبت نشد.')));
      Navigator.of(context).pop(false);
      return;
    }
    var base = _note.text.trim();
    if (base.length > 180) base = base.substring(0, 180);
    final note = '$base ${it.tag}'.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_target == BankSmsTarget.personal) {
        if (_person == null) {
          throw ArgumentError(
              'اول در صفحهٔ PWO برداشت‌کننده‌ها را تعریف کنید.');
        }
        final j = it.jalali;
        try {
          await _pwo.addTx(j.year, j.month, _person!, v.roundToDouble(),
              note: note, idempotencyKey: it.idempotencyKey);
        } on WriteQueuedException {
          // Queued with the same key: will be sent once when online.
        }
        if (it.card != null) {
          await BankSmsStore.instance.setCardPerson(it.card!, _person);
        }
      } else if (_ads) {
        // Same path as the dashboard «ثبت مبلغ تبلیغات» shortcut.
        final biz = BizStore.instance;
        if (!biz.loaded || biz.account == null) {
          await ensureBizReady(context, biz);
        }
        final j = it.jalali;
        String two(int v) => v.toString().padLeft(2, '0');
        try {
          await biz.addAds(j.year, j.month, v.roundToDouble(),
              date: '${j.year}/${two(j.month)}/${two(j.day)}', note: note);
        } on WriteQueuedException {
          // Saved offline; sent once when online.
        }
      } else {
        final app = _app;
        if (app == null || !app.canMutate) {
          throw StateError('برای ثبت برداشت سیستم وارد حساب شوید.');
        }
        await app.recordWithdrawal(
            amount: v.roundToDouble(), note: note, createdAt: toIsoDate(it.at));
      }
      await BankSmsStore.instance.markHandled(it.fp,
          status: 'saved',
          target: _target == BankSmsTarget.personal
              ? 'personal'
              : (_ads ? 'ads' : 'system'));
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          content: Text(_target == BankSmsTarget.system && _ads
              ? 'در مبلغ تبلیغات ثبت شد'
              : 'برداشت ثبت شد')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = bankSmsFriendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final people = _pwo.ledger.activePeople;
    final dup = _target == BankSmsTarget.system && _ads
        ? null
        : bankSmsDuplicateHint(it, _target, _app, _pwo);
    final mq = MediaQuery.of(context);
    // Buttons sit in a fixed bar above the navigation bar and the keyboard;
    // only the fields above them scroll.
    return Padding(
      key: const ValueKey('sms-confirm'),
      padding: EdgeInsets.fromLTRB(
          16, 0, 16, 12 + mq.viewInsets.bottom + mq.viewPadding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    const Icon(Icons.sms_rounded, color: AppTheme.negative),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('ثبت برداشت از پیامک بانک',
                          style: Theme.of(context).textTheme.titleMedium),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text('${it.bank} · ${_when(it.at)}', style: mutedStyle(12)),
                  const SizedBox(height: 8),
                  Text(
                    '−${formatMoney(it.toman)}',
                    key: const ValueKey('sms-amount-label'),
                    style: const TextStyle(
                        color: AppTheme.negative,
                        fontSize: 22,
                        fontWeight: FontWeight.w800),
                  ),
                  if (it.balanceToman != null)
                    Text('مانده: ${formatMoney(it.balanceToman!)}',
                        style: mutedStyle(12)),
                  if (it.lowConfidence)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text('مبلغ با اطمینان کم خوانده شد؛ بررسی کنید.',
                          style: TextStyle(color: Colors.orange, fontSize: 12)),
                    ),
                  const SizedBox(height: 12),
                  SegmentedButton<BankSmsTarget>(
                    key: const ValueKey('sms-target'),
                    segments: const [
                      ButtonSegment(
                          value: BankSmsTarget.personal,
                          label: Text('شخصی'),
                          icon: Icon(Icons.person_rounded)),
                      ButtonSegment(
                          value: BankSmsTarget.system,
                          label: Text('سیستم'),
                          icon: Icon(Icons.account_balance_rounded)),
                    ],
                    selected: {_target},
                    onSelectionChanged: (s) =>
                        setState(() => _target = s.first),
                  ),
                  if (_target == BankSmsTarget.system) ...[
                    const SizedBox(height: 8),
                    SegmentedButton<bool>(
                      key: const ValueKey('sms-system-kind'),
                      segments: const [
                        ButtonSegment(
                            value: false,
                            label: Text('برداشت سیستم'),
                            icon: Icon(Icons.payments_rounded)),
                        ButtonSegment(
                            value: true,
                            label: Text('تبلیغات'),
                            icon: Icon(Icons.campaign_rounded)),
                      ],
                      selected: {_ads},
                      onSelectionChanged: (s) => setState(() => _ads = s.first),
                    ),
                    if (_ads)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                            'در «ثبت مبلغ تبلیغات» ماه ${pwoMonthNames[it.jalali.month - 1]} ${fa('${it.jalali.year}')} جدول ماهانه ثبت می‌شود (نه برداشت).',
                            key: const ValueKey('sms-ads-hint'),
                            style: mutedStyle(12)),
                      ),
                  ],
                  const SizedBox(height: 8),
                  if (_target == BankSmsTarget.personal)
                    DropdownButtonFormField<String>(
                      key: const ValueKey('sms-person'),
                      isExpanded: true,
                      initialValue: _person,
                      decoration: InputDecoration(
                          labelText:
                              'برداشت‌کننده · ${pwoMonthNames[it.jalali.month - 1]} ${fa('${it.jalali.year}')}'),
                      items: [
                        for (final p in people)
                          DropdownMenuItem(value: p.id, child: Text(p.name)),
                      ],
                      onChanged: (v) => setState(() => _person = v),
                    ),
                  TextField(
                    key: const ValueKey('sms-amount'),
                    controller: _amount,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9۰-۹٠-٩,]'))
                    ],
                    decoration:
                        const InputDecoration(labelText: 'مبلغ (تومان)'),
                  ),
                  TextField(
                    key: const ValueKey('sms-note'),
                    controller: _note,
                    maxLength: 200,
                    decoration: const InputDecoration(labelText: 'توضیح'),
                  ),
                  if (dup != null)
                    Container(
                      key: const ValueKey('sms-dup'),
                      padding: const EdgeInsets.all(8),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: Colors.orange.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(children: [
                        const Icon(Icons.warning_amber_rounded,
                            color: Colors.orange, size: 18),
                        const SizedBox(width: 6),
                        Expanded(
                            child: Text(dup,
                                style: const TextStyle(fontSize: 12))),
                      ]),
                    ),
                  if (_error != null)
                    Text(_error!,
                        style: const TextStyle(color: AppTheme.negative)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(key: const ValueKey('sms-actions'), children: [
            TextButton(
              key: const ValueKey('sms-reject'),
              style: TextButton.styleFrom(foregroundColor: Colors.white70),
              onPressed: _busy ? null : _reject,
              child: const Text('رد'),
            ),
            const Spacer(),
            FilledButton.icon(
              key: const ValueKey('sms-save'),
              style: FilledButton.styleFrom(backgroundColor: AppTheme.negative),
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.check_rounded),
              label: const Text('ثبت'),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Dashboard card «برداشت‌های بانکی جدید».
class BankSmsCard extends StatelessWidget {
  const BankSmsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final store = BankSmsStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (!store.enabled || store.pending.isEmpty) {
          return const SizedBox.shrink();
        }
        return CompactCard(
          key: const ValueKey('bank-sms-card'),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                const Icon(Icons.sms_rounded, color: AppTheme.negative, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('برداشت‌های بانکی جدید',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: AppTheme.text,
                          fontWeight: FontWeight.w800,
                          fontSize: 15)),
                ),
                Text(fa('${store.pending.length} مورد'), style: mutedStyle(12)),
              ]),
              const SizedBox(height: 4),
              for (final it in store.pending.take(5))
                InkWell(
                  key: ValueKey('bank-sms-${it.fp}'),
                  onTap: () => showBankSmsConfirm(context, it),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('−${formatMoney(it.toman)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: AppTheme.negative,
                                      fontWeight: FontWeight.w800)),
                              Text('${it.bank} · ${_when(it.at)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: mutedStyle(11)),
                            ],
                          ),
                        ),
                        const Text('ثبت',
                            style: TextStyle(
                                color: AppTheme.negative,
                                fontWeight: FontWeight.w800)),
                      ]),
                    ),
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  key: const ValueKey('bank-sms-open-page'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.positive,
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  onPressed: () => openBankSmsPage(context),
                  child: const Text('خواندن پیامک‌ها'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Wraps the home shell: syncs on open/resume and pops the confirm sheet for
/// an SMS that just arrived (foreground) or a tapped notification.
class BankSmsWatcher extends StatefulWidget {
  const BankSmsWatcher({super.key, required this.child});
  final Widget child;

  @override
  State<BankSmsWatcher> createState() => _BankSmsWatcherState();
}

class _BankSmsWatcherState extends State<BankSmsWatcher>
    with WidgetsBindingObserver {
  StreamSubscription<BankSmsItem>? _sub;
  final _queue = <BankSmsItem>[];
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final s = BankSmsStore.instance;
    BankSmsStore.recordedLookup = (tag) {
      AppState? app;
      try {
        app = Provider.of<AppState>(context, listen: false);
      } catch (_) {}
      return bankSmsIsRecorded(tag, app, PwoStore.instance);
    };
    _sub = s.arrivals.listen(_pop);
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeShowPermissionsOnboarding(context);
    });
  }

  Future<void> _sync() async {
    final items = await BankSmsStore.instance.syncOnOpen();
    for (final it in items) {
      _pop(it);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  void _pop(BankSmsItem it) {
    if (_queue.any((x) => x.fp == it.fp)) return;
    _queue.add(it);
    _drain();
  }

  Future<void> _drain() async {
    if (_showing || !mounted) return;
    _showing = true;
    while (_queue.isNotEmpty && mounted) {
      final it = _queue.removeAt(0);
      if (BankSmsStore.instance.isHandled(it.fp)) continue;
      await showBankSmsConfirm(context, it);
    }
    _showing = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    BankSmsStore.recordedLookup = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Settings: opt-in switch, permissions and the Android 13+ guide.
Future<void> showBankSmsSettings(BuildContext context) => showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: AppTheme.card,
      builder: (_) => const Directionality(
          textDirection: TextDirection.rtl, child: BankSmsSettingsSheet()),
    );

class BankSmsSettingsSheet extends StatefulWidget {
  const BankSmsSettingsSheet({super.key});

  @override
  State<BankSmsSettingsSheet> createState() => _BankSmsSettingsSheetState();
}

class _BankSmsSettingsSheetState extends State<BankSmsSettingsSheet>
    with WidgetsBindingObserver {
  final store = BankSmsStore.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.recheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) store.recheck();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _toggle(bool v) async {
    try {
      if (v) {
        await store.tryEnable();
      } else {
        await store.disable();
      }
    } catch (e) {
      store.lastError = 'toggle: ${e.runtimeType}';
    }
    await store.refreshCaps();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.caps;
        Widget row(bool ok, String t) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Icon(
                    (c.unknown || !c.supported)
                        ? Icons.help_rounded
                        : ok
                            ? Icons.check_circle_rounded
                            : Icons.cancel_rounded,
                    size: 18,
                    color: (c.unknown || !c.supported)
                        ? Colors.orange
                        : ok
                            ? AppTheme.positive
                            : AppTheme.negative),
                const SizedBox(width: 6),
                Expanded(child: Text(t, style: const TextStyle(fontSize: 13))),
              ]),
            );
        final mq = MediaQuery.of(context);
        final bottom = 16 + mq.viewPadding.bottom + mq.viewInsets.bottom;
        final needGuide = c.denied;
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, bottom),
          child: SingleChildScrollView(
            child: Column(
              key: const ValueKey('bank-sms-settings'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  key: const ValueKey('bank-sms-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('خواندن خودکار پیامک‌های برداشت بانکی'),
                  subtitle: const Text(
                      'متن پیامک فقط روی همین گوشی خوانده می‌شود و جایی ارسال نمی‌شود؛ فقط برداشتی که تأیید کنید ثبت می‌شود.',
                      style: TextStyle(fontSize: 12)),
                  value: store.enabled,
                  onChanged: _toggle,
                ),
                const Divider(),
                if (!store.capsChecked)
                  const Padding(
                    key: ValueKey('bank-sms-checking'),
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2)),
                      SizedBox(width: 8),
                      Text('در حال بررسی مجوزها…',
                          style: TextStyle(fontSize: 13)),
                    ]),
                  )
                else ...[
                  row(c.receive, 'دریافت پیامک (تشخیص لحظه‌ای)'),
                  row(c.read, 'خواندن پیامک‌ها (بررسی هنگام باز کردن برنامه)'),
                  row(c.notify, 'اعلان‌ها'),
                  row(c.fullScreen, 'نمایش پنجرهٔ تمام‌صفحه روی قفل صفحه'),
                  if (c.unknown || !c.supported)
                    Text(
                      c.supported
                          ? 'وضعیت مجوزها از اندروید خوانده نشد (${c.error}). کلید را روشن کنید؛ اگر اجازه نباشد اندروید خودش می‌پرسد.'
                          : 'بخش اندرویدی پاسخ نداد؛ وضعیت مجوزها نامشخص است.',
                      key: const ValueKey('bank-sms-unknown'),
                      style:
                          const TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                ],
                if (store.cardPerson.isNotEmpty) ...[
                  const Divider(),
                  const Text('کارت › برداشت‌کننده (برای انتخاب خودکار)',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  for (final e in store.cardPerson.entries)
                    _CardPersonRow(card: e.key, personId: e.value),
                ],
                if (store.wantEnabled && !store.enabled)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                        'پس از دادن اجازهٔ پیامک، با برگشتن به برنامه خودکار فعال می‌شود.',
                        key: ValueKey('bank-sms-waiting'),
                        style: TextStyle(fontSize: 12, color: Colors.orange)),
                  ),
                if (needGuide) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'اگر اندروید اجازهٔ پیامک را نداد (اندروید ۱۳ به بعد برای برنامه‌های نصب‌شده با APK):\n'
                    '۱. «تنظیمات برنامه» را بزنید.\n'
                    '۲. منوی سه‌نقطه بالای صفحه › «اجازه دادن به تنظیمات محدودشده».\n'
                    '۳. برگردید، «مجوزها» › «پیامک» › «اجازه دادن».\n'
                    '۴. به برنامه برگردید؛ خودکار فعال می‌شود.',
                    key: ValueKey('bank-sms-guide'),
                    style: TextStyle(fontSize: 12, height: 1.6),
                  ),
                ],
                const SizedBox(height: 8),
                const SizedBox(height: 8),
                SelectableText(
                  store.diagnostics,
                  key: const ValueKey('bank-sms-diag'),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 10, color: AppTheme.muted),
                ),
                Wrap(spacing: 8, children: [
                  FilledButton.tonal(
                    key: const ValueKey('bank-sms-page-btn'),
                    onPressed: () => openBankSmsPage(context),
                    child: const Text('صفحهٔ برداشت‌های بانکی'),
                  ),
                  if (needGuide)
                    OutlinedButton(
                      key: const ValueKey('bank-sms-app-settings'),
                      onPressed: store.openAppSettings,
                      child: const Text('تنظیمات برنامه'),
                    ),
                  if (c.supported && !c.fullScreen)
                    OutlinedButton(
                      onPressed: store.openFullScreenSettings,
                      child: const Text('اجازهٔ پنجرهٔ تمام‌صفحه'),
                    ),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CardPersonRow extends StatelessWidget {
  const _CardPersonRow({required this.card, required this.personId});
  final String card, personId;

  @override
  Widget build(BuildContext context) {
    final pwo = PwoStore.instance;
    final people = pwo.ledger.activePeople;
    return Row(children: [
      Expanded(child: Text(fa('کارت …$card'))),
      DropdownButton<String>(
        key: ValueKey('card-person-$card'),
        value: people.any((p) => p.id == personId) ? personId : null,
        hint: const Text('انتخاب'),
        items: [
          for (final p in people)
            DropdownMenuItem(value: p.id, child: Text(p.name)),
        ],
        onChanged: (v) => BankSmsStore.instance.setCardPerson(card, v),
      ),
      IconButton(
        icon: const Icon(Icons.close_rounded, size: 18),
        onPressed: () => BankSmsStore.instance.setCardPerson(card, null),
      ),
    ]);
  }
}

void openBankSmsPage(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => const BankSmsPage()));

/// «برداشت‌های بانکی»: pending (ثبت/رد), history, rescan and reset.
class BankSmsPage extends StatelessWidget {
  const BankSmsPage({super.key});

  Future<void> _rescan(BuildContext context) async {
    final store = BankSmsStore.instance;
    if (!store.enabled) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('اول «ثبت خودکار برداشت از پیامک بانک» را روشن کنید.')));
      return;
    }
    final n = await store.rescan();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            n > 0 ? fa('$n برداشت جدید پیدا شد') : 'برداشت جدیدی پیدا نشد')));
  }

  Future<void> _rejectAll(BuildContext context) async {
    final n = BankSmsStore.instance.pending.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(fa('رد همهٔ $n مورد؟')),
          content: const Text(
              'همهٔ موارد در انتظار رد می‌شوند و دیگر پیشنهاد نمی‌شوند. چیزی ثبت یا حذف نمی‌شود.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('انصراف')),
            FilledButton(
              key: const ValueKey('bank-sms-reject-all-confirm'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('رد همه'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await BankSmsStore.instance.rejectAll();
  }

  Future<void> _reset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('ریست برداشت‌های بانکی؟'),
          content: const Text(
              'فهرست در انتظار، تاریخچه، سابقهٔ پیامک‌های بررسی‌شده، کارت › برداشت‌کننده و زمان آخرین بررسی از همین گوشی پاک می‌شود تا پیامک‌ها دوباره بررسی شوند.\n\n'
              'برداشت‌هایی که قبلاً ثبت کرده‌اید پاک نمی‌شوند و روی سرور می‌مانند. ممکن است همان پیامک‌ها دوباره پیشنهاد شوند؛ مراقب ثبت تکراری باشید.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('انصراف')),
            FilledButton(
              key: const ValueKey('bank-sms-reset-confirm'),
              style: FilledButton.styleFrom(backgroundColor: AppTheme.negative),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('ریست'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await BankSmsStore.instance.reset();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('ریست شد؛ برداشت‌های ثبت‌شده دست‌نخورده ماندند.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = BankSmsStore.instance..load();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('برداشت‌های بانکی'),
          actions: [
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Tooltip(
                message: 'ریست همهٔ اطلاعات پیامک روی این گوشی',
                child: TextButton.icon(
                  key: const ValueKey('bank-sms-reset-header'),
                  style:
                      TextButton.styleFrom(foregroundColor: AppTheme.negative),
                  onPressed: () => _reset(context),
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: const Text('ریست همه',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ],
        ),
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final saved = store.history.where((d) => d.saved).length;
            return ListView(
              key: const ValueKey('bank-sms-page'),
              padding: EdgeInsets.fromLTRB(
                  16, 12, 16, 24 + MediaQuery.viewPaddingOf(context).bottom),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.sms_rounded,
                      color:
                          store.enabled ? AppTheme.positive : AppTheme.muted),
                  title: Text(store.enabled
                      ? 'خواندن خودکار پیامک: فعال'
                      : 'خواندن خودکار پیامک: خاموش'),
                  trailing: const Icon(Icons.chevron_left_rounded),
                  onTap: () => showBankSmsSettings(context),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('bank-sms-rescan'),
                  style:
                      OutlinedButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => _rescan(context),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('بررسی دوباره پیامک‌ها'),
                ),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: Text(fa('در انتظار تأیید (${store.pending.length})'),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  if (store.pending.length > 1)
                    TextButton(
                      key: const ValueKey('bank-sms-reject-all'),
                      style:
                          TextButton.styleFrom(foregroundColor: Colors.white70),
                      onPressed: () => _rejectAll(context),
                      child: const Text('رد همه'),
                    ),
                ]),
                if (store.pending.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('موردی در انتظار نیست.', style: mutedStyle(12)),
                  ),
                for (final it in store.pending)
                  Card(
                    key: ValueKey('bank-sms-pending-${it.fp}'),
                    color: AppTheme.card,
                    child: ListTile(
                      title: Text('−${formatMoney(it.toman)}',
                          style: const TextStyle(
                              color: AppTheme.negative,
                              fontWeight: FontWeight.w800)),
                      subtitle: Text('${it.bank} · ${_when(it.at)}',
                          style: mutedStyle(11)),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(
                          key: ValueKey('bank-sms-reject-${it.fp}'),
                          style: TextButton.styleFrom(
                              foregroundColor: Colors.white70),
                          onPressed: () => store.markHandled(it.fp),
                          child: const Text('رد'),
                        ),
                        FilledButton(
                          key: ValueKey('bank-sms-save-${it.fp}'),
                          style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.negative),
                          onPressed: () => showBankSmsConfirm(context, it),
                          child: const Text('ثبت'),
                        ),
                      ]),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                    fa('تاریخچه: ${store.history.length} مورد، $saved ثبت‌شده'),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                if (store.history.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('هنوز پیامکی ثبت یا رد نشده.',
                        style: mutedStyle(12)),
                  ),
                for (final d in store.history)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('−${formatMoney(d.toman)}',
                        style: TextStyle(
                            color: AppTheme.negative,
                            fontWeight: FontWeight.w700,
                            decoration:
                                d.saved ? null : TextDecoration.lineThrough)),
                    subtitle: Text('${d.bank} · ${_when(d.at)}',
                        style: mutedStyle(11)),
                    trailing: Text(
                      d.status == 'recorded'
                          ? 'قبلاً ثبت شده'
                          : d.saved
                              ? 'ثبت‌شده · ${switch (d.target) { 'system' => 'سیستم', 'ads' => 'تبلیغات', _ => 'شخصی' }}'
                              : 'رد شده',
                      style: TextStyle(
                          fontSize: 12,
                          color: d.saved ? AppTheme.positive : AppTheme.muted),
                    ),
                  ),
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  key: const ValueKey('bank-sms-reset'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.negative,
                      side: const BorderSide(color: AppTheme.negative)),
                  onPressed: () => _reset(context),
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: const Text('ریست همه'),
                ),
                const SizedBox(height: 4),
                Text(
                    'ریست فقط اطلاعات پیامک روی همین گوشی را پاک می‌کند؛ برداشت‌های ثبت‌شده حذف نمی‌شوند.',
                    style: mutedStyle(11)),
              ],
            );
          },
        ),
      ),
    );
  }
}
