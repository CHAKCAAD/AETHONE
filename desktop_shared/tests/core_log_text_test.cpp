// Host unit test for core_log_text.cpp: the shared redaction vectors.
#include "core_log_text.h"

#include <cstdio>
#include <fstream>
#include <string>

int main() {
  std::ifstream in("../../test/fixtures/core_log_redaction_vectors.tsv");
  if (!in) {
    std::fprintf(stderr, "vectors file missing\n");
    return 1;
  }
  std::string row;
  int n = 0, bad = 0;
  while (std::getline(in, row)) {
    if (row.empty() || row[0] == '#') continue;
    const auto tab = row.find('\t');
    if (tab == std::string::npos) continue;
    const std::string input = row.substr(0, tab);
    const std::string want = row.substr(tab + 1);
    const std::string got = aethone_log::Redact(input);
    ++n;
    if (got != want) {
      ++bad;
      std::fprintf(stderr, "FAIL\n in:   %s\n want: %s\n got:  %s\n",
                   input.c_str(), want.c_str(), got.c_str());
    }
  }
  if (!aethone_log::IsEgressLine("[*] psiphon can leave from: AT")) ++bad;
  if (aethone_log::IsEgressLine("psiphon connected")) ++bad;
  std::printf("core_log_text: %d vectors, %d failures\n", n, bad);
  return (bad == 0 && n >= 10) ? 0 : 1;
}
