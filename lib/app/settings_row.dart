import 'package:flutter/material.dart';

import 'panel_look.dart';
import 'sis_markdown.dart';
import 'theme.dart';

/// The one settings row: icon, name, optional value, arrow. Tighter padding
/// than a ListTile, same text size.
class SisSettingsRow extends StatelessWidget {
  const SisSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.subtitle,
    this.fullSubtitle = false,
    this.markdownSubtitle = false,
    this.onTap,
    this.onLongPress,
    this.iconColor,
    this.valueColor,
    this.valueStyle,
    this.trailing,
    this.showArrow = true,
  });

  final IconData icon;
  final String title;
  final String? value;
  final String? subtitle;

  /// When true the subtitle is drawn as markdown (full length, muted colour).
  final bool markdownSubtitle;

  /// When true the subtitle is not cut and uses bodyMedium.
  final bool fullSubtitle;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? iconColor;

  /// Colour of [value]; null = muted.
  final Color? valueColor;

  /// Format of [value]; null = the title's.
  final TextStyle? valueStyle;

  /// Drawn before the arrow, after [value].
  final Widget? trailing;
  final bool showArrow;

  @override
  Widget build(BuildContext context) {
    final t = SisBrand.of(context);
    final style = Theme.of(context).textTheme.bodyLarge;
    final space = Theme.of(context).extension<PanelSpace>();
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(SisTokens.settingsRowRadius),
        onTap: onTap,
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: space?.rowMinHeight ?? 48),
          child: Padding(
            padding:
                (subtitle == null
                    ? space?.rowPadding
                    : space?.twoLineRowPadding) ??
                SisTokens.settingsRowPadding,
            child: Row(
              children: [
                Icon(icon, color: iconColor ?? (t.newLook ? t.brand : t.muted)),
                const SizedBox(width: 16),
                Expanded(
                  child: subtitle == null
                      ? Text(title, style: style)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: style),
                            markdownSubtitle
                                ? SisMarkdown(subtitle!, color: t.muted)
                                : Text(
                                    subtitle!,
                                    maxLines: fullSubtitle ? null : 2,
                                    overflow: fullSubtitle
                                        ? TextOverflow.clip
                                        : TextOverflow.ellipsis,
                                    style:
                                        (fullSubtitle
                                                ? Theme.of(context)
                                                      .textTheme
                                                      .bodyMedium
                                                : Theme.of(context)
                                                      .textTheme
                                                      .bodySmall)
                                            ?.copyWith(color: t.muted),
                                  ),
                          ],
                        ),
                ),
                if (value != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.sizeOf(context).width * 0.5,
                    ),
                    child: Text(
                      value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (valueStyle ?? style)?.copyWith(
                        color: valueColor ?? t.muted,
                      ),
                    ),
                  ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                if (showArrow) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, color: t.muted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
