#include "child_window.h"

#include <flutter/encodable_value.h>
#include <flutter/method_call.h>
#include <flutter/method_result.h>
#include <flutter_inappwebview_windows/flutter_inappwebview_windows_plugin_c_api.h>
#include <url_launcher_windows/url_launcher_windows.h>

#include <algorithm>
#include <optional>
#include <utility>

namespace {

const flutter::EncodableValue* FindValue(const flutter::EncodableMap& map,
                                         const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  return it == map.end() ? nullptr : &it->second;
}

std::string GetString(const flutter::EncodableMap& map,
                      const char* key,
                      const std::string& fallback = std::string()) {
  const auto* value = FindValue(map, key);
  if (value == nullptr) return fallback;
  if (const auto* text = std::get_if<std::string>(value)) return *text;
  return fallback;
}

bool GetBool(const flutter::EncodableMap& map,
             const char* key,
             bool fallback) {
  const auto* value = FindValue(map, key);
  if (value == nullptr) return fallback;
  if (const auto* flag = std::get_if<bool>(value)) return *flag;
  return fallback;
}

double GetDouble(const flutter::EncodableMap& map,
                 const char* key,
                 double fallback) {
  const auto* value = FindValue(map, key);
  if (value == nullptr) return fallback;
  if (const auto* number = std::get_if<double>(value)) return *number;
  if (const auto* number32 = std::get_if<int32_t>(value)) return *number32;
  if (const auto* number64 = std::get_if<int64_t>(value)) {
    return static_cast<double>(*number64);
  }
  return fallback;
}

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                                       static_cast<int>(input.size()),
                                       nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring output(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                      static_cast<int>(input.size()), output.data(), size);
  return output;
}

/// 把主引擎的异步结果原样回传给子引擎。
class RelayMethodResult
    : public flutter::MethodResult<flutter::EncodableValue> {
 public:
  explicit RelayMethodResult(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> target)
      : target_(std::move(target)) {}

 protected:
  void SuccessInternal(const flutter::EncodableValue* result) override {
    if (!target_) return;
    if (result != nullptr) {
      target_->Success(*result);
    } else {
      target_->Success();
    }
    target_.reset();
  }

  void ErrorInternal(const std::string& error_code,
                     const std::string& error_message,
                     const flutter::EncodableValue* error_details) override {
    if (!target_) return;
    if (error_details != nullptr) {
      target_->Error(error_code, error_message, *error_details);
    } else {
      target_->Error(error_code, error_message);
    }
    target_.reset();
  }

  void NotImplementedInternal() override {
    if (!target_) return;
    target_->NotImplemented();
    target_.reset();
  }

 private:
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> target_;
};

}  // namespace

ChildWindow::ChildWindow(ChildWindowManager* manager,
                         std::string window_id,
                         std::string session_id,
                         std::string type,
                         std::string payload,
                         bool prewarmed)
    : manager_(manager),
      window_id_(std::move(window_id)),
      session_id_(std::move(session_id)),
      type_(std::move(type)),
      payload_(std::move(payload)),
      prewarmed_(prewarmed) {}

ChildWindow::~ChildWindow() = default;

bool ChildWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  RECT frame = GetClientArea();
  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(
      std::vector<std::string>{"multi_window", window_id_, payload_});
  controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project);
  if (!controller_->engine() || !controller_->view()) {
    controller_.reset();
    return false;
  }
  RegisterChildPlugins();
  SetChildContent(controller_->view()->GetNativeWindow());

  bridge_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          controller_->engine()->messenger(), "downie4/window_bridge",
          &flutter::StandardMethodCodec::GetInstance());
  bridge_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleChildCall(call, std::move(result)); });

  const bool prewarm = prewarmed_;
  controller_->engine()->SetNextFrameCallback([hwnd = GetHandle(), prewarm]() {
    if (prewarm) return;
    if (hwnd != nullptr && IsWindow(hwnd)) {
      ShowWindow(hwnd, SW_SHOWNORMAL);
      SetForegroundWindow(hwnd);
    }
  });
  controller_->ForceRedraw();
  created_ = true;
  return true;
}

void ChildWindow::OnDestroy() {
  // Win32Window::Create() 开头会调用一次 Destroy()，此时窗口还没创建，
  // 不能通知主窗口「已关闭」，否则刚创建的子窗口会被立刻清理掉。
  destroying_ = true;
  if (bridge_channel_) {
    bridge_channel_->SetMethodCallHandler(nullptr);
    bridge_channel_.reset();
  }
  if (controller_) {
    controller_.reset();
  }
  if (created_ && !destroy_notified_) {
    destroy_notified_ = true;
    if (manager_ != nullptr) {
      manager_->OnChildDestroyed(window_id_, session_id_);
    }
  }
  Win32Window::OnDestroy();
}

void ChildWindow::RegisterChildPlugins() {
  auto* engine = controller_->engine();
  if (type_ == "uge") {
    FlutterInappwebviewWindowsPluginCApiRegisterWithRegistrar(
        engine->GetRegistrarForPlugin(
            "FlutterInappwebviewWindowsPluginCApi"));
  }
  if (type_ == "uge" || type_ == "help" || type_ == "support") {
    UrlLauncherWindowsRegisterWithRegistrar(
        engine->GetRegistrarForPlugin("UrlLauncherWindows"));
  }
}

void ChildWindow::Focus() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  }
  ShowWindow(hwnd, SW_SHOW);
  SetForegroundWindow(hwnd);
  BringWindowToTop(hwnd);
  SetFocus(hwnd);
}

void ChildWindow::SelectTopic(const std::string& topic) {
  if (destroying_ || topic.empty()) return;
  if (!dart_ready_ || !bridge_channel_) {
    // 复用尚未完成初始化的预热窗口：等 Dart 设好通道处理器后再发。
    pending_topic_ = true;
    pending_topic_value_ = topic;
    return;
  }
  bridge_channel_->InvokeMethod(
      "selectTopic",
      std::make_unique<flutter::EncodableValue>(topic));
}

void ChildWindow::RebindSession(const std::string& session_id) {
  session_id_ = session_id;
  allow_close_ = false;
  destroy_notified_ = false;
  prewarmed_ = false;
  pending_open_ = false;
  pending_url_.clear();
  pending_auto_ = false;
  pending_topic_ = false;
  pending_topic_value_.clear();
  pending_help_ = false;
  pending_help_topic_.clear();
  pending_prefs_ = false;
  pending_history_ = false;
}

void ChildWindow::SendOpenUge(const std::string& url, bool auto_open) {
  if (destroying_) return;
  if (!dart_ready_ || !bridge_channel_) {
    // 预热窗口还在启动：先记下，收到 ugeReady 后再补发。
    pending_open_ = true;
    pending_url_ = url;
    pending_auto_ = auto_open;
    return;
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("url")] = flutter::EncodableValue(url);
  args[flutter::EncodableValue("auto")] = flutter::EncodableValue(auto_open);
  bridge_channel_->InvokeMethod(
      "openUge",
      std::make_unique<flutter::EncodableValue>(std::move(args)));
}

void ChildWindow::SendOpenHelp(const std::string& topic) {
  if (destroying_) return;
  if (!dart_ready_ || !bridge_channel_) {
    pending_help_ = true;
    pending_help_topic_ = topic;
    return;
  }
  bridge_channel_->InvokeMethod(
      "openHelp",
      std::make_unique<flutter::EncodableValue>(topic));
}

void ChildWindow::SendOpenPrefs() {
  if (destroying_) return;
  if (!dart_ready_ || !bridge_channel_) {
    pending_prefs_ = true;
    return;
  }
  bridge_channel_->InvokeMethod("openPrefs", nullptr);
}

void ChildWindow::SendOpenHistory() {
  if (destroying_) return;
  if (!dart_ready_ || !bridge_channel_) {
    pending_history_ = true;
    return;
  }
  bridge_channel_->InvokeMethod("openHistory", nullptr);
}

void ChildWindow::HandleChildCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "ugeReady" ||
      call.method_name() == "helpReady" ||
      call.method_name() == "prefsReady" ||
      call.method_name() == "historyReady") {
    dart_ready_ = true;
    result->Success();
    if (pending_open_) {
      const std::string url = pending_url_;
      const bool auto_open = pending_auto_;
      pending_open_ = false;
      pending_url_.clear();
      pending_auto_ = false;
      SendOpenUge(url, auto_open);
    }
    if (pending_topic_) {
      const std::string topic = pending_topic_value_;
      pending_topic_ = false;
      pending_topic_value_.clear();
      SelectTopic(topic);
    }
    if (pending_help_) {
      const std::string topic = pending_help_topic_;
      pending_help_ = false;
      pending_help_topic_.clear();
      SendOpenHelp(topic);
    }
    if (pending_prefs_) {
      pending_prefs_ = false;
      SendOpenPrefs();
    }
    if (pending_history_) {
      pending_history_ = false;
      SendOpenHistory();
    }
    return;
  }
  if (call.method_name() == "closeSelf") {
    allow_close_ = true;
    HWND hwnd = GetHandle();
    if (hwnd != nullptr) {
      PostMessage(hwnd, WM_CLOSE, 0, 0);
    }
    result->Success();
    return;
  }
  if (call.method_name() == "callMain") {
    const auto* arguments = call.arguments();
    const auto* args = arguments == nullptr
                           ? nullptr
                           : std::get_if<flutter::EncodableMap>(arguments);
    if (args == nullptr) {
      result->Error("BAD_CALL", "无效调用");
      return;
    }
    const std::string method = GetString(*args, "method");
    if (method.empty()) {
      result->Error("BAD_CALL", "缺少调用方法");
      return;
    }
    flutter::EncodableValue payload;
    if (const auto* value = FindValue(*args, "payload")) {
      payload = *value;
    }
    if (manager_ == nullptr) {
      result->Error("NO_BRIDGE", "主窗口不可用");
      return;
    }
    manager_->ForwardToMain(session_id_, method, payload, std::move(result));
    return;
  }
  result->NotImplemented();
}

LRESULT ChildWindow::MessageHandler(HWND hwnd,
                                    UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  if (message == WM_CLOSE && !destroying_) {
    if (type_ == "uge" && !allow_close_ && bridge_channel_) {
      // 自定义提取窗口由 Dart 侧确认是否关闭（未添加结果提醒），确认后走 closeSelf。
      bridge_channel_->InvokeMethod("requestClose", nullptr);
      return 0;
    }
    const std::string old_session = session_id_;
    if (manager_ != nullptr && manager_->RecycleChild(window_id_)) {
      // 关闭改为隐藏并复用：Flutter 引擎与 WebView 保持存活，关闭立即生效，
      // 下次打开也无需重新创建引擎。
      ShowWindow(hwnd, SW_HIDE);
      prewarmed_ = true;
      allow_close_ = false;
      pending_open_ = false;
      pending_url_.clear();
      pending_auto_ = false;
      pending_topic_ = false;
      pending_topic_value_.clear();
      pending_help_ = false;
      pending_help_topic_.clear();
      pending_prefs_ = false;
      pending_history_ = false;
      session_id_.clear();
      manager_->NotifyRecycled(window_id_, old_session);
      return 0;
    }
  }
  if (controller_ && !destroying_) {
    std::optional<LRESULT> result =
        controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) {
      return *result;
    }
  }
  if (message == WM_FONTCHANGE && controller_ && !destroying_ &&
      controller_->engine()) {
    controller_->engine()->ReloadSystemFonts();
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

ChildWindowManager& ChildWindowManager::GetInstance() {
  static ChildWindowManager instance;
  return instance;
}

void ChildWindowManager::Initialize(flutter::BinaryMessenger* main_messenger,
                                    HWND main_window) {
  main_window_ = main_window;
  shutting_down_ = false;
  main_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          main_messenger, "downie4/windows",
          &flutter::StandardMethodCodec::GetInstance());
  main_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleMainCall(call, std::move(result)); });
}

void ChildWindowManager::PrewarmUge() {
  if (shutting_down_ || main_window_ == nullptr) return;
  if (!prewarmed_uge_window_id_.empty()) {
    auto it = windows_.find(prewarmed_uge_window_id_);
    if (it != windows_.end() && it->second && it->second->is_prewarmed()) {
      return;
    }
    prewarmed_uge_window_id_.clear();
  }
  for (const auto& entry : windows_) {
    if (entry.second && entry.second->type() == "uge" &&
        !entry.second->is_prewarmed()) {
      return;
    }
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("sessionId")] = flutter::EncodableValue("");
  args[flutter::EncodableValue("type")] = flutter::EncodableValue("uge");
  args[flutter::EncodableValue("title")] =
      flutter::EncodableValue("用户自定义视频提取");
  args[flutter::EncodableValue("width")] = flutter::EncodableValue(1010.0);
  args[flutter::EncodableValue("height")] = flutter::EncodableValue(584.0);
  args[flutter::EncodableValue("payload")] = flutter::EncodableValue(
      "{\"type\":\"uge\",\"url\":\"\",\"auto\":false}");
  std::string error;
  const std::string id = CreateChildWindow(args, &error, true);
  if (!id.empty()) prewarmed_uge_window_id_ = id;
}

void ChildWindowManager::PrewarmHelp() {
  if (shutting_down_ || main_window_ == nullptr) return;
  if (!prewarmed_help_window_id_.empty()) {
    auto it = windows_.find(prewarmed_help_window_id_);
    if (it != windows_.end() && it->second && it->second->is_prewarmed()) {
      return;
    }
    prewarmed_help_window_id_.clear();
  }
  for (const auto& entry : windows_) {
    if (entry.second && entry.second->type() == "help" &&
        !entry.second->is_prewarmed()) {
      return;
    }
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("sessionId")] = flutter::EncodableValue("");
  args[flutter::EncodableValue("type")] = flutter::EncodableValue("help");
  args[flutter::EncodableValue("title")] = flutter::EncodableValue("帮助");
  args[flutter::EncodableValue("width")] = flutter::EncodableValue(920.0);
  args[flutter::EncodableValue("height")] = flutter::EncodableValue(620.0);
  args[flutter::EncodableValue("payload")] =
      flutter::EncodableValue("{\"type\":\"help\"}");
  std::string error;
  const std::string id = CreateChildWindow(args, &error, true);
  if (!id.empty()) prewarmed_help_window_id_ = id;
}

void ChildWindowManager::PrewarmPreferences() {
  if (shutting_down_ || main_window_ == nullptr) return;
  if (!prewarmed_preferences_window_id_.empty()) {
    auto it = windows_.find(prewarmed_preferences_window_id_);
    if (it != windows_.end() && it->second && it->second->is_prewarmed()) {
      return;
    }
    prewarmed_preferences_window_id_.clear();
  }
  for (const auto& entry : windows_) {
    if (entry.second && entry.second->type() == "preferences" &&
        !entry.second->is_prewarmed()) {
      return;
    }
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("sessionId")] = flutter::EncodableValue("");
  args[flutter::EncodableValue("type")] =
      flutter::EncodableValue("preferences");
  args[flutter::EncodableValue("title")] = flutter::EncodableValue("偏好设置");
  args[flutter::EncodableValue("width")] = flutter::EncodableValue(940.0);
  args[flutter::EncodableValue("height")] = flutter::EncodableValue(630.0);
  args[flutter::EncodableValue("payload")] =
      flutter::EncodableValue("{\"type\":\"preferences\"}");
  std::string error;
  const std::string id = CreateChildWindow(args, &error, true);
  if (!id.empty()) prewarmed_preferences_window_id_ = id;
}

void ChildWindowManager::PrewarmHistory() {
  if (shutting_down_ || main_window_ == nullptr) return;
  if (!prewarmed_history_window_id_.empty()) {
    auto it = windows_.find(prewarmed_history_window_id_);
    if (it != windows_.end() && it->second && it->second->is_prewarmed()) {
      return;
    }
    prewarmed_history_window_id_.clear();
  }
  for (const auto& entry : windows_) {
    if (entry.second && entry.second->type() == "history" &&
        !entry.second->is_prewarmed()) {
      return;
    }
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("sessionId")] = flutter::EncodableValue("");
  args[flutter::EncodableValue("type")] = flutter::EncodableValue("history");
  args[flutter::EncodableValue("title")] = flutter::EncodableValue("历史记录");
  args[flutter::EncodableValue("width")] = flutter::EncodableValue(940.0);
  args[flutter::EncodableValue("height")] = flutter::EncodableValue(600.0);
  args[flutter::EncodableValue("payload")] =
      flutter::EncodableValue("{\"type\":\"history\"}");
  std::string error;
  const std::string id = CreateChildWindow(args, &error, true);
  if (!id.empty()) prewarmed_history_window_id_ = id;
}

bool ChildWindowManager::RecycleChild(const std::string& window_id) {
  auto it = windows_.find(window_id);
  if (it == windows_.end() || !it->second) return false;
  const std::string type = it->second->type();
  std::string* slot = nullptr;
  if (type == "uge") {
    slot = &prewarmed_uge_window_id_;
  } else if (type == "help") {
    slot = &prewarmed_help_window_id_;
  } else if (type == "preferences") {
    slot = &prewarmed_preferences_window_id_;
  } else if (type == "history") {
    slot = &prewarmed_history_window_id_;
  } else {
    return false;
  }
  if (!slot->empty()) {
    auto current = windows_.find(*slot);
    if (current != windows_.end() && current->second &&
        current->second->is_prewarmed()) {
      return *slot == window_id;
    }
    slot->clear();
  }
  *slot = window_id;
  return true;
}

void ChildWindowManager::NotifyRecycled(const std::string& window_id,
                                        const std::string& old_session_id) {
  if (shutting_down_ || !main_channel_) return;
  flutter::EncodableMap args;
  args[flutter::EncodableValue("windowId")] = flutter::EncodableValue(window_id);
  args[flutter::EncodableValue("sessionId")] =
      flutter::EncodableValue(old_session_id);
  main_channel_->InvokeMethod(
      "onWindowClosed",
      std::make_unique<flutter::EncodableValue>(std::move(args)));
}

void ChildWindowManager::Shutdown() {
  shutting_down_ = true;
  prewarmed_uge_window_id_.clear();
  prewarmed_help_window_id_.clear();
  prewarmed_preferences_window_id_.clear();
  prewarmed_history_window_id_.clear();
  if (main_channel_) {
    main_channel_->SetMethodCallHandler(nullptr);
    main_channel_.reset();
  }
  auto windows = std::move(windows_);
  windows_.clear();
  pending_removals_.clear();
  for (auto& entry : windows) {
    if (entry.second) {
      entry.second->Destroy();
    }
  }
  main_window_ = nullptr;
}

void ChildWindowManager::CleanupClosedWindows() {
  auto ids = std::move(pending_removals_);
  pending_removals_.clear();
  for (const auto& id : ids) {
    windows_.erase(id);
  }
}

void ChildWindowManager::ForwardToMain(
    const std::string& session_id,
    const std::string& method,
    const flutter::EncodableValue& payload,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!main_channel_) {
    result->Error("NO_BRIDGE", "主窗口不可用");
    return;
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("sessionId")] =
      flutter::EncodableValue(session_id);
  args[flutter::EncodableValue("method")] = flutter::EncodableValue(method);
  args[flutter::EncodableValue("payload")] = payload;
  main_channel_->InvokeMethod(
      "windowCall", std::make_unique<flutter::EncodableValue>(std::move(args)),
      std::make_unique<RelayMethodResult>(std::move(result)));
}

void ChildWindowManager::OnChildDestroyed(const std::string& window_id,
                                          const std::string& session_id) {
  if (shutting_down_) return;
  pending_removals_.push_back(window_id);
  if (prewarmed_uge_window_id_ == window_id) {
    prewarmed_uge_window_id_.clear();
  }
  if (prewarmed_help_window_id_ == window_id) {
    prewarmed_help_window_id_.clear();
  }
  if (prewarmed_preferences_window_id_ == window_id) {
    prewarmed_preferences_window_id_.clear();
  }
  if (prewarmed_history_window_id_ == window_id) {
    prewarmed_history_window_id_.clear();
  }
  if (main_window_ != nullptr) {
    PostMessage(main_window_, kChildWindowClosedMessage, 0, 0);
    PostMessage(main_window_, kChildWindowSchedulePrewarmMessage, 0, 0);
  }
  if (main_channel_) {
    flutter::EncodableMap args;
    args[flutter::EncodableValue("windowId")] =
        flutter::EncodableValue(window_id);
    args[flutter::EncodableValue("sessionId")] =
        flutter::EncodableValue(session_id);
    main_channel_->InvokeMethod(
        "onWindowClosed",
        std::make_unique<flutter::EncodableValue>(std::move(args)));
  }
}

void ChildWindowManager::HandleMainCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (call.method_name() == "createWindow") {
    const auto* arguments = call.arguments();
    const auto* args = arguments == nullptr
                           ? nullptr
                           : std::get_if<flutter::EncodableMap>(arguments);
    if (args == nullptr) {
      result->Error("BAD_ARGS", "创建窗口参数无效");
      return;
    }
    const std::string type = GetString(*args, "type");
    // 复用预热/已回收窗口时即使子引擎尚未 ready 也先显示窗口，
    // 打开参数会排队到 Dart 侧 ready 后再补发；关闭只是隐藏，不销毁引擎。
    if (type == "uge" && !prewarmed_uge_window_id_.empty()) {
      auto it = windows_.find(prewarmed_uge_window_id_);
      if (it != windows_.end() && it->second &&
          it->second->is_prewarmed()) {
        const std::string window_id = it->first;
        const std::string session_id = GetString(*args, "sessionId");
        const std::string url = GetString(*args, "url");
        const bool auto_open = GetBool(*args, "auto", false);
        ChildWindow* child = it->second.get();
        child->RebindSession(session_id);
        prewarmed_uge_window_id_.clear();
        child->Focus();
        child->SendOpenUge(url, auto_open);
        result->Success(flutter::EncodableValue(window_id));
        return;
      }
    }
    if (type == "help" && !prewarmed_help_window_id_.empty()) {
      auto it = windows_.find(prewarmed_help_window_id_);
      if (it != windows_.end() && it->second &&
          it->second->is_prewarmed()) {
        const std::string window_id = it->first;
        const std::string session_id = GetString(*args, "sessionId");
        const std::string topic = GetString(*args, "topic");
        ChildWindow* child = it->second.get();
        child->RebindSession(session_id);
        prewarmed_help_window_id_.clear();
        child->Focus();
        child->SendOpenHelp(topic);
        result->Success(flutter::EncodableValue(window_id));
        return;
      }
    }
    if (type == "preferences" && !prewarmed_preferences_window_id_.empty()) {
      auto it = windows_.find(prewarmed_preferences_window_id_);
      if (it != windows_.end() && it->second &&
          it->second->is_prewarmed()) {
        const std::string window_id = it->first;
        const std::string session_id = GetString(*args, "sessionId");
        ChildWindow* child = it->second.get();
        child->RebindSession(session_id);
        prewarmed_preferences_window_id_.clear();
        child->Focus();
        child->SendOpenPrefs();
        result->Success(flutter::EncodableValue(window_id));
        return;
      }
    }
    if (type == "history" && !prewarmed_history_window_id_.empty()) {
      auto it = windows_.find(prewarmed_history_window_id_);
      if (it != windows_.end() && it->second &&
          it->second->is_prewarmed()) {
        const std::string window_id = it->first;
        const std::string session_id = GetString(*args, "sessionId");
        ChildWindow* child = it->second.get();
        child->RebindSession(session_id);
        prewarmed_history_window_id_.clear();
        child->Focus();
        child->SendOpenHistory();
        result->Success(flutter::EncodableValue(window_id));
        return;
      }
    }
    std::string error;
    const std::string window_id = CreateChildWindow(*args, &error);
    if (window_id.empty()) {
      result->Error("CREATE_FAILED",
                    error.empty() ? "创建子窗口失败" : error);
      return;
    }
    result->Success(flutter::EncodableValue(window_id));
    return;
  }
  if (call.method_name() == "focusWindow") {
    const auto* arguments = call.arguments();
    const auto* args = arguments == nullptr
                           ? nullptr
                           : std::get_if<flutter::EncodableMap>(arguments);
    const std::string session_id =
        args == nullptr ? std::string() : GetString(*args, "sessionId");
    const std::string topic =
        args == nullptr ? std::string() : GetString(*args, "topic");
    const bool focused =
        !session_id.empty() && FocusWindow(session_id, topic);
    result->Success(flutter::EncodableValue(focused));
    return;
  }
  result->NotImplemented();
}

std::string ChildWindowManager::CreateChildWindow(
    const flutter::EncodableMap& args, std::string* error, bool prewarm) {
  const std::string session_id = GetString(args, "sessionId");
  const std::string type = GetString(args, "type");
  const std::string title_utf8 = GetString(args, "title");
  const std::string payload = GetString(args, "payload", "{}");
  const double width = std::max(240.0, GetDouble(args, "width", 1010.0));
  const double height = std::max(200.0, GetDouble(args, "height", 584.0));

  std::wstring title = Utf8ToWide(title_utf8);
  if (title.empty()) {
    title = Utf8ToWide(type == "help"
                            ? "帮助"
                            : (type == "preferences"
                                   ? "偏好设置"
                                   : (type == "history"
                                          ? "历史记录"
                                          : (type == "support"
                                                 ? "联系支持"
                                                 : "用户自定义视频提取"))));
  }

  HMONITOR monitor =
      (main_window_ != nullptr && IsWindow(main_window_))
          ? MonitorFromWindow(main_window_, MONITOR_DEFAULTTONEAREST)
          : MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(MONITORINFO);
  if (!GetMonitorInfo(monitor, &monitor_info)) {
    monitor_info.rcWork = RECT{0, 0, 1280, 800};
  }
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
  const double pixel_width = width * scale;
  const double pixel_height = height * scale;
  const double work_width =
      static_cast<double>(monitor_info.rcWork.right - monitor_info.rcWork.left);
  const double work_height =
      static_cast<double>(monitor_info.rcWork.bottom - monitor_info.rcWork.top);
  const double pixel_x =
      monitor_info.rcWork.left + std::max(0.0, (work_width - pixel_width) / 2);
  const double pixel_y =
      monitor_info.rcWork.top + std::max(0.0, (work_height - pixel_height) / 2);

  Win32Window::Point origin(
      static_cast<unsigned int>(std::max(0.0, pixel_x / scale)),
      static_cast<unsigned int>(std::max(0.0, pixel_y / scale)));
  Win32Window::Size size(static_cast<unsigned int>(width),
                         static_cast<unsigned int>(height));

  const std::string window_id = GenerateWindowId();
  auto child = std::make_unique<ChildWindow>(this, window_id, session_id, type,
                                             payload, prewarm);
  if (!child->Create(title, origin, size)) {
    if (error != nullptr) *error = "创建 Flutter 子窗口失败";
    return std::string();
  }
  windows_[window_id] = std::move(child);
  return window_id;
}

bool ChildWindowManager::FocusWindow(const std::string& session_id,
                                     const std::string& topic) {
  for (auto& entry : windows_) {
    if (entry.second && entry.second->session_id() == session_id) {
      entry.second->Focus();
      if (!topic.empty()) entry.second->SelectTopic(topic);
      return true;
    }
  }
  return false;
}

std::string ChildWindowManager::GenerateWindowId() {
  return "win-" + std::to_string(GetTickCount64()) + "-" +
         std::to_string(next_id_++);
}
