import 'dart:io';

import 'package:flutter/services.dart';

class PickedEmployeeDocument {
  const PickedEmployeeDocument({
    required this.name,
    required this.contentType,
    required this.bytes,
  });

  final String name;
  final String contentType;
  final List<int> bytes;
}

abstract interface class EmployeeDocumentFiles {
  Future<PickedEmployeeDocument?> pick();
  Future<void> save(String suggestedName, List<int> bytes);
}

abstract interface class AccountingExportFiles {
  Future<bool> saveCsv(String suggestedName, List<int> bytes);
}

final class WindowsAccountingExportFiles implements AccountingExportFiles {
  const WindowsAccountingExportFiles();

  final WindowsFileDialog _dialogs = const WindowsFileDialog();

  @override
  Future<bool> saveCsv(String suggestedName, List<int> bytes) async {
    final safeName = suggestedName
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim();
    final baseName = safeName.isEmpty ? 'payroll-accounting.csv' : safeName;
    final defaultName = baseName.toLowerCase().endsWith('.csv')
        ? baseName
        : '$baseName.csv';
    final path = await _dialogs.saveCsv(defaultName);
    if (path == null) return false;
    final outputPath = path.toLowerCase().endsWith('.csv') ? path : '$path.csv';
    await File(outputPath).writeAsBytes(bytes, flush: true);
    return true;
  }
}

class PickedEmployeeProfilePhoto {
  const PickedEmployeeProfilePhoto({
    required this.contentType,
    required this.bytes,
  });

  final String contentType;
  final List<int> bytes;
}

abstract interface class EmployeeProfilePhotoFiles {
  Future<PickedEmployeeProfilePhoto?> pick();
}

class PickedEmployeeWorkbook {
  const PickedEmployeeWorkbook({required this.name, required this.bytes});

  final String name;
  final List<int> bytes;
}

class PickedAttendanceImport {
  const PickedAttendanceImport({required this.name, required this.bytes});
  final String name;
  final List<int> bytes;
}

abstract interface class AttendanceImportFiles {
  Future<PickedAttendanceImport?> pick();
}

final class WindowsAttendanceImportFiles implements AttendanceImportFiles {
  const WindowsAttendanceImportFiles();
  static const _maxBytes = 5 * 1024 * 1024;
  final WindowsFileDialog _dialogs = const WindowsFileDialog();

  @override
  Future<PickedAttendanceImport?> pick() async {
    final path = await _dialogs.openAttendanceImport();
    if (path == null) return null;
    final extension = path.toLowerCase().split('.').last;
    if (!{'csv', 'xlsx'}.contains(extension)) {
      throw const FormatException('Choose a CSV or Excel .xlsx file.');
    }
    final file = File(path);
    final size = await file.length();
    if (size <= 0 || size > _maxBytes) {
      throw const FormatException('The file must be smaller than 5 MB.');
    }
    return PickedAttendanceImport(
      name: path.split(RegExp(r'[\\/]')).last,
      bytes: await file.readAsBytes(),
    );
  }
}

abstract interface class EmployeeWorkbookFiles {
  Future<PickedEmployeeWorkbook?> pick();
}

final class WindowsEmployeeWorkbookFiles implements EmployeeWorkbookFiles {
  const WindowsEmployeeWorkbookFiles();

  static const _maxBytes = 5 * 1024 * 1024;
  final WindowsFileDialog _dialogs = const WindowsFileDialog();

  @override
  Future<PickedEmployeeWorkbook?> pick() async {
    final path = await _dialogs.openEmployeeWorkbook();
    if (path == null) return null;
    if (!path.toLowerCase().endsWith('.xlsx')) {
      throw const FormatException('Choose an Excel .xlsx workbook.');
    }
    final file = File(path);
    final size = await file.length();
    if (size <= 0 || size > _maxBytes) {
      throw const FormatException('The workbook must be smaller than 5 MB.');
    }
    return PickedEmployeeWorkbook(
      name: path.split(RegExp(r'[\\/]')).last,
      bytes: await file.readAsBytes(),
    );
  }
}

final class WindowsEmployeeProfilePhotoFiles
    implements EmployeeProfilePhotoFiles {
  const WindowsEmployeeProfilePhotoFiles();

  static const _maxBytes = 2 * 1024 * 1024;
  final WindowsFileDialog _dialogs = const WindowsFileDialog();

  @override
  Future<PickedEmployeeProfilePhoto?> pick() async {
    final path = await _dialogs.openProfileImage();
    if (path == null) return null;
    final name = path.split(RegExp(r'[\\/]')).last.toLowerCase();
    final contentType = switch (name.split('.').last) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      _ => throw const FormatException('Choose a JPG or PNG photo.'),
    };
    final file = File(path);
    final size = await file.length();
    if (size <= 0 || size > _maxBytes) {
      throw const FormatException('The photo must be smaller than 2 MB.');
    }
    final bytes = await file.readAsBytes();
    final valid = contentType == 'image/jpeg'
        ? bytes.length >= 3 &&
              bytes[0] == 0xff &&
              bytes[1] == 0xd8 &&
              bytes[2] == 0xff
        : bytes.length >= 8 &&
              bytes.take(8).join(',') == '137,80,78,71,13,10,26,10';
    if (!valid) {
      throw const FormatException(
        'The selected file is not a valid JPG or PNG image.',
      );
    }
    return PickedEmployeeProfilePhoto(contentType: contentType, bytes: bytes);
  }
}

final class WindowsEmployeeDocumentFiles implements EmployeeDocumentFiles {
  const WindowsEmployeeDocumentFiles();

  static const _maxBytes = 10 * 1024 * 1024;
  final WindowsFileDialog _dialogs = const WindowsFileDialog();

  @override
  Future<PickedEmployeeDocument?> pick() async {
    final path = await _dialogs.openDocument();
    if (path == null) return null;
    final name = path.split(RegExp(r'[\\/]')).last;
    final extension = name.split('.').last.toLowerCase();
    final contentType = switch (extension) {
      'pdf' => 'application/pdf',
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      _ => throw const FormatException('Choose a PDF, JPG, JPEG or PNG file.'),
    };
    final file = File(path);
    final size = await file.length();
    if (size <= 0 || size > _maxBytes) {
      throw const FormatException('The file must be smaller than 10 MB.');
    }
    return PickedEmployeeDocument(
      name: name,
      contentType: contentType,
      bytes: await file.readAsBytes(),
    );
  }

  @override
  Future<void> save(String suggestedName, List<int> bytes) async {
    final safeName = suggestedName
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim();
    final path = await _dialogs.saveDocument(
      safeName.isEmpty ? 'employee-document.pdf' : safeName,
    );
    if (path == null) return;
    await File(path).writeAsBytes(bytes, flush: true);
  }
}

abstract interface class EmployeePrintFiles {
  Future<bool> saveAndOpen(String suggestedName, List<int> bytes);
}

final class WindowsEmployeePrintFiles implements EmployeePrintFiles {
  const WindowsEmployeePrintFiles();

  final WindowsFileDialog _dialogs = const WindowsFileDialog();

  @override
  Future<bool> saveAndOpen(String suggestedName, List<int> bytes) async {
    final safeName = suggestedName
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim();
    final defaultName =
        '${safeName.isEmpty ? 'employee-profile' : safeName}.pdf';
    final path = await _dialogs.saveDocument(defaultName);
    if (path == null) return false;
    final outputPath = path.toLowerCase().endsWith('.pdf') ? path : '$path.pdf';
    await File(outputPath).writeAsBytes(bytes, flush: true);
    await Process.start('explorer.exe', [
      outputPath,
    ], mode: ProcessStartMode.detached);
    return true;
  }
}

final class WindowsFileDialog {
  const WindowsFileDialog();

  static const _channel = MethodChannel('hrpro/windows_file_dialog');

  Future<String?> openDocument() =>
      _channel.invokeMethod<String>('openDocument');

  Future<String?> openProfileImage() =>
      _channel.invokeMethod<String>('openProfileImage');

  Future<String?> openEmployeeWorkbook() =>
      _channel.invokeMethod<String>('openEmployeeWorkbook');

  Future<String?> openAttendanceImport() =>
      _channel.invokeMethod<String>('openAttendanceImport');

  Future<String?> saveDocument(String suggestedName) => _channel
      .invokeMethod<String>('saveDocument', {'suggestedName': suggestedName});

  Future<String?> saveCsv(String suggestedName) => _channel
      .invokeMethod<String>('saveCsv', {'suggestedName': suggestedName});
}
