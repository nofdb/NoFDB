#include "nofdb_owner_routing.h"

namespace nofdb_rpc {

uint64_t StableNoFDBOwnerHashBytes(const char* data, size_t size) {
  uint64_t hash = 1469598103934665603ull;
  for (size_t i = 0; i < size; ++i) {
    const unsigned char ch = static_cast<unsigned char>(data[i]);
    hash ^= static_cast<uint64_t>(ch);
    hash *= 1099511628211ull;
  }
  return hash;
}

uint64_t StableNoFDBOwnerHash(const std::string& key) {
  return StableNoFDBOwnerHashBytes(key.data(), key.size());
}

}  // namespace nofdb_rpc
