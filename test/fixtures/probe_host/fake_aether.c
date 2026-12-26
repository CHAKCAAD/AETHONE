/*
 * Test fixture (docs/shadow-mode.md §17.10): a FAKE libaether exposing the
 * five C symbols the probe host uses. It never touches the network beyond
 * loopback. Behaviour is read from "<config dir>/fake.mode" (one word):
 *   ok        listen, log the serving marker, answer like the real
 *             destinations (trace warp=on)
 *   warpoff   as ok, but the trace says warp=off (attestation mismatch)
 *   nolisten  never serve (tunnel never comes up)
 *   fail      the job ends with an error after 300 ms
 *   crash     abort() the process once serving (engine crash)
 *   slow      serve after 3 s
 * It also writes "<config dir>/fake-env.txt" listing every environment
 * variable it can see whose name starts with AETHER_ or ends in _PROXY
 * (the isolation test expects none) and creates warp.toml on first run,
 * appending one line to "<config dir>/registrations.log" when it does.
 */
#define _POSIX_C_SOURCE 200809L
#include <arpa/inet.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

extern char** environ;

static volatile int g_cancel = 0;
static volatile int g_done = 0;
static volatile int g_error = 0;
static int g_port = 0;
static char g_dir[2048];
static char g_mode[32] = "ok";
static char g_secret[256] = "";
static int g_listen_fd = -1;

static char* dup_str(const char* s) {
  size_t n = strlen(s) + 1;
  char* p = (char*)malloc(n);
  memcpy(p, s, n);
  return p;
}

static void msleep(int ms) {
  struct timespec ts = {ms / 1000, (long)(ms % 1000) * 1000000L};
  nanosleep(&ts, NULL);
}

/* The JSON string value right after the array element "key". */
static int arg_after(const char* json, const char* key, char* out, size_t cap) {
  char pat[64];
  const char *at, *end;
  snprintf(pat, sizeof pat, "\"%s\",\"", key);
  at = strstr(json, pat);
  if (!at) return 0;
  at += strlen(pat);
  end = strchr(at, '"');
  if (!end || (size_t)(end - at) >= cap) return 0;
  memcpy(out, at, (size_t)(end - at));
  out[end - at] = '\0';
  return 1;
}

static int read_n(int fd, unsigned char* b, int n) {
  int got = 0;
  while (got < n) {
    ssize_t r = read(fd, b + got, (size_t)(n - got));
    if (r <= 0) return 0;
    got += (int)r;
  }
  return 1;
}

static void* serve_one(void* arg) {
  int fd = (int)(long)arg;
  unsigned char b[512];
  char host[256] = "";
  char req[2048];
  int rl = 0;
  const char* resp;
  char trace[256];
  if (!read_n(fd, b, 2) || b[0] != 5 || !read_n(fd, b + 2, b[1])) goto out;
  if (g_secret[0]) {
    int has_pw = 0, i;
    for (i = 0; i < b[1]; i++) has_pw |= b[2 + i] == 2;
    if (!has_pw) { unsigned char r[2] = {5, 0xff}; write(fd, r, 2); goto out; }
    { unsigned char r[2] = {5, 2}; write(fd, r, 2); }
    if (!read_n(fd, b, 2) || !read_n(fd, b + 2, b[1])) goto out;
    {
      unsigned char pl;
      char pw[256];
      if (!read_n(fd, &pl, 1) || !read_n(fd, (unsigned char*)pw, pl)) goto out;
      pw[pl] = '\0';
      if (strcmp(pw, g_secret) != 0) { unsigned char r[2] = {1, 1}; write(fd, r, 2); goto out; }
      { unsigned char r[2] = {1, 0}; write(fd, r, 2); }
    }
  } else {
    unsigned char r[2] = {5, 0};
    write(fd, r, 2);
  }
  if (!read_n(fd, b, 4)) goto out;
  if (b[3] == 3) {
    unsigned char l;
    if (!read_n(fd, &l, 1) || !read_n(fd, (unsigned char*)host, l)) goto out;
    host[l] = '\0';
  } else {
    if (!read_n(fd, b, b[3] == 1 ? 4 : 16)) goto out;
  }
  if (!read_n(fd, b, 2)) goto out;
  { unsigned char r[10] = {5, 0, 0, 1, 127, 0, 0, 1, 0, 0}; write(fd, r, 10); }
  while (rl < (int)sizeof req - 1) {
    ssize_t r = read(fd, req + rl, 1);
    if (r <= 0) goto out;
    rl++;
    req[rl] = '\0';
    if (rl >= 4 && strcmp(req + rl - 4, "\r\n\r\n") == 0) break;
  }
  if (strcmp(host, "www.cloudflare.com") == 0) {
    snprintf(trace, sizeof trace,
             "HTTP/1.1 200 OK\r\n\r\nfl=1\nip=203.0.113.7\nloc=NL\nwarp=%s\n",
             strcmp(g_mode, "warpoff") == 0 ? "off" : "on");
    resp = trace;
  } else if (strcmp(host, "www.msftconnecttest.com") == 0) {
    resp = "HTTP/1.1 200 OK\r\n\r\nMicrosoft Connect Test";
  } else if (strcmp(host, "captive.apple.com") == 0) {
    resp = "HTTP/1.1 200 OK\r\n\r\n<HTML>Success</HTML>";
  } else {
    resp = "HTTP/1.1 204 No Content\r\n\r\n";
  }
  write(fd, resp, strlen(resp));
out:
  close(fd);
  return NULL;
}

static void* run(void* unused) {
  struct sockaddr_in a;
  int one = 1;
  (void)unused;
  if (strcmp(g_mode, "fail") == 0) {
    msleep(300);
    g_error = 1;
    g_done = 1;
    return NULL;
  }
  g_listen_fd = socket(AF_INET, SOCK_STREAM, 0);
  setsockopt(g_listen_fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  memset(&a, 0, sizeof a);
  a.sin_family = AF_INET;
  a.sin_port = htons((unsigned short)g_port);
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(g_listen_fd, (struct sockaddr*)&a, sizeof a) != 0 ||
      listen(g_listen_fd, 16) != 0) {
    fprintf(stderr, "[-] bind failed\n");
    g_error = 1;
    g_done = 1;
    return NULL;
  }
  if (strcmp(g_mode, "slow") == 0) msleep(3000);
  if (strcmp(g_mode, "nolisten") == 0) {
    while (!g_cancel) msleep(50);
    close(g_listen_fd);
    g_done = 1;
    return NULL;
  }
  if (strstr(g_mode, "gool")) fprintf(stderr, "[+] gool ready: masque X carries wireguard Y\n");
  fprintf(stderr, "[+] socks5 server listening on 127.0.0.1:%d\n", g_port);
  fflush(stderr);
  if (strcmp(g_mode, "crash") == 0) {
    msleep(200);
    abort();
  }
  while (!g_cancel) {
    fd_set rd;
    struct timeval tv = {0, 100000};
    FD_ZERO(&rd);
    FD_SET(g_listen_fd, &rd);
    if (select(g_listen_fd + 1, &rd, NULL, NULL, &tv) > 0) {
      int c = accept(g_listen_fd, NULL, NULL);
      if (c >= 0) {
        pthread_t t;
        pthread_create(&t, NULL, serve_one, (void*)(long)c);
        pthread_detach(t);
      }
    }
  }
  close(g_listen_fd);
  g_done = 1;
  return NULL;
}

static void record_env(void) {
  char path[2300];
  FILE* f;
  char** e;
  snprintf(path, sizeof path, "%s/fake-env.txt", g_dir);
  f = fopen(path, "w");
  if (!f) return;
  for (e = environ; *e; e++) {
    const char* eq = strchr(*e, '=');
    size_t n = eq ? (size_t)(eq - *e) : strlen(*e);
    if (strncmp(*e, "AETHER_", 7) == 0 ||
        (n >= 6 && strncmp(*e + n - 6, "_PROXY", 6) == 0) ||
        (n >= 6 && strncmp(*e + n - 6, "_proxy", 6) == 0)) {
      fprintf(f, "%.*s\n", (int)n, *e);
    }
  }
  fprintf(f, "pid=%d\n", (int)getpid());
  fclose(f);
}

char* aether_core_start(const char* json) {
  char bind[64], config[2048], gate[2048];
  pthread_t t;
  char path[2300];
  FILE* f;
  if (!arg_after(json, "--bind", bind, sizeof bind) ||
      !arg_after(json, "--config", config, sizeof config)) {
    return dup_str("{\"ok\":false,\"error\":\"args\"}");
  }
  g_port = atoi(strrchr(bind, ':') + 1);
  strncpy(g_dir, config, sizeof g_dir - 1);
  *strrchr(g_dir, '/') = '\0';
  snprintf(path, sizeof path, "%s/fake.mode", g_dir);
  f = fopen(path, "r");
  if (f) {
    if (fscanf(f, "%31s", g_mode) != 1) strcpy(g_mode, "ok");
    fclose(f);
  }
  if (arg_after(json, "--loopback-gate", gate, sizeof gate)) {
    f = fopen(gate, "r");
    if (f) {
      if (fscanf(f, "%255s", g_secret) != 1) g_secret[0] = '\0';
      fclose(f);
    }
  }
  record_env();
  if (access(config, F_OK) != 0) {
    f = fopen(config, "w");
    if (f) { fputs("# fake identity\n", f); fclose(f); }
    snprintf(path, sizeof path, "%s/registrations.log", g_dir);
    f = fopen(path, "a");
    if (f) { fputs("registered\n", f); fclose(f); }
  }
  pthread_create(&t, NULL, run, NULL);
  pthread_detach(t);
  return dup_str("{\"ok\":true,\"job\":7}");
}

char* aether_job_poll(unsigned long long id) {
  (void)id;
  if (!g_done) return dup_str("{\"ok\":true,\"state\":\"running\"}");
  if (g_error) return dup_str("{\"ok\":true,\"state\":\"done\",\"result\":{\"ok\":false,\"error\":\"x\"}}");
  return dup_str("{\"ok\":true,\"state\":\"done\",\"result\":{\"ok\":true,\"state\":\"stopped\"}}");
}

char* aether_job_cancel(unsigned long long id) {
  (void)id;
  g_cancel = 1;
  return dup_str("{\"ok\":true}");
}

char* aether_job_free(unsigned long long id) {
  (void)id;
  return dup_str("{\"ok\":true}");
}

void aether_string_free(char* s) { free(s); }
