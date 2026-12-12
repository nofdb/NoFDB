#include <cstdlib>
#include <exception>
#include <iostream>
#include <set>
#include <string>

#include "core/core_workload.h"
#include "nofdb_owner_routing.h"

namespace {

utils::Properties BaseProperties(const std::string& distribution) {
  utils::Properties properties;
  properties.SetProperty("recordcount", "1000000");
  properties.SetProperty("operationcount", "10000");
  properties.SetProperty("fieldcount", "1");
  properties.SetProperty("fieldlength", "1000");
  properties.SetProperty("readproportion", "1");
  properties.SetProperty("updateproportion", "0");
  properties.SetProperty("insertproportion", "0");
  properties.SetProperty("scanproportion", "0");
  properties.SetProperty("readmodifywriteproportion", "0");
  properties.SetProperty("insertorder", "hashed");
  properties.SetProperty("zeropadding", "20");
  properties.SetProperty("requestdistribution", distribution);
  return properties;
}

int Fail(const std::string& message) {
  std::cerr << message << std::endl;
  return EXIT_FAILURE;
}

}  // namespace

int main() {
  const std::string expected_key = "user12161962213042174405";

  ycsbc::CoreWorkload load_workload;
  load_workload.Init(BaseProperties("uniform"));
  if (load_workload.NextSequenceKey() != expected_key) {
    return Fail("logical record 0 did not produce the expected load key");
  }

  utils::Properties constant_properties = BaseProperties("constant");
  constant_properties.SetProperty("requestkey", "0");
  ycsbc::CoreWorkload constant_workload;
  constant_workload.Init(constant_properties);
  for (int i = 0; i < 10000; ++i) {
    if (constant_workload.NextTransactionKey() != expected_key) {
      return Fail("constant distribution emitted a different transaction key");
    }
  }
  const uint64_t owner =
      nofdb_rpc::StableNoFDBOwnerHash(expected_key) % static_cast<uint64_t>(3);
  if (owner != 0) {
    return Fail("fixed key no longer resolves to owner 0 with three owners");
  }

  ycsbc::CoreWorkload uniform_workload;
  uniform_workload.Init(BaseProperties("uniform"));
  std::set<std::string> uniform_keys;
  for (int i = 0; i < 10000; ++i) {
    uniform_keys.insert(uniform_workload.NextTransactionKey());
  }
  if (uniform_keys.size() <= 1) {
    return Fail("uniform distribution emitted only one transaction key");
  }

  utils::Properties malformed_properties = BaseProperties("constant");
  malformed_properties.SetProperty("requestkey", "0junk");
  try {
    ycsbc::CoreWorkload malformed_workload;
    malformed_workload.Init(malformed_properties);
    return Fail("malformed constant request key was accepted");
  } catch (const std::exception&) {
  }

  utils::Properties invalid_properties = BaseProperties("constant");
  invalid_properties.SetProperty("requestkey", "1000000");
  try {
    ycsbc::CoreWorkload invalid_workload;
    invalid_workload.Init(invalid_properties);
  } catch (const std::exception&) {
    std::cout << "constant-key generator check passed: key=" << expected_key
              << " owner=" << owner << " requests=10000" << std::endl;
    return EXIT_SUCCESS;
  }
  return Fail("constant request key outside the loaded keyspace was accepted");
}
