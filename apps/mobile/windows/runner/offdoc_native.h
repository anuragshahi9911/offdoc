#ifndef RUNNER_OFFDOC_NATIVE_H_
#define RUNNER_OFFDOC_NATIVE_H_

#include <flutter/flutter_engine.h>
#include <windows.h>

#include <string>
#include <vector>

// "offdoc/native" on Windows: the same channel and methods as OffDocNative.swift (iOS, macOS)
// and MainActivity.kt (Android). PDF work uses qpdf, pictures use WIC, text recognition uses
// Windows.Media.Ocr. Every job runs on a background thread; replies come back to the platform
// thread through a window message (kResultMessage), so the UI never waits on a job.
// Also "offdoc/desktop" (close the window, show a file in Explorer).
namespace offdoc {

constexpr UINT kResultMessage = WM_APP + 0x0D0C;

// Registers both channels. |window| receives kResultMessage.
void Register(flutter::FlutterEngine* engine, HWND window);

// Runs replies queued by finished jobs. Call on the platform thread for kResultMessage.
void DrainResults();

// On exit: gives running jobs up to |ms| to finish writing their files.
void WaitForJobs(DWORD ms);

// Files opened from Explorer (double-click, "Open with", command line, a second launch) or
// dropped on the window. One file opens in the viewer; several are offered to the tools.
void ReceiveFiles(const std::vector<std::wstring>& paths);

}  // namespace offdoc

#endif  // RUNNER_OFFDOC_NATIVE_H_
