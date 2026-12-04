import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:invest/ui/widgets/dashboard_sections.dart';

Future<Color?> _checkColor(WidgetTester t, double amount) async {
  await t.pumpWidget(MaterialApp(
    home: Scaffold(
      body: DashPwoSection(
        view: PwoMonthView(year: 1405, month: 8, total: amount, target: 100),
      ),
    ),
  ));
  return t.widget<Icon>(find.byKey(const ValueKey('dash-pwo-check'))).color;
}

void main() {
  testWidgets('dashboard PWO: check icon green within, red above', (t) async {
    expect(await _checkColor(t, 80), AppTheme.positive);
    expect(await _checkColor(t, 100), AppTheme.positive);
    expect(await _checkColor(t, 130), AppTheme.negative);
    final bar = t.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 1.0);
    expect(bar.color, AppTheme.negative);
    expect(find.textContaining('بالای هدف'), findsOneWidget);
    expect(find.text('ماه‌های در محدودهٔ هدف'), findsNothing);
  });
}
