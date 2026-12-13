import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_documents.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeDocumentRequest {
  EmployeeDocumentRequest(this.store, this.documents);

  final Store store;
  final EmployeeDocuments documents;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/documents(?:/($directoryUuid)(?:/(content|archive))?)?\$',
    caseSensitive: false,
  );
  static final _signedContractFileRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/contracts/($directoryUuid)/signed-file\$',
    caseSensitive: false,
  );
  static final _leaveAttachmentRoute = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)/leaves/($directoryUuid)/attachments(?:/($directoryUuid))?\$',
    caseSensitive: false,
  );
  static const _types = {
    'national_id',
    'passport',
    'contract',
    'certification',
    'medical',
    'other',
  };
  static const _maxBytes = 10 * 1024 * 1024;

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    final signedFileMatch = _signedContractFileRoute.matchAsPrefix(
      request.uri.path,
    );
    final attachmentMatch = _leaveAttachmentRoute.matchAsPrefix(
      request.uri.path,
    );
    final routeMatch = attachmentMatch ?? signedFileMatch ?? match;
    if (routeMatch == null || routeMatch.end != request.uri.path.length) {
      return false;
    }
    final company = routeMatch.group(1)!.toLowerCase();
    final employee = routeMatch.group(2)!.toLowerCase();
    final document = match?.group(3)?.toLowerCase();
    final action = match?.group(4);
    final signedContract = signedFileMatch?.group(3)?.toLowerCase();
    final leave = attachmentMatch?.group(3)?.toLowerCase();
    final attachment = attachmentMatch?.group(4)?.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (leave != null) {
        if (request.method == 'GET' && attachment == null) {
          jsonReply(request.response, 200, {
            'attachments': await documents.list(
              actor: actor,
              company: company,
              employee: employee,
              leaveId: leave,
            ),
          });
          return true;
        }
        if (request.method == 'POST' && attachment == null) {
          final body = await _body(request);
          final payload = _payload(body);
          if (payload.$2['document_type'] != 'medical') {
            throw const FormatException(
              'A medical leave attachment is required',
            );
          }
          final created = await documents.add(
            actor: actor,
            company: company,
            employee: employee,
            operation: operationId(request),
            employeeVersion: expectedVersion(request),
            expiresOn: payload.$1,
            payload: payload.$2,
            leaveId: leave,
          );
          jsonReply(request.response, 201, {'attachment': created});
          return true;
        }
        if (request.method == 'GET' && attachment != null) {
          jsonReply(request.response, 200, {
            'attachment': await documents.download(
              actor: actor,
              company: company,
              employee: employee,
              document: attachment,
              leaveId: leave,
            ),
          });
          return true;
        }
        jsonReply(request.response, 405, {'error': 'method_not_allowed'});
        return true;
      }
      if (signedContract != null) {
        if (request.method != 'POST') {
          jsonReply(request.response, 405, {'error': 'method_not_allowed'});
          return true;
        }
        final body = await _body(request);
        final payload = _payload(body);
        if (payload.$2['document_type'] != 'contract') {
          throw const FormatException('A signed contract file is required');
        }
        final contractVersion = body['contract_version'];
        if (contractVersion is! int || contractVersion < 1) {
          throw const FormatException('Invalid signed contract version');
        }
        final created = await documents.add(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          expiresOn: payload.$1,
          payload: payload.$2,
          signedContractId: signedContract,
          signedContractVersion: contractVersion,
        );
        jsonReply(request.response, 201, {'document': created});
        return true;
      }
      if (request.method == 'GET' && document == null) {
        jsonReply(request.response, 200, {
          'documents': await documents.list(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'POST' && document == null) {
        final body = await _body(request);
        final payload = _payload(body);
        final created = await documents.add(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          expiresOn: payload.$1,
          payload: payload.$2,
        );
        jsonReply(request.response, 201, {'document': created});
        return true;
      }
      if (request.method == 'GET' && document != null && action == 'content') {
        jsonReply(request.response, 200, {
          'document': await documents.download(
            actor: actor,
            company: company,
            employee: employee,
            document: document,
          ),
        });
        return true;
      }
      if (request.method == 'PATCH' &&
          document != null &&
          action == 'archive') {
        final archived = await documents.archive(
          actor: actor,
          company: company,
          employee: employee,
          document: document,
          operation: operationId(request),
          version: expectedVersion(request),
        );
        jsonReply(request.response, 200, {'document': archived});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'employee_conflict'});
        case '23514' || '22023' || '22P02' || '22007':
          jsonReply(request.response, 400, {'error': 'invalid_document'});
        default:
          rethrow;
      }
    }
    return true;
  }

  (String?, Map<String, dynamic>) _payload(Map<String, dynamic> body) {
    final fileName = body['file_name'];
    if (fileName is! String ||
        fileName.trim().isEmpty ||
        fileName.trim().length > 255 ||
        fileName.contains('/') ||
        fileName.contains('\\') ||
        fileName.runes.any((value) => value < 32 || value == 127)) {
      throw const FormatException('Invalid file name');
    }
    final category = body['document_type'];
    if (category is! String || !_types.contains(category)) {
      throw const FormatException('Invalid document type');
    }
    final note = body['note'] ?? '';
    if (note is! String || note.trim().length > 1000) {
      throw const FormatException('Invalid document note');
    }
    final mediaType = body['content_type'];
    if (mediaType is! String ||
        !{'application/pdf', 'image/jpeg', 'image/png'}.contains(mediaType)) {
      throw const FormatException('Unsupported document type');
    }
    final encoded = body['content_base64'];
    if (encoded is! String || encoded.length > 14 * 1024 * 1024) {
      throw const FormatException('Invalid document data');
    }
    late final List<int> bytes;
    try {
      bytes = base64Decode(encoded);
    } on FormatException {
      throw const FormatException('Invalid document data');
    }
    if (bytes.isEmpty ||
        bytes.length > _maxBytes ||
        !_signatureMatches(bytes, mediaType)) {
      throw const FormatException('Unsupported or invalid document contents');
    }
    final extension = fileName.trim().split('.').last.toLowerCase();
    final validExtension = switch (mediaType) {
      'application/pdf' => extension == 'pdf',
      'image/jpeg' => extension == 'jpg' || extension == 'jpeg',
      'image/png' => extension == 'png',
      _ => false,
    };
    if (!validExtension) {
      throw const FormatException('File extension does not match its content');
    }
    String? expiresOn;
    final rawExpiry = body['expires_on'];
    if (rawExpiry != null && rawExpiry != '') {
      if (rawExpiry is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(rawExpiry)) {
        throw const FormatException('Invalid expiry date');
      }
      final parsed = DateTime.tryParse(rawExpiry);
      if (parsed == null ||
          parsed.toIso8601String().substring(0, 10) != rawExpiry) {
        throw const FormatException('Invalid expiry date');
      }
      expiresOn = rawExpiry;
    }
    return (
      expiresOn,
      {
        'file_name': fileName.trim(),
        'content_type': mediaType,
        'document_type': category,
        'note': note.trim(),
        'file_size': bytes.length,
        'content_base64': encoded,
      },
    );
  }

  bool _signatureMatches(List<int> bytes, String mediaType) =>
      switch (mediaType) {
        'application/pdf' =>
          bytes.length >= 5 &&
              bytes[0] == 0x25 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x44 &&
              bytes[3] == 0x46 &&
              bytes[4] == 0x2d,
        'image/jpeg' =>
          bytes.length >= 3 &&
              bytes[0] == 0xff &&
              bytes[1] == 0xd8 &&
              bytes[2] == 0xff,
        'image/png' =>
          bytes.length >= 8 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4e &&
              bytes[3] == 0x47 &&
              bytes[4] == 0x0d &&
              bytes[5] == 0x0a &&
              bytes[6] == 0x1a &&
              bytes[7] == 0x0a,
        _ => false,
      };

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 30)).forEach((chunk) {
      if (bytes.length + chunk.length > 15 * 1024 * 1024) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid document request');
    }
    return body;
  }
}
