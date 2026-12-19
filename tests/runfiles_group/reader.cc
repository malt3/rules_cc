#include <fstream>
#include <iostream>
#include <memory>
#include <string>

#include "rules_cc/cc/runfiles/runfiles.h"
#include "tests/runfiles_group/answer.h"

int main(int, char** argv) {
  using rules_cc::cc::runfiles::Runfiles;
  std::string error;
  std::unique_ptr<Runfiles> files(Runfiles::Create(argv[0], &error));
  if (!files) {
    std::cerr << error << '\n';
    return 1;
  }
  const auto check = [&](const char* key, int expected) {
    std::ifstream input(files->Rlocation(key));
    int value;
    if (input >> value && value == expected) return true;
    std::cerr << "Expected " << expected << " in runfile " << key << '\n';
    return false;
  };
  const int result = answer();
  if (!check("rules_cc/tests/runfiles_group/payload.txt", result) ||
      !check("rules_cc/tests/runfiles_group/alias.txt", result + 1) ||
      !check("rules_cc/payload_alias", result + 1) ||
      !check("cc_fixture_root", result + 1)) {
    return 1;
  }
  return 0;
}
