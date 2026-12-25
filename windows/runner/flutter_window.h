#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // What closing does, as chosen in the settings (hybridsocial/window,
  // setCloseAction): hide in the tray by the clock, minimize, or quit.
  enum class CloseAction { kTray, kMinimize, kQuit };
  CloseAction close_action_ = CloseAction::kTray;
  bool tray_added_ = false;
  bool quitting_ = false;
  bool rtl_ = false;
  HICON tray_icon_ = nullptr;
  UINT taskbar_created_ = 0;
  // Clicking the tray icon takes the focus first: a window that had it a
  // moment ago counts as in front.
  ULONGLONG deactivated_at_ = 0;
  std::wstring tray_title_ = L"HybridSocial";
  std::wstring show_label_ = L"HybridSocial";
  std::wstring quit_label_ = L"Quit";
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;

  void AddTray();
  void RemoveTray();
  void ShowFromTray();
  void ToggleFromTray();
  void TrayMenu();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
