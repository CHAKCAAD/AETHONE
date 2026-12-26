#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <shellapi.h>  // r31 — CommandLineToArgvW
#include <tlhelp32.h>  // v4.40 — the crash log's module walk

#include <cstdio>
#include <cstring>
#include <string>

#include <cstdlib>

#include "flutter_window.h"
#include "utils.h"

#include "desktop_shared/desktop_engine.h"

namespace {
// v4.39 — a kill-on-close job object over the whole process: when
// aethone.exe exits (any path — quit, crash, task-kill), every child core
// it spawned (psiphon.exe / lyrebird.exe) dies with it. The owner's device
// test showed the engines lingering after earlier sessions; this round's
// aether build patch hides their windows while running, and the job object
// reaps them at exit. Best effort: a host that already nests us in a job
// that forbids it just skips the guard.
HANDLE g_engine_job = nullptr;

// v4.40 — THE CRASH LOG. The owner's r86 device reports — "the app fully
// closes" on a VPN connect, the Windows illegal-instruction dialog on a
// proxy connect — left NO evidence behind (Windows shows an address like
// 0x00007ffe097190a0 that cannot be mapped to a module without a dump).
// This filter writes the one fact that matters into
// <filesDir>/logs/crash-log.txt BEFORE the process dies: the exception code,
// the faulting address, and the MODULE NAME + offset (the walk over the
// loaded modules via Toolhelp). The FMA fix in this round explains the
// engine-child crashes; this log names whatever remains, on the very next
// device test, without asking the owner for a dump.
//
// Best-effort by design: async-signal-safety is not guaranteed (file I/O in
// a crash filter) — the alternative (no evidence) is strictly worse. The
// return keeps the default WER chain intact: the user still sees the
// system's crash dialog exactly as before.
std::string ModuleAt(uintptr_t address, uintptr_t* offset_out) {
  *offset_out = 0;
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, GetCurrentProcessId());
  if (snap == INVALID_HANDLE_VALUE) return "<snapshot failed>";
  std::string found = "<unknown module>";
  MODULEENTRY32W me{};
  me.dwSize = sizeof(me);
  if (Module32FirstW(snap, &me)) {
    do {
      const uintptr_t base = reinterpret_cast<uintptr_t>(me.modBaseAddr);
      if (address >= base && address < base + me.modBaseSize) {
        char name[64];
        size_t n = 0;
        for (size_t i = 0; me.szModule[i] != L'\0' && i + 1 < sizeof(name); ++i) {
          const wchar_t c = me.szModule[i];
          name[n++] = (c > 0 && c < 128) ? static_cast<char>(c) : '?';
        }
        name[n] = '\0';
        found = name;
        *offset_out = address - base;
        break;
      }
    } while (Module32NextW(snap, &me));
  }
  CloseHandle(snap);
  return found;
}

LONG WINAPI CrashLogFilter(EXCEPTION_POINTERS* ep) {
  if (ep != nullptr && ep->ExceptionRecord != nullptr) {
    const EXCEPTION_RECORD* rec = ep->ExceptionRecord;
    const uintptr_t addr = reinterpret_cast<uintptr_t>(rec->ExceptionAddress);
    uintptr_t off = 0;
    const std::string module = ModuleAt(addr, &off);
    FILE* f = nullptr;
    // r31 — the W entry point: filesDir is UTF-8 and lives under the user's
    // profile, which carries a non-ASCII name on many machines (a Persian
    // user name): fopen_s (ANSI) silently missed the file there.
    const std::string log = aethone::Paths().filesDir + "/logs/crash-log.txt";
    std::wstring wide_log;
    {
      const int need = MultiByteToWideChar(CP_UTF8, 0, log.c_str(), -1,
                                           nullptr, 0);
      if (need > 0) {
        wide_log.resize(static_cast<size_t>(need));
        MultiByteToWideChar(CP_UTF8, 0, log.c_str(), -1, &wide_log[0], need);
      }
    }
    if (!wide_log.empty()) _wfopen_s(&f, wide_log.c_str(), L"a");
    if (f != nullptr) {
      SYSTEMTIME st{};
      GetLocalTime(&st);
      fprintf(f,
              "[%04u-%02u-%02u %02u:%02u:%02u] code=0x%08lX address=0x%016zx "
              "module=%s+0x%zx flags=0x%08lx params=%lu\n",
              st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
              rec->ExceptionCode, (size_t)addr, module.c_str(), (size_t)off,
              rec->ExceptionFlags, (unsigned long)rec->NumberParameters);
      fclose(f);
    }
  }
  return EXCEPTION_CONTINUE_SEARCH;  // WER still shows its own dialog
}
// r31 — the process-wide single-instance mutex (also named in the
// installer's AppMutex, so setup/uninstall ask to close a running app).
constexpr wchar_t kInstanceMutex[] = L"AETHONE_SingleInstance_Mutex";

bool HasFlag(const wchar_t* flag) {
  int argc = 0;
  LPWSTR* argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return false;
  bool found = false;
  for (int i = 1; i < argc && !found; ++i) {
    found = wcscmp(argv[i], flag) == 0;
  }
  ::LocalFree(argv);
  return found;
}

// Surfaces the already-running instance (it may be hidden in the tray).
void SurfaceRunningInstance() {
  HWND other = ::FindWindowW(L"AETHONE_MAIN_WINDOW", nullptr);
  if (other == nullptr) return;
  DWORD pid = 0;
  ::GetWindowThreadProcessId(other, &pid);
  if (pid != 0) ::AllowSetForegroundWindow(pid);
  ::PostMessageW(other, FlutterWindow::ShowInstanceMessage(), 0, 0);
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // r31 — `aethone.exe --cleanup`: the uninstaller's hook (restore a
  // left-over OS proxy, delete the logon task, remove the Wintun driver).
  // No window, no engine, no single-instance check.
  if (HasFlag(L"--cleanup")) {
    return aethone::RunUninstallCleanup();
  }

  // r31 — one instance per session: a second launch surfaces the first
  // (two instances would fight over the Wintun adapter, the core ports and
  // the OS proxy) and exits.
  HANDLE instance_mutex = ::CreateMutexW(nullptr, TRUE, kInstanceMutex);
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    SurfaceRunningInstance();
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

  // v4.39 — the engine-reaping job object (see the comment above the
  // g_engine_job definition).
  {
    HANDLE job = ::CreateJobObjectW(nullptr, nullptr);
    if (job != nullptr) {
      JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
      info.BasicLimitInformation.LimitFlags =
          JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
      if (::SetInformationJobObject(
              job, JobObjectExtendedLimitInformation, &info, sizeof(info)) &&
          ::AssignProcessToJobObject(job, ::GetCurrentProcess())) {
        g_engine_job = job;  // held open for the process lifetime
      } else {
        ::CloseHandle(job);
      }
    }
  }

  // v4.36 — marks this process as a REAL desktop app for the Dart layer
  // (the store's engine engagement + the adapter's honest resume). The test
  // hosts never set it, which is exactly how they keep the legacy path.
  _putenv_s("AETHONE_DESKTOP_ENGINE", "1");

  // r33 (CPU/RAM round) — the in-process core's tokio runtime size. aether.dll
  // builds ONE static multi-thread runtime on its first FFI call
  // (src/ffi.rs runtime(): Builder::new_multi_thread() with no
  // worker_threads), so tokio 1.53 sizes it from TOKIO_WORKER_THREADS or,
  // unset, from the logical CPU count: 16-32 workers on a typical desktop for
  // a client that serves one user's sockets. Idle workers park, but under
  // traffic every extra worker adds work-stealing wake-ups (CPU) and its own
  // stack + per-worker queues (RAM). Half the logical CPUs, clamped to 2..4,
  // matches what the WARP/MASQUE data plane actually uses; an explicit value
  // already in the environment (a power user / support build) wins.
  // Must run before Dart opens aether.dll — the runtime is created once.
  {
    wchar_t probe[8];
    if (::GetEnvironmentVariableW(L"TOKIO_WORKER_THREADS", probe, 8) == 0) {
      SYSTEM_INFO si{};
      ::GetSystemInfo(&si);
      DWORD workers = si.dwNumberOfProcessors / 2;
      if (workers < 2) workers = 2;
      if (workers > 4) workers = 4;
      const std::wstring value = std::to_wstring(workers);
      ::SetEnvironmentVariableW(L"TOKIO_WORKER_THREADS", value.c_str());
    }
  }

  // v4.36 — the desktop boot sequence, BEFORE any engine/Dart code runs:
  // the bounded core-log capture (the installCoreLogRedirect twin; the
  // embedded Rust core logs onto fd 2). The aether cdylib preload is a
  // Windows-side bundle EXISTENCE check — LoadLibrary finds aether.dll in
  // the exe dir natively when the Dart side opens it.
  aethone::InstallCoreLogCapture();
  // v4.40 — the crash log filter (see CrashLogFilter above) and the
  // system-proxy hygiene (a previous session that died with the OS proxy
  // set gets its state restored right here, before the UI comes up).
  ::SetUnhandledExceptionFilter(&CrashLogFilter);
  {
    const std::string proxy_err = aethone::SystemProxyHygiene();
    if (!proxy_err.empty()) {
      OutputDebugStringA(("aethone: system-proxy hygiene: " + proxy_err +
                          "\n")
                             .c_str());
    }
  }
  // SDM S2.5 — measurement runs for the whole life of the process
  aethone::SdmStart();
  // Telegram Proxy (TGP) — a separate subsystem: auto-starts when enabled
  // and not quota-blocked (the SDM verdict above is already published)
  aethone::TgProxyStartup();
  const std::string preload_error = aethone::PreloadAetherLibrary();
  if (!preload_error.empty()) {
    OutputDebugStringA(("aethone: " + preload_error + "\n").c_str());
  }

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // r31 — the logon task passes --autostart: start in the tray.
  window.SetStartHidden(HasFlag(L"--autostart"));
  Win32Window::Point origin(10, 10);
  // v4.36 — the design package's own phone frame (402x874, the
  // reference-screen CSS "iPhone 17 - 22"): the desktop window opens at the
  // same size the Android app renders, so the UI is pixel-identical.
  // Win32Window::Create scales logical to physical px per-monitor and
  // (v4.40) clamps to the monitor's work area — small screens get the whole
  // window on-screen, centred.
  // r31 — the owner: the window was too tall (it always took the whole
  // work-area height). The default outer box is now 420x820 logical,
  // capped at 88 % of the work area; Create() fits the CLIENT to the
  // design aspect (402:874) inside it — ~375x820 at 100 % — and centres it.
  // WM_GETMINMAXINFO keeps it above the verified minimum (300x560 client).
  Win32Window::Size size(420, 820);
  if (!window.Create(L"AETHONE", origin, size)) {
    return EXIT_FAILURE;
  }
  // Quit stays bound to the destroy path: window.quit (the ask-dialog or the
  // tray menu's Exit) lands in TrayController::QuitFromTray → DestroyWindow
  // → WM_DESTROY → PostQuitMessage. WM_CLOSE itself never reaches here
  // anymore — FlutterWindow routes it into Dart (v4.40).
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // r31 — whatever ended the loop, the tunnel, the OS proxy and the relay
  // go down before the process does (idempotent after window.quit).
  aethone::ShutdownCleanup();
  ::CoUninitialize();
  if (instance_mutex != nullptr) ::CloseHandle(instance_mutex);
  return EXIT_SUCCESS;
}
