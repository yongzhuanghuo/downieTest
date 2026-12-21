#ifndef RUNNER_CHILD_WINDOW_H_
#define RUNNER_CHILD_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

#include "win32_window.h"

// 子窗口销毁后通知主窗口在消息循环里清理 Manager 的 entries。
constexpr UINT kChildWindowClosedMessage = WM_APP + 0x51;
// 子窗口关闭后通知主窗口重新预热空闲的自定义提取窗口。
constexpr UINT kChildWindowSchedulePrewarmMessage = WM_APP + 0x52;
// 主窗口定时器：延迟预热，避免抢占主窗口首帧。
constexpr UINT kChildWindowPrewarmTimer = 0x52;
constexpr UINT kChildWindowPrewarmHelpTimer = 0x53;
constexpr UINT kChildWindowPrewarmPreferencesTimer = 0x54;
constexpr UINT kChildWindowPrewarmHistoryTimer = 0x55;

class ChildWindowManager;

/// 独立子窗口（自定义提取、帮助）：每个窗口持有自己的 Flutter 引擎。
class ChildWindow : public Win32Window {
 public:
  ChildWindow(ChildWindowManager* manager,
              std::string window_id,
              std::string session_id,
              std::string type,
              std::string payload,
              bool prewarmed = false);
  ~ChildWindow() override;

  void Focus();
  void SelectTopic(const std::string& topic);
  void RebindSession(const std::string& session_id);
  void SendOpenUge(const std::string& url, bool auto_open);
  void SendOpenHelp(const std::string& topic);
  void SendOpenPrefs();
  void SendOpenHistory();
  const std::string& session_id() const { return session_id_; }
  const std::string& type() const { return type_; }
  bool is_prewarmed() const { return prewarmed_; }
  bool is_prewarm_ready() const { return prewarmed_ && dart_ready_; }

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window,
                         UINT const message,
                         WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void RegisterChildPlugins();
  void HandleChildCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  ChildWindowManager* manager_;
  std::string window_id_;
  std::string session_id_;
  std::string type_;
  std::string payload_;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      bridge_channel_;
  bool created_ = false;
  bool destroying_ = false;
  bool destroy_notified_ = false;
  bool allow_close_ = false;
  bool prewarmed_ = false;
  bool dart_ready_ = false;
  bool pending_open_ = false;
  std::string pending_url_;
  bool pending_auto_ = false;
  bool pending_topic_ = false;
  std::string pending_topic_value_;
  bool pending_help_ = false;
  std::string pending_help_topic_;
  bool pending_prefs_ = false;
  bool pending_history_ = false;
};

/// 管理所有独立子窗口，并把子窗口调用转发给主引擎的 `downie6/windows` 通道。
class ChildWindowManager {
 public:
  static ChildWindowManager& GetInstance();

  void Initialize(flutter::BinaryMessenger* main_messenger, HWND main_window);
  void Shutdown();
  void CleanupClosedWindows();
  void PrewarmUge();
  void PrewarmHelp();
  void PrewarmPreferences();
  void PrewarmHistory();
  bool RecycleChild(const std::string& window_id);
  void NotifyRecycled(const std::string& window_id,
                      const std::string& old_session_id);

  void ForwardToMain(
      const std::string& session_id,
      const std::string& method,
      const flutter::EncodableValue& payload,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void OnChildDestroyed(const std::string& window_id,
                        const std::string& session_id);

 private:
  ChildWindowManager() = default;
  ~ChildWindowManager() = default;

  void HandleMainCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  std::string CreateChildWindow(const flutter::EncodableMap& args,
                                std::string* error,
                                bool prewarm = false);
  bool FocusWindow(const std::string& session_id, const std::string& topic);
  std::string GenerateWindowId();

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      main_channel_;
  HWND main_window_ = nullptr;
  int next_id_ = 0;
  bool shutting_down_ = false;
  std::map<std::string, std::unique_ptr<ChildWindow>> windows_;
  std::vector<std::string> pending_removals_;
  std::string prewarmed_uge_window_id_;
  std::string prewarmed_help_window_id_;
  std::string prewarmed_preferences_window_id_;
  std::string prewarmed_history_window_id_;
};

#endif  // RUNNER_CHILD_WINDOW_H_
