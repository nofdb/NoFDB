#ifndef NOFDB_OWNER_DATA_POLLER_H
#define NOFDB_OWNER_DATA_POLLER_H

#include "rocksdb/status.h"

namespace nofdb_rpc {

class NoFDBOwnerDataPoller {
 public:
  virtual ~NoFDBOwnerDataPoller() = default;

  virtual ROCKSDB_NAMESPACE::Status Start() = 0;
  virtual void Stop() = 0;
  virtual void Join() = 0;
  virtual void FlushLatencyBreakdown() = 0;
};

}  // namespace nofdb_rpc

#endif  // NOFDB_OWNER_DATA_POLLER_H
