#include "flutter_window.h"

#include <optional>

#include <shellapi.h>

#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "offdoc_native.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  // OffDoc's engines (PDF, pictures, text recognition) and the window channel.
  offdoc::Register(flutter_controller_->engine(), GetHandle());
  // Files dropped on the window open like files opened from Explorer.
  ::DragAcceptFiles(GetHandle(), TRUE);
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case offdoc::kResultMessage:
      offdoc::DrainResults();
      return 0;
    case WM_GETMINMAXINFO: {
      // Never so small that the layout breaks.
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      UINT dpi = ::GetDpiForWindow(hwnd);
      info->ptMinTrackSize.x = ::MulDiv(480, dpi, 96);
      info->ptMinTrackSize.y = ::MulDiv(620, dpi, 96);
      return 0;
    }
    case WM_DROPFILES: {
      HDROP drop = reinterpret_cast<HDROP>(wparam);
      std::vector<std::wstring> files;
      UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
      for (UINT i = 0; i < count; i++) {
        UINT len = ::DragQueryFileW(drop, i, nullptr, 0);
        std::wstring path(len, L'\0');
        ::DragQueryFileW(drop, i, path.data(), len + 1);
        files.push_back(path);
      }
      ::DragFinish(drop);
      offdoc::ReceiveFiles(files);
      return 0;
    }
    case WM_COPYDATA: {
      auto* data = reinterpret_cast<COPYDATASTRUCT*>(lparam);
      if (data && data->dwData == kOpenFilesData && data->lpData) {
        std::wstring all(static_cast<const wchar_t*>(data->lpData), data->cbData / sizeof(wchar_t));
        std::vector<std::wstring> files;
        size_t start = 0;
        for (size_t i = 0; i < all.size(); i++) {
          if (all[i] == L'\n' || all[i] == L'\0') {
            if (i > start) files.push_back(all.substr(start, i - start));
            start = i + 1;
          }
        }
        if (::IsIconic(hwnd)) ::ShowWindow(hwnd, SW_RESTORE);
        ::SetForegroundWindow(hwnd);
        offdoc::ReceiveFiles(files);
        return TRUE;
      }
      break;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
