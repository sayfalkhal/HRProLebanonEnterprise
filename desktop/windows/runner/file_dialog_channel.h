#ifndef RUNNER_FILE_DIALOG_CHANNEL_H_
#define RUNNER_FILE_DIALOG_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

void RegisterWindowsFileDialogChannel(flutter::BinaryMessenger* messenger,
                                      HWND owner);

#endif  // RUNNER_FILE_DIALOG_CHANNEL_H_
