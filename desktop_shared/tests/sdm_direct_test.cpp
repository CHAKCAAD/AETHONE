// Host tests of the S3 direct-traffic classifier (sdm_direct.cpp).
#include <cstdio>
#include <string>

#include "../sdm_direct.h"
#include "../sdm_model.h"

using namespace aethone::sdm;

namespace {
int g_fail = 0, g_pass = 0;
void Check(bool ok, const std::string& what) {
  if (ok) ++g_pass;
  else { ++g_fail; std::printf("FAIL %s\n", what.c_str()); }
}
#define CHECK(c) Check((c), #c)

void TestKinds() {
  DirectContext c;
  CHECK(ClassifyDirect("c:\\windows\\system32\\svchost.exe", c) == DirectKind::kSystemService);
  CHECK(ClassifyDirect("c:\\windows\\system32\\mousocoreworker.exe", c) == DirectKind::kSystemUpdate);
  CHECK(ClassifyDirect("c:\\windows\\winsxs\\amd64_x\\tiworker.exe", c) == DirectKind::kSystemUpdate);
  CHECK(ClassifyDirect(NormalizeAppId("C:\\ProgramData\\Microsoft\\Windows Defender\\Platform\\4.18.24090.11-0\\MsMpEng.exe"), c) ==
        DirectKind::kSecurity);
  // a look-alike outside Windows / Defender folders is NOT trusted as system
  CHECK(ClassifyDirect("c:\\users\\x\\downloads\\msmpeng.exe", c) == DirectKind::kUnaware);
  CHECK(ClassifyDirect("c:\\users\\x\\appdata\\local\\temp\\svchost.exe", c) == DirectKind::kUnaware);
  CHECK(ClassifyDirect("c:\\program files\\google\\chrome\\application\\chrome.exe", c) == DirectKind::kBrowser);
  CHECK(ClassifyDirect("c:\\program files\\telegram desktop\\telegram.exe", c) == DirectKind::kUnaware);
  c.routedDirect.insert("c:\\program files\\telegram desktop\\telegram.exe");
  CHECK(ClassifyDirect("c:\\program files\\telegram desktop\\telegram.exe", c) == DirectKind::kRoutedDirect);
  c.excluded.insert("c:\\games\\x.exe");
  CHECK(ClassifyDirect("c:\\games\\x.exe", c) == DirectKind::kExcluded);
  // a different Windows directory (D:\Windows)
  DirectContext d;
  d.windowsDir = "d:\\windows\\";
  CHECK(ClassifyDirect("d:\\windows\\system32\\svchost.exe", d) == DirectKind::kSystemService);
  CHECK(ClassifyDirect("c:\\windows\\system32\\svchost.exe", d) == DirectKind::kUnaware);
}

void TestExplain() {
  DirectContext c;
  std::vector<std::pair<std::string, int64_t>> raw = {
      {"c:\\windows\\system32\\svchost.exe", 900 * kMB},
      {"c:\\windows\\system32\\mousocoreworker.exe", 500 * kMB},
      {"c:\\program files\\telegram desktop\\telegram.exe", 30 * kMB},
      {"c:\\program files\\google\\chrome\\application\\chrome.exe", 5 * kMB},
      {kUnattributedApp, 70 * kMB},
      {"c:\\x\\zero.exe", 0},
  };
  auto e = ExplainDirect(raw, c);
  CHECK(e.size() == 4);  // reserved and empty dropped
  CHECK(e[0].kind == DirectKind::kUnaware && e[0].severity == DirectSeverity::kAttention);
  CHECK(e[0].suggestion == "use-tun");
  CHECK(e[1].kind == DirectKind::kSystemService);  // info: larger first
  CHECK(e[2].kind == DirectKind::kBrowser);
  CHECK(e[3].kind == DirectKind::kSystemUpdate && e[3].severity == DirectSeverity::kExpected);
}

void TestCritical() {
  auto s = CriticalApps();
  CHECK(s.count("c:\\windows\\system32\\svchost.exe") == 1);
  CHECK(s.count("c:\\windows\\explorer.exe") == 1);
  CHECK(s.count("c:\\program files\\telegram desktop\\telegram.exe") == 0);
  for (const auto& a : s) CHECK(NormalizeAppId(a) == a);
}
}  // namespace

int main() {
  TestKinds();
  TestExplain();
  TestCritical();
  std::printf("sdm_direct_test: %d passed, %d failed\n", g_pass, g_fail);
  return g_fail == 0 ? 0 : 1;
}
