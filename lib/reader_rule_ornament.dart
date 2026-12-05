import 'package:flutter/material.dart';

/// A centred scene-break ornament drawn only with rules and a character:
/// `— ✦ —`. No publisher image is copied; the glyph and the lines follow the
/// current theme, so the ornament stays readable on light and dark paper.
/// Use it for TXT scene separators and anywhere a rule paragraph carries
/// `ReaderRichParagraph.ornament`; plain `<hr>` keeps the thin `Divider`.
class ReaderRuleOrnament extends StatelessWidget {
  const ReaderRuleOrnament({super.key, this.symbol = '✦'});
  final String symbol;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 24,
    child: Row(
      children: [
        const Expanded(child: Divider(indent: 24)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            symbol,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
              height: 1,
            ),
          ),
        ),
        const Expanded(child: Divider(endIndent: 24)),
      ],
    ),
  );
}
