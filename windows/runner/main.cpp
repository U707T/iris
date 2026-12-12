#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <string.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// Flutter 模板窗口类名, 与 win32_window.cpp 的 kWindowClassName 保持一致。
// 注意这是 Flutter 模板的公共类名, 不能只凭类名认定"这是 IRIS" ——
// 还要比较窗口所属进程的可执行文件路径。
constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

// 单实例互斥量。Local\ 前缀让作用域限制在当前登录会话: 同一用户重复启动会
// 命中, 另一个用户会话里的 IRIS 不影响本会话。
constexpr const wchar_t kSingleInstanceMutexName[] =
    L"Local\\IRIS.SingleInstance";

struct FindWindowContext {
  HWND window = nullptr;
};

/// hwnd 是否属于"当前这个可执行文件"的另一个实例。
///
/// 只按窗口类名找会命中其它 Flutter 应用 (模板类名相同), 所以再比较一次
/// 进程映像路径。同一用户会话内 QueryFullProcessImageNameW 不需要额外权限。
bool IsOwnWindow(HWND hwnd) {
  DWORD process_id = 0;
  ::GetWindowThreadProcessId(hwnd, &process_id);
  if (process_id == 0 || process_id == ::GetCurrentProcessId()) {
    return false;
  }

  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (process == nullptr) {
    return false;
  }
  wchar_t target_path[MAX_PATH] = {};
  DWORD target_size = MAX_PATH;
  const BOOL ok =
      ::QueryFullProcessImageNameW(process, 0, target_path, &target_size);
  ::CloseHandle(process);
  if (!ok || target_size == 0) {
    return false;
  }

  wchar_t self_path[MAX_PATH] = {};
  const DWORD self_size = ::GetModuleFileNameW(nullptr, self_path, MAX_PATH);
  if (self_size == 0 || self_size >= MAX_PATH) {
    return false;
  }

  return _wcsicmp(target_path, self_path) == 0;
}

BOOL CALLBACK FindOwnWindowProc(HWND hwnd, LPARAM lparam) {
  auto* context = reinterpret_cast<FindWindowContext*>(lparam);

  wchar_t class_name[MAX_PATH] = {};
  if (::GetClassNameW(hwnd, class_name, MAX_PATH) <= 0 ||
      _wcsicmp(class_name, kWindowClassName) != 0) {
    return TRUE;
  }
  // 只要主窗口: 跳过被其它窗口拥有 / 不可见的小工具窗口。
  if (::GetWindow(hwnd, GW_OWNER) != nullptr) {
    return TRUE;
  }
  if (!::IsOwnWindow(hwnd)) {
    return TRUE;
  }

  context->window = hwnd;
  return FALSE;
}

/// 激活已有实例的主窗口。找不到窗口时返回 false (仍应退出新实例)。
bool ActivateExistingInstance() {
  FindWindowContext context;
  ::EnumWindows(FindOwnWindowProc, reinterpret_cast<LPARAM>(&context));
  if (context.window == nullptr) {
    return false;
  }
  if (::IsIconic(context.window)) {
    ::ShowWindow(context.window, SW_RESTORE);
  }
  ::SetForegroundWindow(context.window);
  return true;
}

/// 命令行里是否带了要打开的目标（排除 `--flag` 这类 IRIS 自己的开关）。
///
/// 只用来决定要不要提示，不做严格解析：带引号的路径只要首字符不是 `-` 就算目标。
bool HasOpenTarget(const wchar_t* command_line) {
  if (command_line == nullptr) return false;

  bool found = false;
  bool in_token = false;
  bool token_is_option = false;
  for (const wchar_t* c = command_line; *c != L'\0'; ++c) {
    if (*c == L' ' || *c == L'\t') {
      if (in_token && !token_is_option) found = true;
      in_token = false;
      token_is_option = false;
      continue;
    }
    if (!in_token) {
      in_token = true;
      token_is_option = *c == L'-';
    }
  }
  if (in_token && !token_is_option) found = true;
  return found;
}

/// 已有实例时明确告诉用户：这个文件没有被转交过去。
///
/// 第二实例拿不到首实例的通道（本仓没有跨进程消息实现，Dart 侧也只在启动时
/// 读一次参数），所以只能提示，不能静默丢弃 —— 否则「打开方式」看起来就像
/// 文件打不开。文案用 \u 转义：runner 没有加 /utf-8，MSVC 按系统 ANSI 代码页
/// 解释源文件，直接写中文会让 MessageBox 显示乱码。
void ShowAlreadyRunningNotice() {
  constexpr const wchar_t kMessage[] =
      L"IRIS \u5DF2\u5728\u8FD0\u884C\u3002\n"
      L"\u8981\u6253\u5F00\u7684\u6587\u4EF6\u6CA1\u6709\u8F6C\u4EA4\u7ED9\u5DF2"
      L"\u6709\u7A97\u53E3\uFF08\u5355\u5B9E\u4F8B\u6A21\u5F0F\u4E0D\u4F1A\u91CD"
      L"\u590D\u542F\u52A8\u8FDB\u7A0B\uFF09\u3002\n"
      L"\u8BF7\u628A\u6587\u4EF6\u62D6\u5165\u5DF2\u6709\u7A97\u53E3\uFF0C\u6216"
      L"\u5728\u5E94\u7528\u5185\u7528\u300C\u6253\u5F00\u6587\u4EF6\u300D\u6253"
      L"\u5F00\u5B83\u3002";
  ::MessageBoxW(nullptr, kMessage, L"IRIS",
                MB_OK | MB_ICONINFORMATION | MB_TOPMOST | MB_SETFOREGROUND);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // 单实例: 播放器同时开两个进程会双路出声, 并互相覆盖队列 / 历史 /
  // 窗口记忆 (每个进程各读一份 JSON, 之后谁写谁赢)。检测到已有实例时
  // 只激活它并退出；命令行里带了打开目标（"打开方式" / 双击关联文件）时
  // 至少提示一句, 说明这个文件没有被转交。
  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, FALSE, kSingleInstanceMutexName);
  const bool already_running =
      instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS;
  if (already_running) {
    ActivateExistingInstance();
    if (HasOpenTarget(command_line)) {
      ShowAlreadyRunningNotice();
    }
    ::CloseHandle(instance_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"IRIS", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
