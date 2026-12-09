import 'dart:io';

import 'package:test/test.dart';

void main() {
  final request = File('lib/src/infrastructure/employee_document_request.dart')
      .readAsStringSync();
  final data = File('lib/src/data/employee_documents.dart').readAsStringSync();

  final handleStart = request.indexOf('Future<bool> handle(HttpRequest request)');
  final payloadStart = request.indexOf('  (String?, Map<String, dynamic>) _payload(');
  final handle = request.substring(handleStart, payloadStart);
  final payloadStartBody = request.indexOf('  (String?, Map<String, dynamic>) _payload(');
  final signatureStart = request.indexOf('  bool _signatureMatches(');
  final payload = request.substring(payloadStartBody, signatureStart);
  final bodyStart = request.indexOf('  Future<Map<String, dynamic>> _body(');
  final requestBody = request.substring(bodyStart);

  final listStart = data.indexOf('Future<List<Map<String, dynamic>>> list({');
  final addStart = data.indexOf('Future<Map<String, dynamic>> add({', listStart);
  final downloadStart = data.indexOf('Future<Map<String, dynamic>> download({', addStart);
  final archiveStart = data.indexOf('Future<Map<String, dynamic>> archive({', downloadStart);
  final sensitiveStart = data.indexOf('  Future<void> _requireSensitive(');
  final list = data.substring(listStart, addStart);
  final add = data.substring(addStart, downloadStart);
  final download = data.substring(downloadStart, archiveStart);
  final archive = data.substring(archiveStart, sensitiveStart);
  final sensitive = data.substring(sensitiveStart);

  group('employee document request security source contract', () {
    test('routes bind full paths to company, employee, and document UUIDs', () {
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/employees/($directoryUuid)/documents"));
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/employees/($directoryUuid)/contracts/($directoryUuid)/signed-file\$'"));
      expect(request, contains(r"'^/v1/companies/($directoryUuid)/employees/($directoryUuid)/leaves/($directoryUuid)/attachments"));
      expect(handle, contains('routeMatch.end != request.uri.path.length'));
      expect(handle, contains('routeMatch.group(1)!.toLowerCase()'));
      expect(handle, contains('routeMatch.group(2)!.toLowerCase()'));
      expect(handle, contains('final document = match?.group(3)?.toLowerCase()'));
      expect(handle, contains("jsonReply(request.response, 405, {'error': 'method_not_allowed'})"));
    });

    test('rejects unauthenticated requests and binds writes to employee scope', () {
      expect(handle, contains('final token = bearerToken(request)'));
      expect(handle, contains('await store.sessionUser(token)'));
      expect(handle, contains("jsonReply(request.response, 401, {'error': 'unauthorized'})"));
      for (final write in [add, data.substring(data.indexOf('Future<Map<String, dynamic>> archive({'))]) {
        expect(write, contains("permission: 'employee.manage'"));
        expect(write, contains('scopeEmployee: employee'));
        expect(write, contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"));
        expect(write, contains('await _requireSensitive(tx, company, employee)'));
      }
      expect(add, contains('id=CAST(@employee AS uuid)'));
      expect(add, contains('company_id=CAST(@company AS uuid)'));
      expect(add, contains('version=@version FOR UPDATE'));
    });

    test('keeps read and download queries tenant and employee bound', () {
      for (final read in [list, download]) {
        expect(read, contains('await _actor(tx, actor)'));
        expect(read, contains('await _requireSensitive(tx, company, employee)'));
        expect(read, contains('company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'));
      }
      expect(list, contains('AND archived_at IS NULL'));
      expect(list, contains('LIMIT 200'));
      expect(list, contains('payload.remove(\'content_base64\')'));
      expect(list, contains('company: company'));
      expect(list, contains('employee: employee'));
      expect(download, contains('AND id=CAST(@document AS uuid) AND archived_at IS NULL'));
      expect(download, contains('AND leave_id=CAST(@leave AS uuid)'));
      expect(download, contains('if (rows.isEmpty) throw const OperationConflict()'));
      expect(download, contains('await _history('));
      expect(download, contains("action: 'downloaded'"));
      expect(download, contains('return payload;'));
      expect(sensitive, contains("hr.employee_has_access(CAST(@company AS uuid),CAST(@employee AS uuid),'employee.read_sensitive')"));
    });

    test('validates payload names, types, bounded bytes, signatures, and expiry', () {
      expect(payload, contains("fileName.contains('/')"));
      expect(payload, contains("fileName.contains('\\\\')"));
      expect(payload, contains('value < 32 || value == 127'));
      expect(payload, contains('trim().length > 255'));
      expect(payload, contains("!_types.contains(category)"));
      expect(payload, contains("'application/pdf', 'image/jpeg', 'image/png'"));
      expect(payload, contains('encoded.length > 14 * 1024 * 1024'));
      expect(payload, contains('bytes.length > _maxBytes'));
      expect(payload, contains('!_signatureMatches(bytes, mediaType)'));
      expect(payload, contains('File extension does not match its content'));
      expect(payload, contains("RegExp(r'^\\d{4}-\\d{2}-\\d{2}$')"));
      expect(payload, contains("parsed.toIso8601String().substring(0, 10) != rawExpiry"));
      expect(requestBody, contains('request.timeout(const Duration(seconds: 30))'));
      expect(requestBody, contains('bytes.length + chunk.length > 15 * 1024 * 1024'));
      expect(requestBody, contains("mimeType != 'application/json'"));
      expect(requestBody, contains('body is! Map<String, dynamic>'));
    });

    test('encrypts stored content and scopes signed and leave links', () {
      expect(add, contains('cipher.encrypt('));
      expect(add, contains('company: company'));
      expect(add, contains('employee: employee'));
      expect(add, contains('signedContractVersion != null && signedContractVersion < 1'));
      expect(add, contains("payload['document_type'] != 'contract'"));
      expect(add, contains("payload['document_type'] != 'medical'"));
      expect(add, contains('signedContractId != null && leaveId != null'));
      expect(add, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(add, contains('AND employee_id=CAST(@employee AS uuid)'));
      expect(add, contains("contract.single[0] != 'signed'"));
      expect(add, contains('contract.single[1] != signedContractVersion'));
      expect(add, contains('leave_id=CAST(@leave AS uuid)'));
    });

    test('archives only the scoped active document with an idempotent versioned write', () {
      expect(archive, contains("permission: 'employee.manage'"));
      expect(archive, contains('scopeEmployee: employee'));
      expect(archive, contains("scopePermissions: ['employee.manage', 'employee.read_sensitive']"));
      expect(archive, contains('await _requireSensitive(tx, company, employee)'));
      expect(archive, contains("'employee.document.archive'"));
      expect(archive, contains('document,\n      version'));
      expect(archive, contains('WHERE company_id=CAST(@company AS uuid) AND employee_id=CAST(@employee AS uuid)'));
      expect(archive, contains('AND id=CAST(@document AS uuid) AND archived_at IS NULL AND version=@version'));
      expect(archive, contains('UPDATE hr.employee_document SET archived_at=now(),version=version+1'));
      expect(archive, contains('if (changed.isEmpty) throw const OperationConflict()'));
      expect(archive, contains('operation: operation'));
      expect(archive, contains('canonicalInput: jsonEncode(['));
      expect(archive, contains('await _history('));
      expect(archive, contains("action: 'archived'"));
      expect(archive, contains('await _audit('));
      expect(archive, contains("action: 'employee.document_archived'"));
      expect(archive, contains("fields: const ['document']"));
      expect(archive, contains("'archived': true"));
    });
  });
}
