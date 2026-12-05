import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' as ast;
import 'package:flutter/painting.dart';
import 'package:html/dom.dart';
import 'local_image_layout.dart';
import 'reader_block_spacing.dart';

/// A book-supplied full-bleed page background, read from the chapter `<body>`
/// element only. Only the raw CSS values are returned: the importer resolves
/// the image URL against the book archive (never a `res:///` or `file:///`
/// path, and never a copied publisher asset). Nothing here paints anything.
class EpubFullBleedBackground {
  const EpubFullBleedBackground({this.imageUrl, this.color});
  /// Raw `url(...)` value from the book CSS, unresolved. Null when the page
  /// only sets a colour.
  final String? imageUrl;
  /// Parsed `background-color` fallback the book pairs with the art.
  final Color? color;
}

/// Body classes the Duokan template uses for full-bleed pages: volume title,
/// introduction / setting pages, back cover, song page. The list is exemplary
/// (`body` class names vary by publisher); any body background image counts
/// as a full-bleed signal on its own.
const epubFullBleedBodyClasses = {
  'vol',
  'zhizuosm',
  'zhizuosm2',
  'jieshao',
  'qmpfengdi',
  'musicbeijing',
};

String? _cssBackgroundUrl(String? value) {
  final text = value?.trim();
  if (text == null || text.isEmpty || text.toLowerCase() == 'none') {
    return null;
  }
  // The URL path itself is case-sensitive; only the `url()` wrapper is not.
  final match = RegExp(
    "^url\\(\\s*['\"]?(.*?)['\"]?\\s*\\)\$",
    caseSensitive: false,
  ).firstMatch(text);
  final url = match?.group(1)?.trim();
  return url == null || url.isEmpty ? null : url;
}

Color? _cssBackgroundColor(String? value) {
  final text = value?.trim().toLowerCase();
  if (text == null ||
      text.isEmpty ||
      text == 'none' ||
      text == 'transparent') {
    return null;
  }
  final match = RegExp(r'^#([0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$')
      .firstMatch(text);
  if (match == null) return null;
  final hex = match.group(1)!;
  int channel(String pair) => int.parse(pair, radix: 16);
  if (hex.length == 3) {
    final r = hex[0] * 2, g = hex[1] * 2, b = hex[2] * 2;
    return Color(0xFF000000 | channel(r) << 16 | channel(g) << 8 | channel(b));
  }
  if (hex.length == 6) {
    return Color(
      0xFF000000 |
          channel(hex.substring(0, 2)) << 16 |
          channel(hex.substring(2, 4)) << 8 |
          channel(hex.substring(4, 6)),
    );
  }
  return Color(
    channel(hex.substring(6, 8)) << 24 |
        channel(hex.substring(0, 2)) << 16 |
        channel(hex.substring(2, 4)) << 8 |
        channel(hex.substring(4, 6)),
  );
}

/// Detect a full-bleed chapter page: the book's own `<body>` background.
/// Returns null for ordinary chapters, so the reader keeps painting the
/// user's paper and background there. A background image always counts; a
/// background colour counts only on a known full-bleed body class (or a
/// cover `epub:type`), because a bare body colour on prose is just a tint.
/// `background` shorthand is intentionally not read: the template books use
/// the longhand properties, and shorthand expansion belongs to the CSS pass.
EpubFullBleedBackground? epubFullBleedBackground(
  Document document,
  Map<Element, Map<String, String>> styles,
) {
  final body = document.body;
  if (body == null) return null;
  final style = styles[body] ?? const {};
  final image = _cssBackgroundUrl(style['background-image']);
  final color = _cssBackgroundColor(style['background-color']);
  final classes = body.classes.map((name) => name.toLowerCase()).toSet();
  final epubType = (body.attributes['epub:type'] ?? '').toLowerCase();
  final fullBleedPage =
      classes.intersection(epubFullBleedBodyClasses).isNotEmpty ||
      epubType.split(RegExp(r'\s+')).contains('cover');
  if (image == null && !(fullBleedPage && color != null)) return null;
  return EpubFullBleedBackground(imageUrl: image, color: color);
}

/// Only image dimensions are carried into the text reader, not a second HTML
/// renderer. csslib and html handle declarations and matching selectors.
/// Layouts for a precomputed style map: single-image figures get the 75%
/// default without re-parsing the stylesheets.
Map<Element, LocalImageLayout> epubImageLayouts(
  Document document,
  Map<Element, Map<String, String>> styles,
) => {
  for (final image in document.querySelectorAll('img, image'))
    image: _singleImageDefault(
      image,
      LocalImageLayout.fromProperties(styles[image] ?? {}),
    ),
};

Map<Element, LocalImageLayout> epubImageStyles(
  Document document,
  String? Function(String) readStylesheet,
) {
  final properties = epubStyleProperties(document, readStylesheet);
  return epubImageLayouts(document, properties);
}

/// A lone figure image with no width of its own renders at 75% of the column
/// and centred (the Duokan `.duokan-image-single` rule). Images that already
/// carry a width, and images inside a multi-image figure, are untouched.
LocalImageLayout _singleImageDefault(
  Element image,
  LocalImageLayout layout,
) {
  final parent = image.parent;
  final duokanSingle =
      image.classes.contains('duokan-image-single') ||
      (parent?.classes.contains('duokan-image-single') ?? false);
  final loneFigure =
      parent?.localName == 'figure' &&
      parent!.querySelectorAll('img, image').length == 1;
  return duokanSingle || loneFigure
      ? layout.withSingleImageDefault()
      : layout;
}

Map<Element, Map<String, String>> epubStyleProperties(
  Document document,
  String? Function(String) readStylesheet,
) {
  const supportedProperties = {
    'width',
    'height',
    'max-width',
    'max-height',
    'text-align',
    'writing-mode',
    '-epub-writing-mode',
    'font-weight',
    'font-style',
    'text-decoration',
    'opacity',
    'display',
    'background-image',
    'background-color',
    'break-before',
    'break-after',
    'page-break-before',
    'page-break-after',
    'margin',
    'margin-top',
    'margin-right',
    'margin-bottom',
    'margin-left',
    'margin-block',
    'margin-block-start',
    'margin-block-end',
    'padding',
    'padding-top',
    'padding-right',
    'padding-bottom',
    'padding-left',
    'padding-block',
    'padding-block-start',
    'padding-block-end',
  };
  final images = document.querySelectorAll('*');
  final values =
      <Element, Map<String, ({String value, bool important, int specificity})>>{
        for (final image in images)
          image: {
            for (final name in ['width', 'height'])
              if (image.attributes[name] case final value?)
                name: (value: value, important: false, specificity: -1),
          },
      };
  void apply(Element image, ast.DeclarationGroup group, int specificity) {
    for (final declaration in group.declarations.whereType<ast.Declaration>()) {
      final name = declaration.property.toLowerCase();
      if (!supportedProperties.contains(name)) {
        continue;
      }
      final expression = declaration.expression;
      if (expression == null) continue;
      final printer = ast.CssPrinter();
      expression.visit(printer);
      final value = printer.toString().trim().toLowerCase();
      if ((['width', 'height', 'max-width', 'max-height'].contains(name) &&
          value != 'auto' &&
          value != 'none' &&
          LocalImageLayout.length(value) == null)) {
        continue;
      }
      final expanded = <String, String>{};
      if (name == 'margin' || name == 'padding') {
        final parts = value.split(RegExp(r'\s+'));
        if (parts.isEmpty ||
            parts.length > 4 ||
            parts.any(
              (p) =>
                  ReaderBlockSpacing.length(p) == null &&
                  !(name == 'margin' && p == 'auto'),
            )) {
          continue;
        }
        expanded.addAll({
          '$name-top': parts[0],
          '$name-right': parts.length > 1 ? parts[1] : parts[0],
          '$name-bottom': parts.length > 2 ? parts[2] : parts[0],
          '$name-left': parts.length > 3
              ? parts[3]
              : parts.length > 1
              ? parts[1]
              : parts[0],
        });
      } else if (name == 'margin-block' || name == 'padding-block') {
        final parts = value.split(RegExp(r'\s+'));
        if (parts.isEmpty ||
            parts.length > 2 ||
            parts.any((p) => ReaderBlockSpacing.length(p) == null)) {
          continue;
        }
        expanded.addAll({'$name-start': parts.first, '$name-end': parts.last});
      } else {
        expanded[name] = value;
      }
      for (final entry in expanded.entries) {
        final old = values[image]![entry.key];
        if (old != null &&
            (old.important && !declaration.important ||
                old.important == declaration.important &&
                    old.specificity > specificity)) {
          continue;
        }
        values[image]![entry.key] = (
          value: entry.value,
          important: declaration.important,
          specificity: specificity,
        );
      }
    }
  }

  for (final source in document.querySelectorAll(
    'style, link[rel~="stylesheet"]',
  )) {
    final text = source.localName == 'style'
        ? source.text
        : readStylesheet(source.attributes['href'] ?? '');
    if (text == null || text.isEmpty) continue;
    for (final rule in _styleRules(text, supportedProperties)) {
      if (!rule.declarationGroup.declarations.whereType<ast.Declaration>().any(
        (d) => supportedProperties.contains(d.property.toLowerCase()),
      )) {
        continue;
      }
      for (final selector
          in rule.selectorGroup?.selectors ?? <ast.Selector>[]) {
        final query = selector.span?.text;
        if (query == null) continue;
        final specificity = selector.simpleSelectorSequences.fold<int>(
          0,
          (sum, s) =>
              sum +
              switch (s.simpleSelector) {
                ast.IdSelector() => 1000000,
                ast.ClassSelector() ||
                ast.AttributeSelector() ||
                ast.PseudoClassSelector() => 1000,
                ast.ElementSelector() => 1,
                _ => 0,
              },
        );
        try {
          for (final image
              in document.querySelectorAll(query).where(values.containsKey)) {
            apply(image, rule.declarationGroup, specificity);
          }
        } on FormatException {
          /* An unsupported selector does not discard the chapter. */
        } on UnimplementedError {
          // html's selector evaluator throws this for valid CSS it cannot
          // match, such as :hover, :target, :nth-of-type and ::marker.
          // Keep processing the remaining selectors and declarations.
        }
      }
    }
  }
  for (final image in images) {
    final inline = image.attributes['style'];
    if (inline == null) continue;
    for (final rule in _styleRules('img{$inline}', supportedProperties)) {
      apply(image, rule.declarationGroup, 1000000000);
    }
  }
  return {
    for (final image in images)
      image: values[image]!.map((key, value) => MapEntry(key, value.value)),
  };
}

/// A malformed optional declaration must not make the complete book unreadable.
/// csslib currently throws a TypeError for an empty hex color (`color: #;`).
/// Recover only that stylesheet, keeping valid rules and supported declarations
/// in their authored order instead of dropping all its layout information.
Iterable<ast.RuleSet> _styleRules(String text, Set<String> supported) sync* {
  List<ast.RuleSet>? parse(String source) {
    try {
      return css.parse(source).topLevels.whereType<ast.RuleSet>().toList();
    } on TypeError {
      return null;
    } on FormatException {
      return null;
    }
  }

  final whole = parse(text);
  if (whole != null) {
    yield* whole;
    return;
  }
  var start = 0, open = -1;
  for (final boundary in _cssBoundaries(text)) {
    if (boundary.character == '{') {
      open = boundary.offset;
    } else if (boundary.character == ';') {
      start = boundary.offset + 1;
    } else if (open >= start) {
      final end = boundary.offset;
      final rule = parse(text.substring(start, end + 1));
      if (rule != null) {
        yield* rule;
      } else {
        final selector = text.substring(start, open);
        final body = text.substring(open + 1, end);
        var declarationStart = 0;
        final ends = [
          for (final part in _cssBoundaries(body))
            if (part.character == ';') part.offset,
          body.length,
        ];
        for (final declarationEnd in ends) {
          final declaration = body.substring(declarationStart, declarationEnd);
          declarationStart = declarationEnd + 1;
          // Unsupported properties never affect the reader. Do not send their
          // malformed values back through the parser while recovering a rule.
          final property = declaration
              .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
              .split(':')
              .first
              .trim()
              .toLowerCase();
          if (supported.contains(property)) {
            yield* parse('$selector{$declaration}') ?? const <ast.RuleSet>[];
          }
        }
      }
      start = end + 1;
      open = -1;
    }
  }
}

/// Separators inside strings, comments, functions and nested blocks are data,
/// not recovery boundaries (for example a data URL or quoted font name).
Iterable<({int offset, String character})> _cssBoundaries(String text) sync* {
  var quote = 0, round = 0, square = 0, braces = 0;
  for (var i = 0; i < text.length; i++) {
    final code = text.codeUnitAt(i);
    if (quote != 0) {
      if (code == 92) {
        i++;
      } else if (code == quote) {
        quote = 0;
      }
      continue;
    }
    if (code == 47 && i + 1 < text.length && text.codeUnitAt(i + 1) == 42) {
      final end = text.indexOf('*/', i + 2);
      if (end < 0) return;
      i = end + 1;
      continue;
    }
    if (code == 34 || code == 39) {
      quote = code;
      continue;
    }
    if (code == 92) {
      i++;
      continue;
    }
    if (code == 40) round++;
    if (code == 41 && round > 0) round--;
    if (code == 91) square++;
    if (code == 93 && square > 0) square--;
    if (round != 0 || square != 0) continue;
    if (code == 123) {
      if (braces == 0) yield (offset: i, character: '{');
      braces++;
    } else if (code == 125 && braces > 0) {
      braces--;
      if (braces == 0) yield (offset: i, character: '}');
    } else if (code == 59 && braces == 0) {
      yield (offset: i, character: ';');
    }
  }
}
