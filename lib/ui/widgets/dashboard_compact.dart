import 'package:flutter/material.dart';
import 'package:invest/domain/utils/money.dart';
import 'package:invest/ui/theme/app_theme.dart';
import 'package:invest/ui/widgets/dashboard_kit.dart';

/// Shared card chrome for the dashboard sections.
class CompactCard extends StatelessWidget {
  const CompactCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.border),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Signed compact toman with the sign kept left of the number.
String signedToman(double v) => faSigned(formatCompactToman(v, showSign: true));
String signedPct(double v) => faSigned(formatPct(v));

/// Last refresh + pull hint at the bottom of the dashboard list.
class LastUpdatedLine extends StatelessWidget {
  const LastUpdatedLine({super.key, required this.at});

  final DateTime? at;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('cd-updated'),
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.south_rounded, size: 14, color: AppTheme.muted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              '${at == null ? 'هنوز بروزرسانی نشده' : 'آخرین بروزرسانی ${agoFa(at!)}'} · برای بروزرسانی بکشید',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: mutedStyle(11),
            ),
          ),
        ],
      ),
    );
  }
}
