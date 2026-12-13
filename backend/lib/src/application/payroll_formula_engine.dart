/// A deliberately small, exact arithmetic formula engine for payroll rules.
///
/// Supported syntax is integer literals, explicitly supplied identifiers,
/// parentheses, unary `+`/`-`, and binary `+`, `-`, `*`, `/`. Division is
/// accepted only when it has no remainder. No language runtime or external
/// evaluator is involved.
///
/// A compiled plan keeps the formula identity, version, and original
/// expression together so callers can retain that snapshot with a result.
/// This file does not provide persistence or historical storage.
final class PayrollFormulaSnapshot {
  PayrollFormulaSnapshot({
    required this.formulaId,
    required this.version,
    required this.expression,
    required Set<String> allowlist,
  }) : allowlist = Set<String>.unmodifiable(allowlist) {
    if (formulaId.isEmpty || formulaId.length > _maxIdentityLength) {
      throw ArgumentError.value(
        formulaId,
        'formulaId',
        'Must be 1 to $_maxIdentityLength characters',
      );
    }
    if (version <= 0) {
      throw ArgumentError.value(version, 'version', 'Must be positive');
    }
    if (expression.isEmpty || expression.length > _maxExpressionLength) {
      throw ArgumentError.value(
        expression,
        'expression',
        'Must be 1 to $_maxExpressionLength characters',
      );
    }
    for (final name in this.allowlist) {
      if (!_isIdentifier(name)) {
        throw ArgumentError.value(name, 'allowlist', 'Invalid variable name');
      }
    }
  }

  final String formulaId;
  final int version;
  final String expression;
  final Set<String> allowlist;

  PayrollCompiledFormula compile() => PayrollCompiledFormula._(this);
}

/// Immutable parsed plan tied to the exact formula snapshot that produced it.
final class PayrollCompiledFormula {
  PayrollCompiledFormula._(PayrollFormulaSnapshot snapshot)
    : formulaId = snapshot.formulaId,
      version = snapshot.version,
      expression = snapshot.expression,
      allowlist = snapshot.allowlist {
    final parser = _FormulaParser(expression);
    _root = parser.parse();
    final disallowed = parser.variables.difference(allowlist);
    if (disallowed.isNotEmpty) {
      throw ArgumentError(
        'Formula references variables outside its allowlist: ${_sorted(disallowed)}',
      );
    }
    variables = Set<String>.unmodifiable(parser.variables);
  }

  final String formulaId;
  final int version;
  final String expression;
  final Set<String> allowlist;
  late final _FormulaNode _root;
  late final Set<String> variables;

  /// Evaluates with a closed input set: every referenced variable must exist,
  /// and unreferenced variables are rejected to catch mismatched rule inputs.
  BigInt evaluate(Map<String, BigInt> values) {
    final supplied = <String>{};
    for (final entry in values.entries) {
      if (!_isIdentifier(entry.key)) {
        throw ArgumentError.value(entry.key, 'values', 'Invalid variable name');
      }
      supplied.add(entry.key);
      _checkMagnitude(entry.value, 'Variable ${entry.key}');
    }
    final missing = variables.difference(supplied);
    final extra = supplied.difference(variables);
    if (missing.isNotEmpty || extra.isNotEmpty) {
      throw ArgumentError(
        'Variable mismatch (missing: ${_sorted(missing)}, '
        'unexpected: ${_sorted(extra)})',
      );
    }
    final result = _root.evaluate(values);
    _checkMagnitude(result, 'Formula result');
    return result;
  }
}

const int _maxIdentityLength = 128;
const int _maxExpressionLength = 4096;
const int _maxTokenCount = 512;
const int _maxIntegerDigits = 1234;
const int _maxMagnitudeBits = 4096;
const int _maxParseDepth = 128;

String _sorted(Set<String> values) {
  final sorted = values.toList()..sort();
  return sorted.join(', ');
}

void _checkMagnitude(BigInt value, String label) {
  if (value.abs().bitLength > _maxMagnitudeBits) {
    throw RangeError('$label exceeds $_maxMagnitudeBits bits');
  }
}

bool _isIdentifier(String value) {
  if (value.isEmpty || !_isIdentifierStart(value.codeUnitAt(0))) return false;
  for (var i = 1; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (!_isIdentifierStart(unit) && !_isDigit(unit)) return false;
  }
  return true;
}

bool _isIdentifierStart(int unit) =>
    (unit >= 65 && unit <= 90) ||
    (unit >= 97 && unit <= 122) ||
    unit == 95;

bool _isDigit(int unit) => unit >= 48 && unit <= 57;

enum _TokenKind { integer, identifier, plus, minus, multiply, divide, leftParen, rightParen, end }

final class _Token {
  const _Token(this.kind, this.text, this.offset);

  final _TokenKind kind;
  final String text;
  final int offset;
}

List<_Token> _tokenize(String source) {
  final tokens = <_Token>[];
  var offset = 0;
  while (offset < source.length) {
    final unit = source.codeUnitAt(offset);
    if (unit == 32 || (unit >= 9 && unit <= 13)) {
      offset++;
      continue;
    }
    final start = offset;
    if (_isDigit(unit)) {
      while (offset < source.length && _isDigit(source.codeUnitAt(offset))) {
        offset++;
      }
      final digits = offset - start;
      if (digits > _maxIntegerDigits) {
        throw FormatException('Integer literal is too long', source, start);
      }
      tokens.add(_Token(_TokenKind.integer, source.substring(start, offset), start));
    } else if (_isIdentifierStart(unit)) {
      offset++;
      while (offset < source.length) {
        final next = source.codeUnitAt(offset);
        if (!_isIdentifierStart(next) && !_isDigit(next)) break;
        offset++;
      }
      tokens.add(
        _Token(_TokenKind.identifier, source.substring(start, offset), start),
      );
    } else {
      final kind = switch (unit) {
        43 => _TokenKind.plus,
        45 => _TokenKind.minus,
        42 => _TokenKind.multiply,
        47 => _TokenKind.divide,
        40 => _TokenKind.leftParen,
        41 => _TokenKind.rightParen,
        _ => throw FormatException('Unsupported character', source, offset),
      };
      tokens.add(_Token(kind, source.substring(offset, offset + 1), offset));
      offset++;
    }
    if (tokens.length > _maxTokenCount) {
      throw FormatException('Formula has too many tokens', source, start);
    }
  }
  tokens.add(_Token(_TokenKind.end, '', source.length));
  return tokens;
}

final class _FormulaParser {
  _FormulaParser(String source) : _source = source, _tokens = _tokenize(source);

  final String _source;
  final List<_Token> _tokens;
  final Set<String> variables = <String>{};
  var _position = 0;
  var _depth = 0;

  _FormulaNode parse() {
    final node = _parseAdditive();
    if (_peek.kind != _TokenKind.end) {
      _fail('Unexpected token');
    }
    return node;
  }

  _FormulaNode _parseAdditive() {
    var node = _parseMultiplicative();
    while (_peek.kind == _TokenKind.plus || _peek.kind == _TokenKind.minus) {
      final op = _take().kind;
      node = _BinaryNode(op, node, _parseMultiplicative());
    }
    return node;
  }

  _FormulaNode _parseMultiplicative() {
    var node = _parseUnary();
    while (_peek.kind == _TokenKind.multiply || _peek.kind == _TokenKind.divide) {
      final op = _take().kind;
      node = _BinaryNode(op, node, _parseUnary());
    }
    return node;
  }

  _FormulaNode _parseUnary() {
    if (_peek.kind == _TokenKind.plus || _peek.kind == _TokenKind.minus) {
      _enter();
      try {
        final op = _take().kind;
        return _UnaryNode(op, _parseUnary());
      } finally {
        _leave();
      }
    }
    return _parsePrimary();
  }

  _FormulaNode _parsePrimary() {
    final token = _peek;
    switch (token.kind) {
      case _TokenKind.integer:
        _take();
        final value = BigInt.parse(token.text);
        _checkMagnitude(value, 'Integer literal');
        return _IntegerNode(value);
      case _TokenKind.identifier:
        _take();
        variables.add(token.text);
        return _VariableNode(token.text);
      case _TokenKind.leftParen:
        _enter();
        try {
          _take();
          final inner = _parseAdditive();
          if (_peek.kind != _TokenKind.rightParen) _fail('Expected closing parenthesis');
          _take();
          return inner;
        } finally {
          _leave();
        }
      default:
        _fail('Expected an integer, variable, or parenthesized expression');
    }
  }

  void _enter() {
    _depth++;
    if (_depth > _maxParseDepth) {
      _fail('Formula nesting is too deep');
    }
  }

  void _leave() => _depth--;

  _Token get _peek => _tokens[_position];

  _Token _take() => _tokens[_position++];

  Never _fail(String message) =>
      throw FormatException(message, _source, _peek.offset);
}

abstract class _FormulaNode {
  BigInt evaluate(Map<String, BigInt> values);
}

final class _IntegerNode extends _FormulaNode {
  _IntegerNode(this.value);
  final BigInt value;

  @override
  BigInt evaluate(Map<String, BigInt> values) => value;
}

final class _VariableNode extends _FormulaNode {
  _VariableNode(this.name);
  final String name;

  @override
  BigInt evaluate(Map<String, BigInt> values) => values[name]!;
}

final class _UnaryNode extends _FormulaNode {
  _UnaryNode(this.operator, this.operand);
  final _TokenKind operator;
  final _FormulaNode operand;

  @override
  BigInt evaluate(Map<String, BigInt> values) {
    final value = operand.evaluate(values);
    final result = operator == _TokenKind.minus ? -value : value;
    _checkMagnitude(result, 'Intermediate result');
    return result;
  }
}

final class _BinaryNode extends _FormulaNode {
  _BinaryNode(this.operator, this.left, this.right);
  final _TokenKind operator;
  final _FormulaNode left;
  final _FormulaNode right;

  @override
  BigInt evaluate(Map<String, BigInt> values) {
    final a = left.evaluate(values);
    final b = right.evaluate(values);
    late final BigInt result;
    switch (operator) {
      case _TokenKind.plus:
        result = a + b;
        break;
      case _TokenKind.minus:
        result = a - b;
        break;
      case _TokenKind.multiply:
        result = a * b;
        break;
      case _TokenKind.divide:
        if (b == BigInt.zero) throw IntegerDivisionByZeroException();
        if (a.remainder(b) != BigInt.zero) {
          throw FormatException('Division must produce an integer');
        }
        result = a ~/ b;
        break;
      default:
        throw StateError('Invalid binary operator');
    }
    _checkMagnitude(result, 'Intermediate result');
    return result;
  }
}
