#!/usr/bin/env sh
# r32 — host unit tests for desktop_shared/proxy_text.cpp (portable C++17).
set -e
cd "$(dirname "$0")/../desktop_shared/tests"
CXX="${CXX:-c++}"
$CXX -std=c++17 -Wall -Wextra -Werror -I.. proxy_text_test.cpp ../proxy_text.cpp -o /tmp/aethone_proxy_text_test
/tmp/aethone_proxy_text_test
# r32 Lantern — the pure half of the Windows sidecar port (lantern_text.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. lantern_text_test.cpp ../lantern_text.cpp -o /tmp/aethone_lantern_text_test
/tmp/aethone_lantern_text_test
# 2026-12-19 — the core-log redaction policy (shared vectors with Dart/Kotlin).
$CXX -std=c++14 -Wall -Wextra -Werror -I.. core_log_text_test.cpp ../core_log_text.cpp -o /tmp/aethone_core_log_text_test
/tmp/aethone_core_log_text_test
# Windows parity — the desktop routing policy engine (route_policy.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. route_policy_test.cpp ../route_policy.cpp ../desktop_routing.cpp ../proxy_text.cpp -o /tmp/aethone_route_policy_test
/tmp/aethone_route_policy_test
# Windows parity phase 2 — the environment probes' pure half (env_text.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. env_text_test.cpp ../env_text.cpp -o /tmp/aethone_env_text_test
/tmp/aethone_env_text_test
# Windows parity phase 2 — the relay's SOCKS5 UDP codec (socks_udp.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. socks_udp_test.cpp ../socks_udp.cpp -o /tmp/aethone_socks_udp_test
/tmp/aethone_socks_udp_test
# Windows parity phase 2 — Traffic Analytics ledger (traffic_ledger.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. traffic_ledger_test.cpp ../traffic_ledger.cpp ../route_policy.cpp ../proxy_text.cpp -o /tmp/aethone_traffic_ledger_test
/tmp/aethone_traffic_ledger_test
# Windows parity phase 3 — the network watcher's classifier (net_watch_text.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. net_watch_text_test.cpp ../net_watch_text.cpp -o /tmp/aethone_net_watch_text_test
/tmp/aethone_net_watch_text_test
# Windows Kill Switch option D — the pure filter plan (guard_plan.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. guard_plan_test.cpp ../guard_plan.cpp -o /tmp/aethone_guard_plan_test
/tmp/aethone_guard_plan_test
# Windows Kill Switch stage 2 — the pure guard lifecycle (guard_lifecycle.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. guard_lifecycle_test.cpp ../guard_lifecycle.cpp ../guard_plan.cpp ../proxy_text.cpp -o /tmp/aethone_guard_lifecycle_test
/tmp/aethone_guard_lifecycle_test
# Windows Telegram Proxy — the sidecar's pure half (telegram_proxy_text.cpp).
$CXX -std=c++17 -Wall -Wextra -Werror -I.. telegram_proxy_text_test.cpp ../telegram_proxy_text.cpp ../lantern_text.cpp -o /tmp/aethone_telegram_proxy_text_test
/tmp/aethone_telegram_proxy_text_test
