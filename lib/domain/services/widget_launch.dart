import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

/// Tap target for both price widgets. Host `index` opens «شاخص».
const indexWidgetUri = 'invest://index';

bool isIndexWidgetLaunch(Uri? uri) {
  if (uri == null) return false;
  return uri.scheme == 'invest' && uri.host == 'index';
}

/// Widget taps observed before the home shell exists (lock screen, cold start).
class WidgetLaunchSignal {
  WidgetLaunchSignal._();

  static final pending = ValueNotifier<Uri?>(null);
  static bool _attached = false;

  static Future<void> attach() async {
    if (_attached) return;
    _attached = true;
    try {
      final initial = await HomeWidget.initiallyLaunchedFromHomeWidget();
      if (isIndexWidgetLaunch(initial)) pending.value = initial;
    } catch (e, st) {
      debugPrint('Invest widget launch: $e\n$st');
    }
    try {
      HomeWidget.widgetClicked.listen((uri) {
        if (isIndexWidgetLaunch(uri)) pending.value = uri;
      }, onError: (Object e, StackTrace st) {
        debugPrint('Invest widget click: $e\n$st');
      });
    } catch (e, st) {
      debugPrint('Invest widget click: $e\n$st');
    }
  }
}
