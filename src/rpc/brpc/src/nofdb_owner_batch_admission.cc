#include "nofdb_owner_batch_admission.h"

namespace nofdb_rpc {

bool NoFDBOwnerBatchAdmission::CanAccept(
    const NoFDBOwnerRequestContext& request) const {
  const uint64_t request_bytes = RequestBytes(request);
  return ingress_.size() < options_.max_staged_requests &&
         request_bytes <= options_.max_staged_bytes &&
         staged_bytes_ <= options_.max_staged_bytes - request_bytes;
}

bool NoFDBOwnerBatchAdmission::Enqueue(NoFDBOwnerRequestPtr request) {
  if (!request) {
    return false;
  }
  if (!CanAccept(*request)) {
    return false;
  }
  const uint64_t request_bytes = RequestBytes(*request);
  staged_bytes_ += request_bytes;
  ingress_.push_back(std::move(request));
  return true;
}

bool NoFDBOwnerBatchAdmission::HasTransportConnection(
    const void* connection) const {
  if (connection == nullptr) {
    return false;
  }
  for (const auto& request : ingress_) {
    if (request != nullptr && request->transport_connection == connection) {
      return true;
    }
  }
  return false;
}

}  // namespace nofdb_rpc
