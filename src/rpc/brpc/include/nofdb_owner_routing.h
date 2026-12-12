#ifndef NOFDB_OWNER_ROUTING_H
#define NOFDB_OWNER_ROUTING_H

#include <cstddef>
#include <cstdint>
#include <string>

namespace nofdb_rpc {

uint64_t StableNoFDBOwnerHashBytes(const char* data, size_t size);
uint64_t StableNoFDBOwnerHash(const std::string& key);

}  // namespace nofdb_rpc

#endif  // NOFDB_OWNER_ROUTING_H
