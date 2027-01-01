# airlanecert：证书身份签发 napi 模块（NDK OpenSSL 签发单点）。
# airlanetrans：传输底座 napi 模块（trans_core 纯逻辑＋NAPI 桥壳；
# TLS 会话与线程模型归 trans_net，libssl/libcrypto 链入位随设备面接线）。
# 两 .so 均静态链 vendored OpenSSL（双 abi，来源与复现命令见
# third_party/openssl/README.md）——自包含，HAP 分发零运行时
# 三方动态库依赖。
cmake_minimum_required(VERSION 3.5.0)
project(airlanecert)

set(AIRLANECERT_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(${AIRLANECERT_ROOT_PATH}
                    ${AIRLANECERT_ROOT_PATH}/third_party/openssl/include)

add_library(airlanecert SHARED napi_init.cpp cert_issuer.cpp)

# OHOS_ARCH 由 NDK ohos.toolchain.cmake 注入（arm64-v8a / x86_64），
# 与 vendored lib/<abi>/ 目录一一对位。
target_link_libraries(airlanecert PUBLIC
    ${AIRLANECERT_ROOT_PATH}/third_party/openssl/lib/${OHOS_ARCH}/libcrypto.a
    libace_napi.z.so)

# airlanetrans 传输底座：transport/ 子树（trans_core 纯逻辑静态库；host
# 单测分支 TRANSPORT_HOST_TESTS 仅在独立 host 构建开启，NDK 构建恒关）。
add_subdirectory(transport)

add_library(airlanetrans SHARED
    transport/napi_glue.cpp
    transport/trans_net/listener.cpp
    transport/trans_net/session.cpp
    transport/trans_net/outbound.cpp
    transport/trans_net/posix_syscalls.cpp
    transport/trans_net/posix_file_io.cpp
    transport/trans_net/tls_engine.cpp)

target_link_libraries(airlanetrans PUBLIC
    airlanetrans_core
    ${AIRLANECERT_ROOT_PATH}/third_party/openssl/lib/${OHOS_ARCH}/libssl.a
    ${AIRLANECERT_ROOT_PATH}/third_party/openssl/lib/${OHOS_ARCH}/libcrypto.a
    libace_napi.z.so)
