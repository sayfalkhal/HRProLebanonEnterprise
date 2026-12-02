#include "file_dialog_channel.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <commdlg.h>

#include <memory>
#include <string>
#include <variant>
#include <vector>

namespace {
using flutter::EncodableValue;
using flutter::MethodCall;
using flutter::MethodChannel;
using flutter::MethodResult;
using flutter::StandardMethodCodec;

std::unique_ptr<MethodChannel<EncodableValue>> g_channel;

std::string ToUtf8(const std::wstring& value) {
  if (value.empty()) return {};
  const int size = WideCharToMultiByte(CP_UTF8, 0, value.data(),
      static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
  std::string result(size, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
      result.data(), size, nullptr, nullptr);
  return result;
}

std::wstring ToWide(const std::string& value) {
  if (value.empty()) return {};
  const int size = MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, nullptr, 0);
  std::wstring result(size, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.c_str(), -1, result.data(), size);
  if (!result.empty() && result.back() == L'\0') result.pop_back();
  return result;
}

void OpenDocument(HWND owner,
                  std::unique_ptr<MethodResult<EncodableValue>> result) {
  std::vector<wchar_t> path(32768, L'\0');
  const wchar_t filter[] =
      L"HR documents (*.pdf;*.jpg;*.jpeg;*.png)\0*.pdf;*.jpg;*.jpeg;*.png\0"
      L"All files (*.*)\0*.*\0\0";
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter;
  dialog.nFilterIndex = 1;
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_EXPLORER |
                 OFN_NOCHANGEDIR;
  if (GetOpenFileNameW(&dialog)) {
    result->Success(EncodableValue(ToUtf8(path.data())));
  } else if (CommDlgExtendedError() == 0) {
    result->Success(EncodableValue());
  } else {
    result->Error("file_dialog_failed", "Windows could not open the selected file.");
  }
}

void OpenProfileImage(HWND owner,
                      std::unique_ptr<MethodResult<EncodableValue>> result) {
  std::vector<wchar_t> path(32768, L'\0');
  const wchar_t filter[] =
      L"Profile photos (*.jpg;*.jpeg;*.png)\0*.jpg;*.jpeg;*.png\0"
      L"All files (*.*)\0*.*\0\0";
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter;
  dialog.nFilterIndex = 1;
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_EXPLORER |
                 OFN_NOCHANGEDIR;
  if (GetOpenFileNameW(&dialog)) {
    result->Success(EncodableValue(ToUtf8(path.data())));
  } else if (CommDlgExtendedError() == 0) {
    result->Success(EncodableValue());
  } else {
    result->Error("file_dialog_failed", "Windows could not open the selected image.");
  }
}

void OpenEmployeeWorkbook(
    HWND owner,
    std::unique_ptr<MethodResult<EncodableValue>> result) {
  std::vector<wchar_t> path(32768, L'\0');
  const wchar_t filter[] =
      L"Excel workbooks (*.xlsx)\0*.xlsx\0All files (*.*)\0*.*\0\0";
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter;
  dialog.nFilterIndex = 1;
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_EXPLORER |
                 OFN_NOCHANGEDIR;
  if (GetOpenFileNameW(&dialog)) {
    result->Success(EncodableValue(ToUtf8(path.data())));
  } else if (CommDlgExtendedError() == 0) {
    result->Success(EncodableValue());
  } else {
    result->Error("file_dialog_failed", "Windows could not open the workbook.");
  }
}

void OpenAttendanceImport(
    HWND owner,
    std::unique_ptr<MethodResult<EncodableValue>> result) {
  std::vector<wchar_t> path(32768, L'\0');
  const wchar_t filter[] =
      L"Attendance imports (*.csv;*.xlsx)\0*.csv;*.xlsx\0"
      L"All files (*.*)\0*.*\0\0";
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter;
  dialog.nFilterIndex = 1;
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_EXPLORER |
                 OFN_NOCHANGEDIR;
  if (GetOpenFileNameW(&dialog)) {
    result->Success(EncodableValue(ToUtf8(path.data())));
  } else if (CommDlgExtendedError() == 0) {
    result->Success(EncodableValue());
  } else {
    result->Error("file_dialog_failed", "Windows could not open the attendance file.");
  }
}

void SaveDocument(HWND owner, const MethodCall<EncodableValue>& call,
                  std::unique_ptr<MethodResult<EncodableValue>> result,
                  bool csv = false) {
  std::string suggested = "employee-document.pdf";
  if (const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments())) {
    const auto found = arguments->find(EncodableValue("suggestedName"));
    if (found != arguments->end()) {
      if (const auto* value = std::get_if<std::string>(&found->second)) {
        if (!value->empty() && value->find_first_of("/\\") == std::string::npos) {
          suggested = *value;
        }
      }
    }
  }
  std::vector<wchar_t> path(32768, L'\0');
  const auto defaultName = ToWide(suggested);
  wcsncpy_s(path.data(), path.size(), defaultName.c_str(), _TRUNCATE);
  const wchar_t* filter = csv
      ? L"CSV files (*.csv)\0*.csv\0All files (*.*)\0*.*\0\0"
      : L"HR documents (*.pdf;*.jpg;*.jpeg;*.png)\0*.pdf;*.jpg;*.jpeg;*.png\0"
        L"All files (*.*)\0*.*\0\0";
  OPENFILENAMEW dialog{};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = filter;
  dialog.nFilterIndex = 1;
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_EXPLORER |
                 OFN_NOCHANGEDIR;
  if (GetSaveFileNameW(&dialog)) {
    result->Success(EncodableValue(ToUtf8(path.data())));
  } else if (CommDlgExtendedError() == 0) {
    result->Success(EncodableValue());
  } else {
    result->Error("file_dialog_failed", "Windows could not select a save location.");
  }
}
}  // namespace

void RegisterWindowsFileDialogChannel(flutter::BinaryMessenger* messenger,
                                      HWND owner) {
  g_channel = std::make_unique<MethodChannel<EncodableValue>>(
      messenger, "hrpro/windows_file_dialog", &StandardMethodCodec::GetInstance());
  g_channel->SetMethodCallHandler(
      [owner](const MethodCall<EncodableValue>& call,
              std::unique_ptr<MethodResult<EncodableValue>> result) {
        if (call.method_name() == "openDocument") {
          OpenDocument(owner, std::move(result));
        } else if (call.method_name() == "openProfileImage") {
          OpenProfileImage(owner, std::move(result));
        } else if (call.method_name() == "openEmployeeWorkbook") {
          OpenEmployeeWorkbook(owner, std::move(result));
        } else if (call.method_name() == "openAttendanceImport") {
          OpenAttendanceImport(owner, std::move(result));
        } else if (call.method_name() == "saveDocument") {
          SaveDocument(owner, call, std::move(result));
        } else if (call.method_name() == "saveCsv") {
          SaveDocument(owner, call, std::move(result), true);
        } else {
          result->NotImplemented();
        }
      });
}
