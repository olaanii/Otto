#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <cstring>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {

constexpr wchar_t kSingleInstanceMutexName[] =
    L"Local\\OttoDesktopSingleInstanceMutex";
constexpr wchar_t kFlutterWindowClass[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
constexpr wchar_t kWindowTitle[] = L"Otto";
constexpr ULONG_PTR kDeepLinkCopyDataTag = 0x4F54544F;  // 'OTTO'

// Some Windows input sources deliver virtual keys without a hardware scan
// code. Flutter tracks pressed keys by scan code, so Ctrl and the letter
// can otherwise appear to be the same physical key. Preserve real scan
// codes, extended-key flags, repeats and all text/IME messages.
void RestoreMissingShortcutScanCode(MSG& message) {
  if ((message.message != WM_KEYDOWN && message.message != WM_KEYUP) ||
      (message.lParam & 0x00ff0000) != 0) {
    return;
  }
  const auto key = static_cast<UINT>(message.wParam);
  if (key != VK_CONTROL && key != VK_LCONTROL && key != VK_RCONTROL &&
      (key < 'A' || key > 'Z')) {
    return;
  }
  const auto scan = ::MapVirtualKeyW(key, MAPVK_VK_TO_VSC);
  message.lParam |= static_cast<LPARAM>(scan & 0xff) << 16;
}

std::string FindDeepLinkArgument(const std::vector<std::string>& args) {
  constexpr const char kSchemePrefix[] = "otto://";
  constexpr size_t kSchemeLen = sizeof(kSchemePrefix) - 1;
  for (const auto& arg : args) {
    if (arg.size() >= kSchemeLen &&
        _strnicmp(arg.c_str(), kSchemePrefix, kSchemeLen) == 0) {
      return arg;
    }
  }
  return std::string();
}

void ActivateExistingInstance(const std::string& deep_link) {
  HWND existing_window = nullptr;
  for (int attempt = 0; attempt < 10; ++attempt) {
    existing_window = ::FindWindowW(kFlutterWindowClass, kWindowTitle);
    if (existing_window != nullptr) {
      break;
    }
    ::Sleep(50);
  }
  if (existing_window == nullptr) {
    return;
  }

  if (::IsIconic(existing_window) || !::IsWindowVisible(existing_window)) {
    ::ShowWindow(existing_window, SW_RESTORE);
  }
  ::SetForegroundWindow(existing_window);

  if (!deep_link.empty()) {
    COPYDATASTRUCT copy_data{};
    copy_data.dwData = kDeepLinkCopyDataTag;
    copy_data.cbData = static_cast<DWORD>(deep_link.size() + 1);
    copy_data.lpData = const_cast<char*>(deep_link.c_str());
    ::SendMessageW(existing_window, WM_COPYDATA, 0,
                   reinterpret_cast<LPARAM>(&copy_data));
  }
}

void AttachProcessJobObject() {
  HANDLE job = ::CreateJobObjectW(nullptr, nullptr);
  if (job == nullptr) {
    return;
  }
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags =
      JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE | JOB_OBJECT_LIMIT_BREAKAWAY_OK;
  if (!::SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                 &limits, sizeof(limits))) {
    ::CloseHandle(job);
    return;
  }
  if (!::AssignProcessToJobObject(job, ::GetCurrentProcess())) {
    ::CloseHandle(job);
    return;
  }
  // Intentionally keep |job| open until OS process teardown so
  // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE only fires after wWinMain exits.
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutexName);
  const DWORD mutex_error = ::GetLastError();
  if ((instance_mutex != nullptr && mutex_error == ERROR_ALREADY_EXISTS) ||
      (instance_mutex == nullptr && mutex_error == ERROR_ACCESS_DENIED)) {
    ActivateExistingInstance(FindDeepLinkArgument(command_line_arguments));
    if (instance_mutex != nullptr) {
      ::CloseHandle(instance_mutex);
    }
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  AttachProcessJobObject();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kWindowTitle, origin, size)) {
    ::CoUninitialize();
    if (instance_mutex != nullptr) {
      ::ReleaseMutex(instance_mutex);
      ::CloseHandle(instance_mutex);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    RestoreMissingShortcutScanCode(msg);
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (instance_mutex != nullptr) {
    ::ReleaseMutex(instance_mutex);
    ::CloseHandle(instance_mutex);
  }
  return EXIT_SUCCESS;
}
