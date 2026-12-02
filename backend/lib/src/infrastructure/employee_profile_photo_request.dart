import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/employee_profile_photos.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class EmployeeProfilePhotoRequest {
  EmployeeProfilePhotoRequest(this.store, this.photos);

  final Store store;
  final EmployeeProfilePhotos photos;
  static final _route = RegExp(
    '/v1/companies/($directoryUuid)/employees/($directoryUuid)/photo\$',
    caseSensitive: false,
  );
  static const _maxBytes = 2 * 1024 * 1024;

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final employee = match.group(2)!.toLowerCase();
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (request.method == 'GET') {
        jsonReply(request.response, 200, {
          'photo': await photos.get(
            actor: actor,
            company: company,
            employee: employee,
          ),
        });
        return true;
      }
      if (request.method == 'PUT') {
        final body = await _body(request);
        final contentType = body['content_type'];
        final contentBase64 = body['content_base64'];
        final photoVersion = body['photo_version'];
        if (contentType is! String ||
            !{'image/jpeg', 'image/png'}.contains(contentType) ||
            contentBase64 is! String ||
            contentBase64.length > 2 * ((_maxBytes + 2) ~/ 3) + 4 ||
            photoVersion is! int ||
            photoVersion < 0 ||
            photoVersion > 2147483646) {
          throw const FormatException('Invalid profile photo');
        }
        final bytes = base64Decode(contentBase64);
        if (bytes.isEmpty ||
            bytes.length > _maxBytes ||
            !_signatureMatches(contentType, bytes)) {
          throw const FormatException('Invalid profile photo content');
        }
        final saved = await photos.set(
          actor: actor,
          company: company,
          employee: employee,
          operation: operationId(request),
          employeeVersion: expectedVersion(request),
          photoVersion: photoVersion,
          contentType: contentType,
          bytes: bytes,
        );
        jsonReply(request.response, photoVersion == 0 ? 201 : 200, {
          'photo': saved,
        });
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'employee_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '23514' || '22023' || '22P02':
          jsonReply(request.response, 400, {'error': 'invalid_profile_photo'});
        default:
          rethrow;
      }
    }
    return true;
  }

  bool _signatureMatches(String contentType, List<int> bytes) {
    if (contentType == 'image/jpeg') {
      return bytes.length >= 3 &&
          bytes[0] == 0xff &&
          bytes[1] == 0xd8 &&
          bytes[2] == 0xff;
    }
    const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
    return bytes.length >= pngSignature.length &&
        List<int>.generate(
              pngSignature.length,
              (index) => bytes[index],
            ).toString() ==
            pngSignature.toString();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 10)).forEach((chunk) {
      if (bytes.length + chunk.length > 3 * 1024 * 1024) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final body = jsonDecode(utf8.decode(bytes));
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Invalid profile photo request');
    }
    return body;
  }
}
