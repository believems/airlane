# airlanecert：证书身份签发 napi 模块（NDK OpenSSL 签发单点）。
# libcrypto.a 静态链入（vendored 双 abi，来源与复现命令见
# third_party/openssl/README.md）——.so 自包含，HAP 分发零运行时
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
