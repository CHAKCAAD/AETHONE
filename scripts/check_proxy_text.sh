#!/usr/bin/env sh
# r32 — host unit tests for desktop_shared/proxy_text.cpp (portable C++17).
set -e
cd "$(dirname "$0")/../desktop_shared/tests"
CXX="${CXX:-c++}"
$CXX -std=c++17 -Wall -Wextra -Werror -I.. proxy_text_test.cpp ../proxy_text.cpp -o /tmp/aethone_proxy_text_test
/tmp/aethone_proxy_text_test
