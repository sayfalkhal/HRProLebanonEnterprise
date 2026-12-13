import 'dart:convert';
import 'dart:io';

const directoryUuid =
    '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}';
final _uuid = RegExp('^$directoryUuid\$', caseSensitive: false);
final _code = RegExp(r'^[A-Z0-9_-]{2,20}$');
final _bearer = RegExp(r'^Bearer ([A-Za-z0-9_-]{43})$');

String? bearerToken(HttpRequest request) =>
    _bearer.firstMatch(request.headers.value('authorization') ?? '')?.group(1);

String operationId(HttpRequest request) {
  final value = request.headers.value('x-operation-id')?.toLowerCase();
  if (value == null || !_uuid.hasMatch(value)) {
    throw const FormatException('Invalid operation ID');
  }
  return value;
}

int expectedVersion(HttpRequest request) {
  final value = int.tryParse(request.headers.value('if-match') ?? '');
  if (value == null || value < 1 || value > 2147483647) {
    throw const FormatException('Invalid version');
  }
  return value;
}

Future<Map<String, String>> directoryFields(
  HttpRequest request, {
  bool company = false,
}) async {
  if (request.headers.contentType?.mimeType != 'application/json') {
    throw const FormatException('JSON required');
  }
  final bytes = <int>[];
  await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
    if (bytes.length + chunk.length > 8192) {
      throw const FormatException('Body too large');
    }
    bytes.addAll(chunk);
  });
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map<String, dynamic>) {
    throw const FormatException('Invalid object');
  }
  String field(String name, int max, {String? fallback}) {
    final value = data[name] ?? fallback;
    if (value is! String ||
        value.contains('\u0000') ||
        value.runes.length > max ||
        (fallback == null && value.trim().isEmpty)) {
      throw FormatException('Invalid $name');
    }
    return value.trim();
  }

  final code = field('code', 20).toUpperCase();
  if (!_code.hasMatch(code)) throw const FormatException('Invalid code');
  final fields = {
    'code': code,
    for (final lang in ['ar', 'en', 'fr'])
      'name_$lang': field('name_$lang', 160),
  };
  if (company) {
    for (final key in [
      'tax_number',
      'registration_number',
      'nssf_number',
      'address',
      'phone',
    ]) {
      fields[key] = field(key, key == 'address' ? 320 : 80, fallback: '');
    }
    final currency = field('currency', 3, fallback: 'LBP').toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw const FormatException('Invalid currency');
    }
    fields['currency'] = currency;
  }
  return fields;
}

void jsonReply(HttpResponse response, int status, Map<String, dynamic> value) {
  response.statusCode = status;
  response.write(jsonEncode(value));
}
