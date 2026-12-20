#include "flutter_window.h"

#include <optional>

#include "child_window.h"
#include "flutter/generated_plugin_registrant.h"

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
  ChildWindowManager::GetInstance().Initialize(
      flutter_controller_->engine()->messenger(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();
  // 主窗口显示后延迟预热一个隐藏的自定义提取窗口，使首次打开几乎无延迟。
  SetTimer(GetHandle(), kChildWindowPrewarmTimer, 1500, nullptr);

  return true;
}

void FlutterWindow::OnDestroy() {
  ChildWindowManager::GetInstance().Shutdown();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kChildWindowClosedMessage) {
    ChildWindowManager::GetInstance().CleanupClosedWindows();
    return 0;
  }
  if (message == kChildWindowSchedulePrewarmMessage) {
    SetTimer(hwnd, kChildWindowPrewarmTimer, 1200, nullptr);
    return 0;
  }
  if (message == WM_TIMER && wparam == kChildWindowPrewarmTimer) {
    KillTimer(hwnd, kChildWindowPrewarmTimer);
    ChildWindowManager::GetInstance().Prewarm();
    return 0;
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
