#include <cstdio>
#include <string>
#include <vector>

#include "test_harness.h"

// airlanetrans_tests 入口：命令行参数为套件名（无参＝全部套件）。
// 用例经 ATL_CASE 静态注册（test_harness.h Registrar），套件名与
// CMakeLists.txt add_test 对齐。stdout 无缓冲（挂点/崩溃位点直读）。
int main(int argc, char** argv) {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  std::vector<std::string> suites;
  for (int i = 1; i < argc; i += 1) {
    suites.push_back(argv[i]);
  }
  return atl::RunSelected(suites);
}
