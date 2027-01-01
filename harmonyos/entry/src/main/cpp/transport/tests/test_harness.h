#ifndef AIRLANETRANS_TESTS_TEST_HARNESS_H
#define AIRLANETRANS_TESTS_TEST_HARNESS_H

#include <cstdio>
#include <string>
#include <vector>

// 极简断言 harness（D1=a：零外部依赖；ctest 载体）。
// 用例以 ATL_CASE(套件, 名) 注册；airlanetrans_tests [套件…] 选择执行
// （无参＝全部）。失败计数退出码非零；逐套件打印用例数与失败数。

namespace atl {

struct TestCase {
  const char* suite;
  const char* name;
  void (*fn)();
};

inline std::vector<TestCase>& Registry() {
  static std::vector<TestCase> registry;
  return registry;
}

inline int& FailureCount() {
  static int failures = 0;
  return failures;
}

inline int& CheckCount() {
  static int checks = 0;
  return checks;
}

inline void RecordFailure(const char* file, int line, const std::string& message) {
  FailureCount() += 1;
  std::fprintf(stderr, "  FAIL %s:%d %s\n", file, line, message.c_str());
}

struct Registrar {
  Registrar(const char* suite, const char* name, void (*fn)()) {
    Registry().push_back(TestCase{suite, name, fn});
  }
};

inline int RunSelected(const std::vector<std::string>& suites) {
  std::vector<std::string> selected = suites;
  if (selected.empty()) {
    for (const TestCase& test : Registry()) {
      selected.push_back(test.suite);
    }
  }
  // 去重保序
  std::vector<std::string> unique;
  for (const std::string& suite : selected) {
    if (std::find(unique.begin(), unique.end(), suite) == unique.end()) {
      unique.push_back(suite);
    }
  }
  int totalCases = 0;
  for (const std::string& suite : unique) {
    int cases = 0;
    int beforeFailures = FailureCount();
    std::printf("[SUITE %s]\n", suite.c_str());
    for (const TestCase& test : Registry()) {
      if (suite != test.suite) {
        continue;
      }
      cases += 1;
      totalCases += 1;
      const int before = FailureCount();
      test.fn();
      if (FailureCount() == before) {
        std::printf("  PASS %s\n", test.name);
      } else {
        std::printf("  FAIL %s\n", test.name);
      }
    }
    std::printf("[SUITE %s] cases=%d failures=%d\n", suite.c_str(), cases,
                FailureCount() - beforeFailures);
  }
  std::printf("[TOTAL] cases=%d checks=%d failures=%d\n", totalCases, CheckCount(),
              FailureCount());
  return FailureCount() == 0 ? 0 : 1;
}

} // namespace atl

#define ATL_CASE(suite, name)                                                                     \
  static void atl_case_##suite##_##name();                                                        \
  static const atl::Registrar atl_reg_##suite##_##name(#suite, #name,                             \
                                                       &atl_case_##suite##_##name);               \
  static void atl_case_##suite##_##name()

#define ATL_CHECK(cond)                                                                           \
  do {                                                                                            \
    atl::CheckCount() += 1;                                                                       \
    if (!(cond)) {                                                                                \
      atl::RecordFailure(__FILE__, __LINE__, "check failed: " #cond);                             \
    }                                                                                             \
  } while (0)

#define ATL_CHECK_EQ(actual, expected)                                                            \
  do {                                                                                            \
    atl::CheckCount() += 1;                                                                       \
    if (!((actual) == (expected))) {                                                              \
      atl::RecordFailure(__FILE__, __LINE__,                                                      \
                         "check failed: " #actual " == " #expected);                              \
    }                                                                                             \
  } while (0)

#define ATL_CHECK_STREQ(actual, expected)                                                         \
  do {                                                                                            \
    atl::CheckCount() += 1;                                                                       \
    const std::string atl_actual = (actual);                                                      \
    const std::string atl_expected = (expected);                                                  \
    if (atl_actual != atl_expected) {                                                             \
      atl::RecordFailure(__FILE__, __LINE__,                                                      \
                         "string mismatch: \"" + atl_actual + "\" != \"" + atl_expected + "\"");   \
    }                                                                                             \
  } while (0)

#endif // AIRLANETRANS_TESTS_TEST_HARNESS_H
