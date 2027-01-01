# airlanetrans 传输底座构建树。
# trans_core 纯逻辑层（host 工具链可编）＋TRANSPORT_HOST_TESTS host 单测
# 目标（ctest 载体）；设备面目标（airlanetrans SHARED 含 trans_net 与
# NAPI 壳）由上层 entry/src/main/cpp/CMakeLists.txt 经 add_subdirectory
# 组装（本文件在 NDK 构建时仅产出 airlanetrans_core 静态库，测试分支
# 关闭）。host 构建：cmake -S <本目录> -B <build> -DTRANSPORT_HOST_TESTS=ON
# （构建产物目录不入库）。
cmake_minimum_required(VERSION 3.5.0)
project(airlanetrans_transport CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# 源码 UTF-8（中文注释/断言文本）；MSVC host 构建须显式声明防按系统
# 代码页误读（NDK clang 原生 UTF-8 无需此旗）
if(MSVC)
  add_compile_options(/utf-8)
endif()

add_library(airlanetrans_core STATIC
  trans_core/http_framer.cpp
  trans_core/staging.cpp
  trans_core/event_queue.cpp)

target_include_directories(airlanetrans_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})

if(TRANSPORT_HOST_TESTS)
  add_executable(airlanetrans_tests
    tests/test_main.cpp
    tests/test_http_framer.cpp
    tests/test_staging.cpp
    tests/test_event_queue.cpp
    tests/test_limits.cpp
    tests/test_listener.cpp
    tests/test_session.cpp
    tests/test_outbound.cpp
    tests/test_stop_sequence.cpp
    tests/test_decision.cpp)
  # trans_net 逻辑源（posix_syscalls/tls_engine 设备真实现件不进 host 测试面）
  target_sources(airlanetrans_tests PRIVATE
    trans_net/listener.cpp
    trans_net/session.cpp
    trans_net/outbound.cpp)
  target_include_directories(airlanetrans_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/tests)
  target_link_libraries(airlanetrans_tests PRIVATE airlanetrans_core)
  enable_testing()
  add_test(NAME http_framer COMMAND airlanetrans_tests http_framer)
  add_test(NAME staging COMMAND airlanetrans_tests staging)
  add_test(NAME event_queue COMMAND airlanetrans_tests event_queue)
  add_test(NAME limits COMMAND airlanetrans_tests limits)
  add_test(NAME listener COMMAND airlanetrans_tests listener)
  add_test(NAME session COMMAND airlanetrans_tests session)
  add_test(NAME outbound COMMAND airlanetrans_tests outbound)
  add_test(NAME stop_sequence COMMAND airlanetrans_tests stop_sequence)
  add_test(NAME decision COMMAND airlanetrans_tests decision)
endif()
