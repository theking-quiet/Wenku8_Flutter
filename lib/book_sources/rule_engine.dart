// 阅读 · 书源规则求值引擎（rule_engine.dart）
//
// 由网页版 sources.js v1.2.0 直译：parseRulePlan + evalRuleText /
// evalRuleList + evalCss / evalXPath / evalJsonPath / evalRegexRule，
// 以及配套的 splitCombination / splitChain / 索引后缀 / blockText。
// 函数名与行为与 sources.js 一致。
//
// Dart 侧实现选择（已在 pub.dev 核实）：
//  - CSS：html 包（pubspec 已有 ^0.15.6），querySelectorAll。
//  - XPath：xpath_selector ^3.0.2 + xpath_selector_html_parser ^3.0.1
//    （`xpath` 包 0.1.0 已 7 年未更新、Dart 3 不兼容，不能用）。
//    document.evaluate 由 HtmlElement 的 queryXPath 扩展代替。
//  - JSONPath：沿用 sources.js 的子集实现，自己写（本文件后半部分）。
//  - GBK：不在本文件，在 book_source_client.dart 用 enough_convert 的 GbkCodec。
//
// 与 sources.js 行为不一致的地方（有意为之，均已注明）：
//  - evalXPath 不支持 string() / count() / number() / boolean() 这类标量
//    XPath（xpath_selector 只返回节点），遇到会抛 UnsupportedError；
//    evalRuleText 会像 JS 一样把非 JS 错误吞掉（返回空），JS 规则错误才重抛。
//  - 以 Document 为上下文的 XPath 里，`/html/...` 会被改写成 `./...`
//    （上下文已是 <html> 元素本身）；`//…` 与 `./…` 不受影响。
//  - Dart RegExp 不认 `(?x)` / `(?U)` 行内标志：与 JS 的 translateRegex
//    一样直接丢弃（JS 也只映射 i/m/s）；含 lookbehind 等 Dart 不支持的
//    语法的正则会在求值时抛错并被 evalRuleText 吞掉（返回空）。
//  - 正则替换串里的 $1…$n 与 JS 一致；JS 专属的 $& / $' / $` 不展开。
import 'dart:convert';

import 'package:html/dom.dart' as html;
import 'package:html/parser.dart' as html_parser;
import 'package:xpath_selector/xpath_selector.dart';
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

/// 规则里遇到 @js: / <js> / <webjs> 时抛出的错误。
/// sources.js 的约定：JS 规则错误不吞（evalRuleText 会重抛），其他求值错误吞掉。
class JsRuleError implements Exception {
  const JsRuleError([this.message = 'JS 规则（@js:/<js>/webJs）不被支持：导入的规则含任意代码，本阅读器拒绝执行']);
  final String message;
  @override
  String toString() => message;
}

String _trim(String? value) => value == null ? '' : value.trim();

String normalizeText(String? value) =>
    (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

/* ================= 求值上下文 ================= */

enum RuleScopeKind { html, json, text }

/// 一条规则求值时的输入。与 sources.js 的 scope 对象对应：
/// { kind, doc, el, text, json, baseUrl }。
class RuleScope {
  const RuleScope.html({
    required this.doc,
    required this.el,
    this.text = '',
    this.baseUrl = '',
  }) : kind = RuleScopeKind.html,
       json = null;

  const RuleScope.json({required this.json, this.text = '', this.baseUrl = ''})
    : kind = RuleScopeKind.json,
      doc = null,
      el = null;

  const RuleScope.text({required this.text, this.baseUrl = ''})
    : kind = RuleScopeKind.text,
      doc = null,
      el = null,
      json = null;

  final RuleScopeKind kind;

  /// HTML 文档（html 模式）。
  final html.Document? doc;

  /// HTML 上下文元素（html 模式；为 null 时以 doc 为根）。
  final html.Element? el;

  /// JSON 根（json 模式）。
  final dynamic json;

  /// 原始文本（regex 模式与 JSON 嗅探用）。
  final String text;
  final String baseUrl;

  /// CSS / XPath 求值的根节点：优先 el，其次 doc。
  html.Node? get contextNode => el ?? doc;
}

/// 把 HTML 文本解析成文档（与 sources.js 的 parseHtml 对应；
/// baseUrl 只保留在 scope 里供 absUrl 用，html 包不像 DOMParser 那样
/// 自动处理相对链接，调用方取到 href/src 后都要自己 absUrl）。
html.Document parseHtml(String text, [String baseUrl = '']) =>
    html_parser.parse(text);

/* ================= 正则（NSRegularExpression 写法 → Dart RegExp） ================= */

class _TranslatedRegex {
  const _TranslatedRegex({
    required this.pattern,
    required this.caseSensitive,
    required this.multiLine,
    required this.dotAll,
  });
  final String pattern;
  final bool caseSensitive;
  final bool multiLine;
  final bool dotAll;
}

/// 把 NSRegularExpression 行内标志转成 Dart 标志；\A→^、\z→$。
/// 与 sources.js 的 translateRegex 一致：只认开头的 (?imsxU-)，其中只有
/// i/m/s 被映射，x/U 直接丢弃（JS 里同样被丢弃）。
_TranslatedRegex translateRegex(String pattern) {
  var p = pattern;
  var caseSensitive = true;
  var multiLine = false;
  var dotAll = false;
  final match = RegExp(r'^\(\?([imsxU-]+)\)').firstMatch(p);
  if (match != null) {
    final flags = match.group(1)!;
    if (flags.contains('i')) caseSensitive = false;
    if (flags.contains('m')) multiLine = true;
    if (flags.contains('s')) dotAll = true;
    p = p.substring(match.group(0)!.length);
  }
  p = p.replaceAll(r'\A', '^').replaceAll(r'\z', r'$');
  return _TranslatedRegex(
    pattern: p,
    caseSensitive: caseSensitive,
    multiLine: multiLine,
    dotAll: dotAll,
  );
}

RegExp makeRegex(String pattern) {
  final t = translateRegex(pattern);
  return RegExp(
    t.pattern,
    caseSensitive: t.caseSensitive,
    multiLine: t.multiLine,
    dotAll: t.dotAll,
  );
}

/// 全部捕获（含第 0 组整段匹配），与 sources.js 的 regexCaptures 一致。
List<List<String>> regexCaptures(String pattern, String input) {
  final re = makeRegex(pattern);
  final out = <List<String>>[];
  for (final m in re.allMatches(input)) {
    final groups = <String>[];
    for (var g = 0; g <= m.groupCount; g++) {
      groups.add(m.group(g) ?? '');
    }
    out.add(groups);
    if (out.length > 10000) break;
  }
  return out;
}

String regexReplaceAll(
  String pattern,
  String input,
  String replacement, [
  bool firstOnly = false,
]) {
  final t = translateRegex(pattern);
  final re = RegExp(
    t.pattern,
    caseSensitive: t.caseSensitive,
    multiLine: t.multiLine,
    dotAll: t.dotAll,
  );
  if (firstOnly) return input.replaceFirst(re, replacement);
  return input.replaceAll(re, replacement);
}

/* ================= 规则解析 ================= */

/// 顶层组合拆分：引号/括号外才认 && || %%；先出现的那种为准
///（与 legado-ios 一致，与 sources.js 的 splitCombination 逐行对应）。
({List<String> parts, String combination}) splitCombination(String source) {
  String? quote;
  var escaped = false;
  var round = 0, square = 0, curly = 0;
  String? found;
  final parts = <String>[];
  var start = 0;
  for (var i = 0; i < source.length; i++) {
    final ch = source[i];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (ch == '\\') {
      escaped = true;
      continue;
    }
    if (quote != null) {
      if (ch == quote) quote = null;
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      continue;
    }
    if (ch == '(') {
      round++;
    } else if (ch == ')') {
      round--;
    } else if (ch == '[') {
      square++;
    } else if (ch == ']') {
      square--;
    } else if (ch == '{') {
      curly++;
    } else if (ch == '}') {
      curly--;
    }
    if (round < 0 || square < 0 || curly < 0) {
      throw const FormatException('规则括号未平衡');
    }
    if (round == 0 && square == 0 && curly == 0) {
      final rest = source.substring(i);
      String? cand;
      if (rest.startsWith('&&')) {
        cand = '&&';
      } else if (rest.startsWith('||')) {
        cand = '||';
      } else if (rest.startsWith('%%')) {
        cand = '%%';
      }
      if (cand != null) {
        found ??= cand;
        if (found == cand) {
          parts.add(source.substring(start, i));
          i += 1; // 跳过第二个字符（for 循环再 +1）
          start = i + 1;
        }
      }
    }
  }
  if (quote != null || round != 0 || square != 0 || curly != 0) {
    throw const FormatException('规则引号或括号未闭合');
  }
  if (found != null) {
    parts.add(source.substring(start));
    if (parts.any((p) => _trim(p).isEmpty)) {
      throw const FormatException('组合规则存在空分支');
    }
    return (parts: parts, combination: found);
  }
  return (parts: <String>[source], combination: 'single');
}

enum RuleMode { css, xpath, json, regex, js }

/// 一条分支：前缀定模式，## 定替换（与 sources.js 的 parseBranch 一致）。
class RuleBranch {
  const RuleBranch({
    required this.mode,
    required this.expression,
    required this.replacePattern,
    required this.replacement,
    required this.replaceFirst,
  });

  final RuleMode mode;
  final String expression;
  final String? replacePattern;
  final String replacement;
  final bool replaceFirst;
}

RuleBranch parseBranch(String src, bool isJson) {
  var value = _trim(src);
  late RuleMode mode;
  if (RegExp(r'^@css:', caseSensitive: false).hasMatch(value)) {
    mode = RuleMode.css;
    value = value.substring(5);
  } else if (value.startsWith('@@')) {
    mode = RuleMode.css;
    value = value.substring(2);
  } else if (RegExp(r'^@xpath:', caseSensitive: false).hasMatch(value)) {
    mode = RuleMode.xpath;
    value = value.substring(7);
  } else if (RegExp(r'^@json:', caseSensitive: false).hasMatch(value)) {
    mode = RuleMode.json;
    value = value.substring(6);
  } else if (RegExp(r'^@js:', caseSensitive: false).hasMatch(value) ||
      RegExp(r'^<js>', caseSensitive: false).hasMatch(value) ||
      RegExp(r'^<webjs>', caseSensitive: false).hasMatch(value)) {
    mode = RuleMode.js;
  } else if (value.startsWith(':')) {
    mode = RuleMode.regex;
    value = value.substring(1);
  } else if (value.startsWith(r'$.') ||
      value.startsWith(r'$[') ||
      isJson) {
    mode = RuleMode.json;
  } else if (value.startsWith('/') || value.startsWith('./')) {
    mode = RuleMode.xpath;
  } else {
    mode = RuleMode.css;
  }
  final parts = value.split('##');
  return RuleBranch(
    mode: mode,
    expression: _trim(parts[0]),
    replacePattern: parts.length > 1 ? parts[1] : null,
    replacement: parts.length > 2 ? parts[2] : '',
    replaceFirst: parts.length > 3,
  );
}

/// 解析整条规则：## 替换后缀属于整条规则（先按第一个 ## 切开，
/// 组合只拆前半段）。与 sources.js 的 parseRulePlan 一致。
class RulePlan {
  const RulePlan({
    required this.source,
    required this.combination,
    required this.branches,
  });

  final String source;
  final String combination;
  final List<RuleBranch> branches;
}

RulePlan parseRulePlan(String? source, bool isJson) {
  final s = _trim(source);
  if (s.isEmpty) throw const FormatException('规则为空');
  final repIdx = s.indexOf('##');
  final head = repIdx >= 0 ? s.substring(0, repIdx) : s;
  final suffix = repIdx >= 0 ? s.substring(repIdx) : '';
  final split = splitCombination(head);
  final branches = split.parts
      .map((p) => parseBranch(p + suffix, isJson))
      .toList(growable: false);
  return RulePlan(
    source: source ?? '',
    combination: split.combination,
    branches: branches,
  );
}

/// 对结果应用 ## 替换（listMode 时逐条，否则先拼成一段再换）。
List<String> applyReplacement(
  List<String> values,
  RulePlan plan,
  bool listMode,
) {
  final branch = plan.branches[0];
  if (branch.replacePattern == null) return values;
  String repOne(String s) {
    try {
      return regexReplaceAll(
        branch.replacePattern!,
        s,
        branch.replacement,
        branch.replaceFirst,
      );
    } catch (_) {
      return s;
    }
  }

  if (listMode) return values.map(repOne).toList(growable: false);
  return <String>[repOne(values.join('\n'))];
}

List<T> combineResults<T>(List<List<T>> results, String combination) {
  if (combination == '||') {
    for (final result in results) {
      if (result.isNotEmpty &&
          result.any(
            (v) => v is! String || _trim(v as String).isNotEmpty,
          )) {
        return result;
      }
    }
    return <T>[];
  }
  if (combination == '%%') {
    final out = <T>[];
    var max = 0;
    for (final r in results) {
      if (r.length > max) max = r.length;
    }
    for (var k = 0; k < max; k++) {
      for (final r in results) {
        if (k < r.length) out.add(r[k]);
      }
    }
    return out;
  }
  // && 与 single：拼接
  final all = <T>[];
  for (final r in results) {
    all.addAll(r);
  }
  return all;
}

/* ================= CSS 求值 ================= */

/// CSS 链按 @ 拆分（[]/()/引号内的 @ 不拆）。
List<String> splitChain(String rule) {
  final parts = <String>[];
  String? quote;
  var escaped = false;
  var square = 0, round = 0;
  var start = 0;
  for (var i = 0; i < rule.length; i++) {
    final ch = rule[i];
    if (escaped) {
      escaped = false;
      continue;
    }
    if (ch == '\\') {
      escaped = true;
      continue;
    }
    if (quote != null) {
      if (ch == quote) quote = null;
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      continue;
    }
    if (ch == '[') {
      square++;
    } else if (ch == ']') {
      square--;
    } else if (ch == '(') {
      round++;
    } else if (ch == ')') {
      round--;
    } else if (ch == '@' && square == 0 && round == 0) {
      parts.add(rule.substring(start, i));
      start = i + 1;
    }
  }
  parts.add(rule.substring(start));
  return parts;
}

/// 旧式简写：class. / tag. / id.（与 sources.js 的 legacySelector 一致）。
String legacySelector(String sel) {
  if (sel.startsWith('class.')) {
    final tokens = sel
        .substring(6)
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .map((t) => t.startsWith('.') ? t.substring(1) : t)
        .toList(growable: false);
    return tokens.isNotEmpty
        ? tokens.map((t) => '.$t').join()
        : sel;
  }
  if (sel.startsWith('tag.')) return sel.substring(4);
  if (sel.startsWith('id.')) return '#${sel.substring(3)}';
  return sel;
}

class _IndexItem {
  const _IndexItem.index(this.index) : kind = 'index', start = null, end = null, step = 1;
  const _IndexItem.range(this.start, this.end, this.step) : kind = 'range', index = null;

  final String kind;
  final int? index;
  final int? start;
  final int? end;
  final int step;
}

class _IndexedSelector {
  const _IndexedSelector({
    required this.selector,
    required this.excludes,
    required this.items,
  });
  final String selector;
  final bool excludes;
  final List<_IndexItem> items;
}

/// 解析索引后缀：sel[0] / sel[0,2] / sel[0:2] / sel[-1:0] / sel!0 / sel.0。
_IndexedSelector parseIndexedSelector(String source) {
  final value = _trim(source);
  if (value.isNotEmpty && value[value.length - 1] == ']') {
    final open = value.lastIndexOf('[');
    if (open >= 0) {
      final content = _trim(value.substring(open + 1, value.length - 1));
      if (content.isNotEmpty &&
          RegExp(r'^[!-]?[0-9:, ]+$').hasMatch(content)) {
        var body = content;
        final excludes = body.startsWith('!');
        if (excludes) body = body.substring(1);
        final items = body
            .split(',')
            .map((part) => parseIndexItem(_trim(part)))
            .whereType<_IndexItem>()
            .toList(growable: false);
        if (items.isNotEmpty) {
          return _IndexedSelector(
            selector: _trim(value.substring(0, open)),
            excludes: excludes,
            items: items,
          );
        }
      }
    }
  }
  final idx = value.lastIndexOf('!') > value.lastIndexOf('.')
      ? value.lastIndexOf('!')
      : value.lastIndexOf('.');
  if (idx > 0) {
    final suffix = value.substring(idx + 1);
    final nums = suffix.split(':');
    if (suffix.isNotEmpty &&
        nums.every((n) => RegExp(r'^-?\d+$').hasMatch(_trim(n)))) {
      return _IndexedSelector(
        selector: value.substring(0, idx),
        excludes: value[idx] == '!',
        items: nums
            .map(
              (n) => _IndexItem.index(int.parse(_trim(n))),
            )
            .toList(growable: false),
      );
    }
  }
  return _IndexedSelector(selector: value, excludes: false, items: const []);
}

_IndexItem? parseIndexItem(String part) {
  final vs = part.split(':');
  if (vs.length == 1) {
    final n = int.tryParse(vs[0]);
    return n == null ? null : _IndexItem.index(n);
  }
  if (vs.length == 2 || vs.length == 3) {
    final start = vs[0].isEmpty ? null : int.tryParse(vs[0]);
    final end = vs[1].isEmpty ? null : int.tryParse(vs[1]);
    final step = vs.length == 3 ? (int.tryParse(vs[2]) ?? 1) : 1;
    if (step == 0) return null;
    return _IndexItem.range(start, end, step);
  }
  return null;
}

List<html.Element> applyIndex(
  List<_IndexItem> items,
  List<html.Element> elements,
) {
  if (items.isEmpty || elements.isEmpty) return elements;
  final indexes = <int>[];
  void append(int idx) {
    final r = idx < 0 ? elements.length + idx : idx;
    if (r >= 0 && r < elements.length && !indexes.contains(r)) {
      indexes.add(r);
    }
  }

  for (final it in items) {
    if (it.kind == 'index') {
      append(it.index!);
      continue;
    }
    var start = it.start ?? 0;
    var end = it.end ?? elements.length - 1;
    if (start < 0) start += elements.length;
    if (end < 0) end += elements.length;
    if ((start < 0 && end < 0) ||
        (start >= elements.length && end >= elements.length)) {
      continue;
    }
    start = start.clamp(0, elements.length - 1);
    end = end.clamp(0, elements.length - 1);
    final dir = end >= start ? 1 : -1;
    var step = (it.step > 0 ? it.step : it.step + elements.length);
    if (step < 1) step = 1;
    step = step * dir;
    var cur = start;
    while (dir > 0 ? cur <= end : cur >= end) {
      append(cur);
      cur += step;
    }
  }
  return indexes.map((i) => elements[i]).toList(growable: false);
}

List<html.Element> _queryAll(html.Node parent, String selector) {
  if (parent is html.Element) return parent.querySelectorAll(selector);
  if (parent is html.Document) return parent.querySelectorAll(selector);
  return const [];
}

List<html.Element> _childrenOf(html.Node parent) {
  if (parent is html.Element) return parent.children;
  if (parent is html.Document) {
    final root = parent.documentElement;
    return root == null ? const [] : <html.Element>[root];
  }
  return const [];
}

/// 自身文本（只含直接文本子节点，与 sources.js 的 ownText 一致）。
String ownText(html.Element el) {
  final buf = StringBuffer();
  for (final node in el.nodes) {
    if (node is html.Text) buf.write(node.text);
  }
  return buf.toString().trim();
}

/// 对一组父元素应用一层选择器（含 text. 特殊处理与索引后缀）。
List<html.Element> selectStage(String stage, List<html.Node> parents) {
  final parsed = parseIndexedSelector(stage);
  final sel = _trim(parsed.selector);
  final out = <html.Element>[];
  for (final parent in parents) {
    var cands = <html.Element>[];
    if (sel.isEmpty || sel == 'children') {
      cands = _childrenOf(parent);
    } else if (sel.startsWith('text.')) {
      // :containsOwn 是 Jsoup 扩展，标准 CSS 没有，手动实现。
      final needle = sel
          .substring(5)
          .replaceAll(RegExp(r'''^["']|["']$'''), '');
      final all = _queryAll(parent, '*');
      for (final candidate in all) {
        if (ownText(candidate).contains(needle)) cands.add(candidate);
      }
    } else {
      try {
        cands = _queryAll(parent, legacySelector(sel));
      } catch (_) {
        cands = [];
      }
    }
    final picked = applyIndex(parsed.items, cands);
    // 注意：parseIndexedSelector 会解析出 excludes（sel!0 里的 !），但
    // sources.js 的 selectStage 并不使用它（与 JS 行为保持一致：! 与 . 同效）。
    out.addAll(picked);
  }
  return out;
}

// 块级换行取文本：p/div/h1~h6/li/blockquote/section/article/br 断行（正文用）。
const _blockTags = <String>{
  'P', 'DIV', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'LI',
  'BLOCKQUOTE', 'SECTION', 'ARTICLE', 'TR', 'PRE', 'HR',
};

String blockText(html.Element el) {
  final out = <String>[];
  void walk(html.Node node) {
    if (node is html.Text) {
      out.add(node.text);
      return;
    }
    if (node is! html.Element) return;
    final tag = (node.localName ?? '').toUpperCase();
    if (tag == 'SCRIPT' || tag == 'STYLE' || tag == 'NOSCRIPT') return;
    if (tag == 'BR') {
      out.add('\n');
      return;
    }
    final isBlock = _blockTags.contains(tag);
    if (isBlock &&
        out.isNotEmpty &&
        (out.last.isEmpty || !out.last.endsWith('\n'))) {
      out.add('\n');
    }
    for (final child in node.nodes) {
      walk(child);
    }
    if (isBlock) out.add('\n');
  }

  walk(el);
  return out
      .join()
      .replaceAll(RegExp(r'[ \t]+\n'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .replaceAll(RegExp(r'^\n+|\n+$'), '');
}

List<String> extractFromElements(
  List<html.Element> elements,
  String output,
  bool forContent,
) {
  if (output == 'html' || output == 'all') {
    final parts = <String>[];
    for (final el in elements) {
      final clone = el.clone(true) as html.Element;
      for (final bad in clone.querySelectorAll('script, style')) {
        bad.remove();
      }
      parts.add(clone.outerHtml);
    }
    final joined = parts.join('\n');
    return joined.isEmpty ? const [] : <String>[joined];
  }
  final seen = <String>{};
  final vals = <String>[];
  for (final el in elements) {
    var v = '';
    if (output == 'text') {
      v = forContent ? blockText(el) : normalizeText(el.text);
    } else if (output == 'ownText') {
      v = ownText(el);
    } else if (output == 'textNodes') {
      final parts = <String>[];
      for (final node in el.nodes) {
        if (node is html.Text) {
          final t = _trim(node.text);
          if (t.isNotEmpty) parts.add(t);
        }
      }
      v = parts.join('\n');
    } else {
      v = el.attributes[output] ?? '';
      if (v.isNotEmpty && seen.contains(v)) continue; // 属性值去重（与 legado-ios 一致）
      if (v.isNotEmpty) seen.add(v);
    }
    if (v.isNotEmpty) vals.add(v);
  }
  return vals;
}

/// CSS 求值：listMode 返回元素数组（供 bookList/chapterList），否则返回字符串数组。
List<dynamic> evalCss(
  String rule,
  html.Node root, {
  bool listMode = false,
  bool forContent = false,
}) {
  final stages = splitChain(rule).map(_trim).where((s) => s.isNotEmpty).toList();
  if (stages.isEmpty) return [];
  if (listMode) {
    // 列表模式：整条规则都是选择器链。
    var current = <html.Node>[root];
    for (final stage in stages) {
      final next = selectStage(stage, current);
      if (next.isEmpty) return [];
      current = next;
    }
    return current;
  }
  // 单个 bare 词（如 text / href）：对当前节点直接取值。
  if (stages.length == 1 && RegExp(r'^[\w:-]+$').hasMatch(stages[0])) {
    final rootEl = root is html.Element
        ? root
        : (root as html.Document).documentElement;
    if (rootEl == null) return [];
    return extractFromElements(<html.Element>[rootEl], stages[0], forContent);
  }
  late final String output;
  late final List<String> sels;
  if (stages.length == 1) {
    sels = stages;
    output = 'text';
  } else {
    sels = stages.sublist(0, stages.length - 1);
    output = stages[stages.length - 1];
  }
  var current = <html.Node>[root];
  for (final sel in sels) {
    final next = selectStage(sel, current);
    if (next.isEmpty) return [];
    current = next;
  }
  return extractFromElements(
    current.whereType<html.Element>().toList(),
    output,
    forContent,
  );
}

/* ================= XPath 求值 ================= */

/// XPath 求值：document.evaluate 由 xpath_selector 的 queryXPath 代替。
///
/// 已知与 sources.js 的差异（见文件头）：
///  - string() / count() / number() / boolean() 等标量 XPath 不支持，
///    遇到抛 UnsupportedError（evalRuleText 会吞掉，返回空；与 JS 对无效
///    XPath 的处理一致：JS 里 document.evaluate 抛错同样被吞掉）。
///  - 以 Document 为上下文时，`/html/...` 改写成 `./...`（上下文已是
///    <html> 元素本身）；`//…` 与 `./…` 不受影响。
///  - 属性步骤（…/@href）取 XPathResult.attrs；其余取节点文本。
List<dynamic> evalXPath(
  String rule,
  html.Node root, {
  bool listMode = false,
  bool forContent = false,
}) {
  final trimmed = _trim(rule);
  if (trimmed.startsWith('string(') ||
      trimmed.startsWith('count(') ||
      trimmed.startsWith('number(') ||
      trimmed.startsWith('boolean(')) {
    throw UnsupportedError('XPath 标量函数（string/count/number/boolean）暂不支持：$trimmed');
  }
  html.Element? contextEl;
  var effectiveRule = trimmed;
  if (root is html.Element) {
    contextEl = root;
  } else if (root is html.Document) {
    contextEl = root.documentElement;
    if (contextEl == null) return [];
    if (effectiveRule.startsWith('/html/')) {
      effectiveRule = '.${effectiveRule.substring(5)}';
    } else if (effectiveRule == '/html') {
      effectiveRule = '.';
    }
  } else {
    return [];
  }
  late final XPathResult<html.Node> result;
  try {
    result = contextEl.queryXPath(effectiveRule);
  } catch (e) {
    throw FormatException('XPath 规则无效：$e');
  }
  // 属性步骤：…/@name 结尾时取 attrs。
  final attrStep = RegExp(r'/@([\w:.-]+)\s*$').firstMatch(effectiveRule);
  if (attrStep != null) {
    if (listMode) return []; // JS 里属性节点不是元素，listMode 会被滤掉。
    return result.attrs
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }
  final nodes = result.nodes;
  if (listMode) {
    return nodes
        .map((n) => n.node)
        .whereType<html.Element>()
        .toList(growable: false);
  }
  final out = <String>[];
  for (final n in nodes) {
    final raw = n.node;
    String v;
    if (raw is html.Element) {
      v = forContent ? blockText(raw) : normalizeText(raw.text);
    } else if (raw is html.Text) {
      v = _trim(raw.text);
    } else {
      v = _trim(n.text);
    }
    if (v.isNotEmpty) out.add(v);
  }
  return out;
}

/* ================= JSONPath 子集 ================= */

// JSONPath 子集：$.a.b、$.a[0]、$.a[*]、$.a[1:3]、$..key、
// $.a['带空格的键']、模板 /book/{$.id}（大括号内嵌 JSONPath）。
// 不支持：过滤器 [?(…)]、并集 ['a','b']。

List<dynamic> _jsonSelect(String selector, dynamic node) {
  final out = <dynamic>[];
  if (node is List) {
    if (selector == '*') return List<dynamic>.of(node); // [*]：取数组元素本身，不再拆一层
    for (final item in node) {
      out.addAll(_jsonSelect(selector, item));
    }
    return out;
  }
  if (node is Map) {
    if (selector == '*') {
      for (final key in node.keys) {
        out.add(node[key]);
      }
    } else if (node.containsKey(selector)) {
      out.add(node[selector]);
    }
  }
  return out;
}

List<dynamic> _jsonRecursive(String selector, dynamic node, [List<dynamic>? out]) {
  out ??= <dynamic>[];
  if (node is List) {
    for (final item in node) {
      _jsonRecursive(selector, item, out);
    }
  } else if (node is Map) {
    for (final key in node.keys) {
      if (selector == '*' || key == selector) out.add(node[key]);
      _jsonRecursive(selector, node[key], out);
    }
  }
  return out;
}

class _JsonSegment {
  const _JsonSegment.child(this.key)
    : kind = 'child',
      index = null,
      start = null,
      end = null,
      step = 1;
  const _JsonSegment.recursive(this.key)
    : kind = 'recursive',
      index = null,
      start = null,
      end = null,
      step = 1;
  const _JsonSegment.index(this.index)
    : kind = 'index',
      key = null,
      start = null,
      end = null,
      step = 1;
  const _JsonSegment.slice(this.start, this.end, this.step)
    : kind = 'slice',
      key = null,
      index = null;

  final String kind;
  final String? key;
  final int? index;
  final int? start;
  final int? end;
  final int step;
}

({String value, int next}) _readJsonKey(String p, int i) {
  if (p[i] == '*') return (value: '*', next: i + 1);
  var end = i;
  while (end < p.length && p[end] != '.' && p[end] != '[') {
    end++;
  }
  final key = p.substring(i, end);
  if (key.isEmpty) throw const FormatException('JSONPath 属性名不能为空');
  return (value: key, next: end);
}

({ _JsonSegment segment, int next}) _readJsonBracket(String p, int i) {
  var j = i + 1;
  String? quote;
  var depth = 1;
  while (j < p.length) {
    final ch = p[j];
    if (quote != null) {
      if (ch == quote) quote = null;
    } else if (ch == '"' || ch == "'") {
      quote = ch;
    } else if (ch == '[') {
      depth++;
    } else if (ch == ']') {
      depth--;
      if (depth == 0) break;
    }
    j++;
  }
  if (j >= p.length) throw const FormatException('JSONPath 方括号未闭合');
  final inner = _trim(p.substring(i + 1, j));
  final next = j + 1;
  if (inner == '*') {
    return (segment: const _JsonSegment.child('*'), next: next);
  }
  if (RegExp(r'^\d+$').hasMatch(inner) || RegExp(r'^-\d+$').hasMatch(inner)) {
    return (
      segment: _JsonSegment.index(int.parse(inner)),
      next: next,
    );
  }
  if (inner.startsWith("'") || inner.startsWith('"')) {
    final key = inner.replaceAll(RegExp(r'''^['"]|['"]$'''), '');
    return (segment: _JsonSegment.child(key), next: next);
  }
  if (RegExp(r'^-?\d*\s*:\s*-?\d*\s*(?::\s*-?\d*\s*)?$').hasMatch(inner)) {
    final parts = inner.split(':').map((x) {
      final t = _trim(x);
      return t.isEmpty ? null : int.parse(t);
    }).toList(growable: false);
    return (
      segment: _JsonSegment.slice(parts[0], parts[1], parts.length > 2 ? (parts[2] ?? 1) : 1),
      next: next,
    );
  }
  if (inner.startsWith('?(')) {
    throw const FormatException('JSONPath 过滤器 [?(…)] 暂不支持');
  }
  throw FormatException('JSONPath 方括号内容不支持：$inner');
}

List<_JsonSegment> parseJsonPath(String path) {
  final p = _trim(path);
  if (p.isEmpty || p[0] != r'$') {
    throw const FormatException('JSONPath 必须以 \$ 开始');
  }
  final segments = <_JsonSegment>[];
  var i = 1;
  while (i < p.length) {
    final ch = p[i];
    if (ch == '.') {
      final next = i + 1;
      if (next < p.length && p[next] == '.') {
        i = next + 1;
        final key = _readJsonKey(p, i);
        segments.add(_JsonSegment.recursive(key.value));
        i = key.next;
      } else if (next < p.length && p[next] == '[') {
        i = next;
      } else {
        final k = _readJsonKey(p, next);
        segments.add(_JsonSegment.child(k.value));
        i = k.next;
      }
    } else if (ch == '[') {
      final br = _readJsonBracket(p, i);
      segments.add(br.segment);
      i = br.next;
    } else {
      throw FormatException('JSONPath 意外字符：$ch');
    }
  }
  return segments;
}

List<dynamic> evalJsonPath(String path, dynamic root) {
  final segments = parseJsonPath(path);
  var current = <dynamic>[root];
  for (final seg in segments) {
    final next = <dynamic>[];
    if (seg.kind == 'child') {
      for (final node in current) {
        next.addAll(_jsonSelect(seg.key!, node));
      }
    } else if (seg.kind == 'recursive') {
      for (final node in current) {
        next.addAll(_jsonRecursive(seg.key!, node));
      }
    } else if (seg.kind == 'index') {
      for (final node in current) {
        if (node is List) {
          final idx = seg.index! < 0 ? node.length + seg.index! : seg.index!;
          if (idx >= 0 && idx < node.length) next.add(node[idx]);
        }
      }
    } else if (seg.kind == 'slice') {
      for (final node in current) {
        if (node is! List) continue;
        var start = seg.start ?? 0;
        if (start < 0) start += node.length;
        var end = seg.end ?? node.length;
        if (end < 0) end += node.length;
        final step = seg.step == 0 ? 1 : seg.step;
        for (var k = start; k < end; k += step) {
          next.add(node[k]);
        }
      }
    }
    current = next;
  }
  return current;
}

/// JSON 规则里的 {$.path} 模板。
List<String>? evalJsonTemplate(String rule, dynamic root) {
  var out = '';
  var cursor = 0;
  var found = false;
  while (true) {
    final open = rule.indexOf(r'{$.', cursor);
    if (open < 0) break;
    found = true;
    out += rule.substring(cursor, open);
    final start = open + 1;
    var end = start;
    var depth = 1;
    String? quote;
    while (end < rule.length) {
      final ch = rule[end];
      if (quote != null) {
        if (ch == quote) quote = null;
      } else if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) break;
      }
      end++;
    }
    if (end >= rule.length) {
      throw const FormatException('JSONPath 模板大括号未闭合');
    }
    final values = evalJsonPath(rule.substring(start, end), root);
    out += values.map(jsonToString).join('\n');
    cursor = end + 1;
  }
  if (!found) return null;
  out += rule.substring(cursor);
  return <String>[out];
}

String jsonToString(dynamic v) {
  if (v == null) return '';
  if (v is String) return v;
  if (v is num || v is bool) return v.toString();
  return jsonEncode(v);
}

List<String> evalJson(String rule, dynamic root) {
  final tpl = evalJsonTemplate(rule, root);
  if (tpl != null) return tpl;
  var path = _trim(rule);
  if (!path.startsWith(r'$')) path = '\$.$path';
  return evalJsonPath(path, root)
      .map(jsonToString)
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

/* ================= 正则规则 ================= */

/// 正则规则（: 前缀）：多段用 && 串联，前一段的捕获拼成下一段的输入。
List<String> evalRegexRule(String rule, String text) {
  final patterns = rule
      .split('&&')
      .map(_trim)
      .where((p) => p.isNotEmpty)
      .toList(growable: false);
  if (patterns.isEmpty) return [];
  var stage = text;
  var captures = <List<String>>[];
  for (var i = 0; i < patterns.length; i++) {
    captures = regexCaptures(patterns[i], stage);
    if (i + 1 < patterns.length) {
      stage = captures.map((c) => c[0]).join('');
    }
  }
  return captures
      .map((c) => c.length > 1 ? c.sublist(1).join('') : (c[0]))
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
}

/* ================= 统一求值入口 ================= */

dynamic tryParseJson(String? text) {
  if (text == null) return null;
  final t = _trim(text);
  if (t.isEmpty || (t[0] != '{' && t[0] != '[')) return null;
  try {
    return jsonDecode(t);
  } catch (_) {
    return null;
  }
}

List<dynamic> _scopeValues(RuleScope scope) {
  if (scope.kind == RuleScopeKind.json) return <dynamic>[scope.json];
  if (scope.kind == RuleScopeKind.html) {
    return <dynamic>[scope.el ?? scope.doc];
  }
  return <dynamic>[scope.text];
}

/// 文本模式：返回字符串数组。
List<String> evalBranchText(
  RuleBranch branch,
  RuleScope scope, {
  bool forContent = false,
}) {
  if (branch.expression.isEmpty) {
    return _scopeValues(scope).map((v) {
      if (v is String) return v;
      if (v is html.Element) {
        return forContent ? blockText(v) : normalizeText(v.text);
      }
      return jsonToString(v);
    }).toList(growable: false);
  }
  switch (branch.mode) {
    case RuleMode.css:
      if (scope.kind != RuleScopeKind.html) return [];
      final root = scope.contextNode;
      if (root == null) return [];
      return evalCss(
        branch.expression,
        root,
        listMode: false,
        forContent: forContent,
      ).whereType<String>().toList(growable: false);
    case RuleMode.xpath:
      if (scope.kind != RuleScopeKind.html) return [];
      final root = scope.contextNode;
      if (root == null) return [];
      return evalXPath(
        branch.expression,
        root,
        listMode: false,
        forContent: forContent,
      ).whereType<String>().toList(growable: false);
    case RuleMode.json:
      final root = scope.kind == RuleScopeKind.json
          ? scope.json
          : tryParseJson(scope.text);
      if (root == null) return [];
      return evalJson(branch.expression, root);
    case RuleMode.regex:
      return evalRegexRule(branch.expression, scope.text);
    case RuleMode.js:
      throw const JsRuleError();
  }
}

/// 列表模式：返回元素 / JSON 值数组。
List<dynamic> evalBranchList(
  RuleBranch branch,
  RuleScope scope, {
  bool forContent = false,
}) {
  if (branch.expression.isEmpty) return _scopeValues(scope);
  switch (branch.mode) {
    case RuleMode.css:
      if (scope.kind != RuleScopeKind.html) return [];
      final root = scope.contextNode;
      if (root == null) return [];
      return evalCss(branch.expression, root, listMode: true);
    case RuleMode.xpath:
      if (scope.kind != RuleScopeKind.html) return [];
      final root = scope.contextNode;
      if (root == null) return [];
      return evalXPath(branch.expression, root, listMode: true);
    case RuleMode.json:
      final root = scope.kind == RuleScopeKind.json
          ? scope.json
          : tryParseJson(scope.text);
      if (root == null) return [];
      final tpl = evalJsonTemplate(branch.expression, root);
      if (tpl != null) return tpl;
      var path = _trim(branch.expression);
      if (!path.startsWith(r'$')) path = '\$.$path';
      return evalJsonPath(path, root);
    case RuleMode.regex:
      return evalRegexRule(branch.expression, scope.text);
    case RuleMode.js:
      throw const JsRuleError();
  }
}

List<String> evalRuleText(
  String? rule,
  RuleScope scope, {
  bool forContent = false,
}) {
  if (_trim(rule).isEmpty) return [];
  final isJson =
      scope.kind == RuleScopeKind.json || tryParseJson(scope.text) != null;
  final plan = parseRulePlan(rule, isJson);
  final results = <List<String>>[];
  for (final branch in plan.branches) {
    var vals = <String>[];
    try {
      vals = evalBranchText(branch, scope, forContent: forContent);
    } on JsRuleError {
      rethrow;
    } catch (_) {
      vals = [];
    }
    results.add(vals);
    if (plan.combination == '||' &&
        vals.isNotEmpty &&
        vals.any((v) => _trim(v).isNotEmpty)) {
      break;
    }
  }
  final combined = combineResults<String>(results, plan.combination);
  return applyReplacement(combined, plan, false);
}

List<dynamic> evalRuleList(String? rule, RuleScope scope) {
  if (_trim(rule).isEmpty) return [];
  final isJson = scope.kind == RuleScopeKind.json;
  final plan = parseRulePlan(rule, isJson);
  final results = <List<dynamic>>[];
  for (final branch in plan.branches) {
    var vals = <dynamic>[];
    try {
      vals = evalBranchList(branch, scope);
    } on JsRuleError {
      rethrow;
    } catch (_) {
      vals = [];
    }
    results.add(vals);
    if (plan.combination == '||' && vals.isNotEmpty) break;
  }
  return combineResults<dynamic>(results, plan.combination);
}

/// 对单个条目（元素或 JSON 值）取一个字段。
/// 注意：html.Element 在 package:html 里没有 ownerDocument，调用方需把
/// doc 传进来（JS 里是 item.ownerDocument）；不传时只影响极少数需要
/// doc 的求值路径（CSS/XPath 以 el 本身为根即可）。
String evalField(
  String? rule,
  dynamic item,
  String baseUrl, {
  html.Document? doc,
  bool forContent = false,
}) {
  if (_trim(rule).isEmpty) return '';
  late final RuleScope scope;
  if (item is html.Element) {
    scope = RuleScope.html(doc: doc, el: item, baseUrl: baseUrl);
  } else if (item is html.Document) {
    scope = RuleScope.html(doc: item, el: null, baseUrl: baseUrl);
  } else {
    scope = RuleScope.json(
      json: item,
      text: item is String ? item : '',
      baseUrl: baseUrl,
    );
  }
  final vals = evalRuleText(rule, scope, forContent: forContent);
  return vals.isNotEmpty ? vals[0] : '';
}
