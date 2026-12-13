#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shellapi.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "offdoc_native.h"
#include "utils.h"

namespace {

// Files passed on the command line: Explorer's "Open", "Open with" and double-click.
std::vector<std::wstring> FileArguments() {
  std::vector<std::wstring> files;
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (!argv) return files;
  for (int i = 1; i < argc; i++) {
    std::wstring a = argv[i];
    if (!a.empty() && a[0] != L'-') files.push_back(a);
  }
  ::LocalFree(argv);
  return files;
}

// OffDoc is one window: a second launch hands its files to the first and quits.
bool HandOffToRunningCopy(const std::vector<std::wstring>& files) {
  HWND other = nullptr;
  for (int i = 0; i < 20 && !other; i++) {  // the first copy may still be opening its window
    other = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"OffDoc");
    if (!other) ::Sleep(100);
  }
  if (!other) return false;
  std::wstring joined;
  for (auto& f : files) joined += f + L"\n";
  COPYDATASTRUCT data = {};
  data.dwData = FlutterWindow::kOpenFilesData;
  data.cbData = (DWORD)((joined.size() + 1) * sizeof(wchar_t));
  data.lpData = (void*)joined.c_str();
  DWORD pid = 0;
  ::GetWindowThreadProcessId(other, &pid);
  ::AllowSetForegroundWindow(pid);
  ::SendMessageW(other, WM_COPYDATA, 0, (LPARAM)&data);
  return true;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  auto files = FileArguments();
  HANDLE single = ::CreateMutexW(nullptr, TRUE, L"Local\\com.slothtech.offdoc");
  if (single && ::GetLastError() == ERROR_ALREADY_EXISTS && HandOffToRunningCopy(files)) {
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(80, 60);
  Win32Window::Size size(1100, 800);
  if (!window.Create(L"OffDoc", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  if (!files.empty()) offdoc::ReceiveFiles(files);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // A job still writing when the window closed gets a moment to finish, then the process ends
  // without running static destructors under a detached job thread.
  offdoc::WaitForJobs(3000);
  if (single) ::CloseHandle(single);
  ::ExitProcess(EXIT_SUCCESS);
}
