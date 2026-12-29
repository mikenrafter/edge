// SQL names are case-insensitive. Keep quoted identifiers, skip comments
// and string data. A placeholder in a table position needs a diagnostic.
final _token = RegExp(
  r'''--[^\n]*|/\*.*?\*/|'(?:''|[^'])*'|"(?:""|[^"])*"|\[[^\]]*\]|\x60[^\x60]*\x60|[a-z_]\w*|[?.(),;]''',
  caseSensitive: false, dotAll: true,
);
final _statement = RegExp(
  r'\b(?:select|with|insert|replace|delete|update|create|alter|drop|pragma)\b',
  caseSensitive: false,
);

String tableName(String text) =>
    text.split('.').last.trim().replaceAll(RegExp(r'''["'\[\]\x60]'''), '').toLowerCase();

Iterable<String> relations(String text) sync* {
  if (!_statement.hasMatch(text)) return;
  final tokens = [
    for (final match in _token.allMatches(text))
      if (!match[0]!.startsWith('--') && !match[0]!.startsWith('/*'))
        match[0]!.toLowerCase(),
  ];
  String at(int i) => i < 0 || i >= tokens.length ? '' : tokens[i];
  var depth = 0;
  var pendingOn = false;
  final from = <int>{};
  final ctes = <String>{};
  for (var i = 0; i < tokens.length; i++) {
    final word = at(i);
    if (word == '(') {
      depth++;
      continue;
    }
    if (word == ')') {
      from.remove(depth--);
      continue;
    }
    if ((word == 'with' || word == ',') && at(i + 2) == 'as' && at(i + 3) == '(') {
      ctes.add(tableName(at(i + 1)));
    }
    if (const {'where', 'group', 'order', 'limit', 'having', 'union', ';'}.contains(word)) {
      from.remove(depth);
    }
    if (word == 'from') from.add(depth);
    var j = i + 1;
    if ((word == 'index' || word == 'trigger') &&
        const {'create', 'unique', 'temp', 'temporary'}.contains(at(i - 1))) {
      pendingOn = true;
      continue;
    }
    if (pendingOn && word == 'on') {
      pendingOn = false;
    } else if (word == 'table_info' && at(j) == '(') {
      j++;
    } else if (word == 'table' &&
        const {'create', 'alter', 'drop', 'temp', 'temporary', 'virtual'}.contains(at(i - 1))) {
      if (at(j) == 'if') j += at(j + 1) == 'not' ? 3 : 2;
    } else if (word == 'update' && !pendingOn && at(i - 1) != 'do') {
      if (at(j) == 'or') j += 2;
    } else if (word == 'from' || word == 'join' || word == 'into' ||
        word == 'references' ||
        (word == ',' && from.contains(depth))) {
      // The next token names the table, or begins a nested SELECT.
    } else {
      continue;
    }
    final qualified = at(j + 1) == '.';
    if (qualified) j += 2;
    final name = tableName(at(j));
    if (name.isEmpty || name == '(' || (!qualified && ctes.contains(name))) {
      continue;
    }
    yield name;
  }
}
