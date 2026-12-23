/*
 * aethone_probe_host — docs/shadow-mode.md §17.3.
 *
 * Runs ONE Aether core job in its OWN OS process, so a Shadow probe engine
 * never shares the active engine's process state. The Aether core keeps
 * process-global state that a second in-process core would clobber (audit
 * §17.2: settings::fresh() clears the global settings table at start AND at
 * end of run_with; sni/opener/handoff::forget(); stats::init(); egress::init();
 * the panic hook; the env_logger; the FFI tokio runtime and job registry).
 * A separate process gets fresh copies of all of them from the OS.
 *
 * The host is deliberately tiny and dumb:
 *   argv[1]  absolute path of the SAME core library the app ships
 *            (Android: <nativeLibraryDir>/libaether.so, Windows: aether.dll)
 *   argv[2]  hard lifetime cap in seconds (5..600): the job is cancelled and
 *            the process exits when it passes, whatever the parent does
 *   stdin    line 1: the core's JSON argument array (kept off the command
 *            line so no path or option shows in a process listing);
 *            then: EOF (the parent went away) or a line "stop" → cancel
 *   stdout   fixed markers only: "PH ready", "PH started", "PH done ok",
 *            "PH done err", "PH stopped", "PH deadline", "PH fail <code>"
 *   stderr   the core's own log (the parent reads only fixed markers out
 *            of it and never stores it)
 *
 * Exit codes: 0 done/stopped, 3 job ended with an error, 4 deadline,
 * 2 usage, 5 library/symbol, 6 start refused.
 *
 * Compiles as C99 (Android NDK clang) and as C on MSVC (Windows runner).
 */
#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
typedef HMODULE lib_t;
#else
#include <dlfcn.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>
typedef void* lib_t;
#endif

typedef char* (*start_fn)(const char*);
typedef char* (*job_fn)(unsigned long long);
typedef void (*free_fn)(char*);

static volatile int g_stop = 0;

static void say(const char* line) {
  fputs(line, stdout);
  fputc('\n', stdout);
  fflush(stdout);
}

static void sleep_ms(int ms) {
#ifdef _WIN32
  Sleep((DWORD)ms);
#else
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (long)(ms % 1000) * 1000000L;
  nanosleep(&ts, NULL);
#endif
}

static double now_s(void) {
#ifdef _WIN32
  return (double)GetTickCount64() / 1000.0;
#else
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
#endif
}

/* Reads stdin until EOF or a "stop" line; either sets g_stop. */
#ifdef _WIN32
static DWORD WINAPI watch_stdin(LPVOID unused) {
  (void)unused;
#else
static void* watch_stdin(void* unused) {
  (void)unused;
#endif
  char buf[256];
  while (fgets(buf, sizeof buf, stdin) != NULL) {
    if (strncmp(buf, "stop", 4) == 0) break;
  }
  g_stop = 1;
  return 0;
}

static lib_t open_lib(const char* path) {
#ifdef _WIN32
  /* argv is in the ANSI code page; take argv[1] from the wide command line
   * instead so a non-ASCII install path survives. */
  int n = 0;
  lib_t lib = NULL;
  LPWSTR* wargv = CommandLineToArgvW(GetCommandLineW(), &n);
  (void)path;
  if (wargv == NULL || n != 3) {
    if (wargv) LocalFree(wargv);
    return NULL;
  }
  /* Only the given absolute path; its own directory resolves its imports. */
  lib = LoadLibraryExW(wargv[1], NULL,
                       LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                           LOAD_LIBRARY_SEARCH_SYSTEM32);
  LocalFree(wargv);
  return lib;
#else
  return dlopen(path, RTLD_NOW | RTLD_LOCAL);
#endif
}

static void* sym(lib_t lib, const char* name) {
#ifdef _WIN32
  return (void*)GetProcAddress(lib, name);
#else
  return dlsym(lib, name);
#endif
}

/* The numeric value after "\"key\":" in a small JSON reply, or 0. */
static unsigned long long json_u64(const char* text, const char* key) {
  char pat[64];
  const char* at;
  if (text == NULL) return 0;
  snprintf(pat, sizeof pat, "\"%s\":", key);
  at = strstr(text, pat);
  if (at == NULL) return 0;
  return strtoull(at + strlen(pat), NULL, 10);
}

static int has(const char* text, const char* needle) {
  return text != NULL && strstr(text, needle) != NULL;
}

int main(int argc, char** argv) {
  static char args[65536];
  lib_t lib;
  start_fn core_start;
  job_fn job_poll, job_cancel, job_free;
  free_fn str_free;
  char* reply;
  unsigned long long job;
  long cap;
  double deadline;
  int code = 0;

  if (argc != 3) {
    say("PH fail usage");
    return 2;
  }
  cap = strtol(argv[2], NULL, 10);
  if (cap < 5 || cap > 600) {
    say("PH fail cap");
    return 2;
  }
  if (fgets(args, sizeof args, stdin) == NULL || args[0] != '[') {
    say("PH fail args");
    return 2;
  }
  args[strcspn(args, "\r\n")] = '\0';

  lib = open_lib(argv[1]);
  if (lib == NULL) {
    say("PH fail lib");
    return 5;
  }
  core_start = (start_fn)sym(lib, "aether_core_start");
  job_poll = (job_fn)sym(lib, "aether_job_poll");
  job_cancel = (job_fn)sym(lib, "aether_job_cancel");
  job_free = (job_fn)sym(lib, "aether_job_free");
  str_free = (free_fn)sym(lib, "aether_string_free");
  if (!core_start || !job_poll || !job_cancel || !job_free || !str_free) {
    say("PH fail symbol");
    return 5;
  }
  say("PH ready");

  {
#ifdef _WIN32
    HANDLE t = CreateThread(NULL, 0, watch_stdin, NULL, 0, NULL);
    if (t != NULL) CloseHandle(t);
#else
    pthread_t t;
    if (pthread_create(&t, NULL, watch_stdin, NULL) == 0) pthread_detach(t);
#endif
  }

  deadline = now_s() + (double)cap;
  reply = core_start(args);
  job = json_u64(reply, "job");
  if (job == 0 || !has(reply, "\"ok\":true")) {
    if (reply) str_free(reply);
    say("PH fail start");
    return 6;
  }
  str_free(reply);
  say("PH started");

  for (;;) {
    char* polled;
    int done;
    if (g_stop || now_s() >= deadline) break;
    polled = job_poll(job);
    done = has(polled, "\"state\":\"done\"");
    if (done) {
      /* result.ok is the job's own outcome (a closed core is ok). */
      code = has(polled, "\"result\":{\"ok\":true") ? 0 : 3;
      str_free(polled);
      say(code == 0 ? "PH done ok" : "PH done err");
      reply = job_free(job);
      if (reply) str_free(reply);
      fflush(stderr);
      return code;
    }
    if (polled) str_free(polled);
    sleep_ms(200);
  }

  /* Stop (parent asked / parent gone) or deadline: cancel, give the job a
   * bounded moment to unwind its sockets, then leave — the OS reclaims
   * everything else the process held. */
  code = g_stop ? 0 : 4;
  reply = job_cancel(job);
  if (reply) str_free(reply);
  {
    int i;
    for (i = 0; i < 15; i++) {
      char* polled = job_poll(job);
      int done = has(polled, "\"state\":\"done\"");
      if (polled) str_free(polled);
      if (done) break;
      sleep_ms(200);
    }
  }
  say(code == 0 ? "PH stopped" : "PH deadline");
  fflush(stderr);
  /* No job_free/FreeLibrary: the process exits now; tearing the core's
   * runtime down from here could block on a socket the OS closes anyway. */
#ifdef _WIN32
  ExitProcess((UINT)code);
#else
  _exit(code);
#endif
  return code;
}
