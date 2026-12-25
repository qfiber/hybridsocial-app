#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayId = 1;
constexpr UINT kMenuShow = 1;
constexpr UINT kMenuQuit = 2;

std::wstring Wide(const std::string& s) {
  if (s.empty()) return std::wstring();
  const int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  std::wstring w(n, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
  return w;
}

std::string StringArg(const flutter::EncodableMap& args, const char* key, const std::string& fallback) {
  const auto it = args.find(flutter::EncodableValue(key));
  if (it != args.end()) {
    if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
  }
  return fallback;
}

}  // namespace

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

  window_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "hybridsocial/window",
      &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() == "setCloseAction") {
          if (const auto* args = std::get_if<flutter::EncodableMap>(call.arguments())) {
            const std::string action = StringArg(*args, "action", "tray");
            close_action_ = action == "quit"       ? CloseAction::kQuit
                            : action == "minimize" ? CloseAction::kMinimize
                                                   : CloseAction::kTray;
            tray_title_ = Wide(StringArg(*args, "title", "HybridSocial"));
            show_label_ = Wide(StringArg(*args, "show", "HybridSocial"));
            quit_label_ = Wide(StringArg(*args, "quit", "Quit"));
            const auto rtl = args->find(flutter::EncodableValue("rtl"));
            rtl_ = rtl != args->end() && std::get_if<bool>(&rtl->second) != nullptr &&
                   std::get<bool>(rtl->second);
            if (close_action_ == CloseAction::kTray) {
              AddTray();
            } else {
              RemoveTray();
            }
          }
          result->Success();
        } else if (call.method_name() == "show") {
          ShowFromTray();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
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
  RemoveTray();
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kTrayMessage) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
        ToggleFromTray();
        break;
      case WM_RBUTTONUP:
        TrayMenu();
        break;
    }
    return 0;
  }
  // Explorer started again: the icon has to be added again.
  if (taskbar_created_ != 0 && message == taskbar_created_ && tray_added_) {
    tray_added_ = false;
    AddTray();
  }
  if (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE) {
    deactivated_at_ = GetTickCount64();
  }
  if (message == WM_CLOSE && !quitting_) {
    if (close_action_ == CloseAction::kTray && tray_added_) {
      ShowWindow(hwnd, SW_HIDE);
      return 0;
    }
    if (close_action_ != CloseAction::kQuit) {
      ShowWindow(hwnd, SW_MINIMIZE);
      return 0;
    }
  }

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
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::AddTray() {
  if (tray_icon_ == nullptr) {
    tray_icon_ = static_cast<HICON>(LoadImageW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
                                               GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = GetHandle();
  nid.uID = kTrayId;
  nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid.uCallbackMessage = kTrayMessage;
  nid.hIcon = tray_icon_;
  wcsncpy_s(nid.szTip, tray_title_.c_str(), _TRUNCATE);
  const BOOL ok = Shell_NotifyIconW(tray_added_ ? NIM_MODIFY : NIM_ADD, &nid);
  if (!tray_added_) tray_added_ = ok == TRUE;
}

void FlutterWindow::RemoveTray() {
  if (tray_added_) {
    NOTIFYICONDATAW nid = {};
    nid.cbSize = sizeof(nid);
    nid.hWnd = GetHandle();
    nid.uID = kTrayId;
    Shell_NotifyIconW(NIM_DELETE, &nid);
    tray_added_ = false;
  }
  if (tray_icon_ != nullptr) {
    DestroyIcon(tray_icon_);
    tray_icon_ = nullptr;
  }
}

void FlutterWindow::ShowFromTray() {
  const HWND hwnd = GetHandle();
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(hwnd);
}

void FlutterWindow::ToggleFromTray() {
  const HWND hwnd = GetHandle();
  const bool in_front = IsWindowVisible(hwnd) && !IsIconic(hwnd) &&
                        (GetForegroundWindow() == hwnd || GetTickCount64() - deactivated_at_ < 400);
  if (in_front) {
    ShowWindow(hwnd, SW_HIDE);
  } else {
    ShowFromTray();
  }
}

void FlutterWindow::TrayMenu() {
  const HWND hwnd = GetHandle();
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, kMenuShow, show_label_.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuQuit, quit_label_.c_str());
  POINT at;
  GetCursorPos(&at);
  // Without this the menu stays open when clicked away from.
  SetForegroundWindow(hwnd);
  const UINT chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | (rtl_ ? TPM_LAYOUTRTL : 0),
                                     at.x, at.y, 0, hwnd, nullptr);
  PostMessage(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);
  if (chosen == kMenuShow) {
    ShowFromTray();
  } else if (chosen == kMenuQuit) {
    quitting_ = true;
    PostMessage(hwnd, WM_CLOSE, 0, 0);
  }
}
