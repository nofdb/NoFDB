#include "nofdb_high_performance_client.h"

#include <algorithm>
#include <chrono>
#include <ctime>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <time.h>
#include <utility>

#include "nofdb_owner_routing.h"

namespace nofdb_rpc {

namespace {

constexpr uint32_t kMaxEval11ClientEvents = 4096;

std::string SliceToString(const ROCKSDB_NAMESPACE::Slice& slice) {
  return std::string(slice.data(), slice.size());
}

uint64_t SystemNowNs() {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts) == 0) {
    return static_cast<uint64_t>(ts.tv_sec) * 1000000000ULL +
           static_cast<uint64_t>(ts.tv_nsec);
  }
  return 0;
}

std::string EndpointToString(const NoFDBHighPerformanceClientEndpoint& endpoint) {
  return endpoint.host + ":" + std::to_string(endpoint.port);
}

}  // namespace

NoFDBHighPerformanceClient::NoFDBHighPerformanceClient(
    NoFDBHighPerformanceClientOptions options)
    : options_(std::move(options)) {}

NoFDBHighPerformanceClient::~NoFDBHighPerformanceClient() { Close(); }

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::ConnectEndpointState(
    const NoFDBHighPerformanceClientEndpoint& owner, EndpointState* state) {
  if (state == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB endpoint state is null");
  }
  ROCKSDB_NAMESPACE::Status status;
  if (options_.transport == NoFDBHighPerformanceClientTransport::kNativeTcp) {
    status = state->tcp_endpoint.Connect(owner.host, owner.port, options_.tcp);
  } else {
    status =
        state->rdma_endpoint.InitClientConnected(owner.host, owner.port,
                                                 options_.rdma);
  }
  if (!status.ok()) {
    return status;
  }
  state->rdma_completions.reserve(options_.rdma.poll_cq_batch == 0
                                      ? 32
                                      : options_.rdma.poll_cq_batch);
  state->failed = false;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::Connect() {
  if (options_.owners.empty()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB high-performance client requires owner endpoints");
  }
  Close();
  endpoints_.reserve(options_.owners.size());
  for (size_t i = 0; i < options_.owners.size(); ++i) {
    const auto& owner = options_.owners[i];
    if (owner.host.empty() || owner.port == 0) {
      Close();
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(
          "invalid NoFDB native owner endpoint");
    }
    std::unique_ptr<EndpointState> state(new EndpointState);
    ROCKSDB_NAMESPACE::Status status = ConnectEndpointState(owner, state.get());
    if (!status.ok()) {
      RecordEval11Event(i, "native_endpoint_connect_failed",
                        "endpoint=" + EndpointToString(owner) +
                            " status=" + status.ToString());
      Close();
      return status;
    }
    RecordEval11Event(i, "native_endpoint_connect_done",
                      "endpoint=" + EndpointToString(owner));
    endpoints_.push_back(std::move(state));
  }
  connected_ = true;
  return ROCKSDB_NAMESPACE::Status::OK();
}

void NoFDBHighPerformanceClient::Close() {
  connected_ = false;
  by_correlation_.clear();
  by_send_buffer_.clear();
  tickets_.clear();
  endpoints_.clear();
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::ReplaceEndpoint(
    size_t endpoint_index,
    const NoFDBHighPerformanceClientEndpoint& endpoint) {
  if (endpoint_index >= options_.owners.size()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB replacement endpoint index is out of range");
  }
  if (endpoint.host.empty() || endpoint.port == 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB replacement endpoint");
  }
  if (connected_ && endpoint_index >= endpoints_.size()) {
    return ROCKSDB_NAMESPACE::Status::Corruption(
        "NoFDB endpoint state is inconsistent");
  }
  if (!connected_) {
    options_.owners[endpoint_index] = endpoint;
    RecordEval11Event(endpoint_index, "native_endpoint_replace_pending",
                      "endpoint=" + EndpointToString(endpoint));
    return ROCKSDB_NAMESPACE::Status::OK();
  }

  RecordEval11Event(endpoint_index, "native_endpoint_replace_begin",
                    "endpoint=" + EndpointToString(endpoint));
  MarkEndpointFailed(endpoint_index,
                     ROCKSDB_NAMESPACE::Status::IOError(
                         "NoFDB owner endpoint replaced"));

  std::unique_ptr<EndpointState> state(new EndpointState);
  ROCKSDB_NAMESPACE::Status status = ConnectEndpointState(endpoint, state.get());
  if (!status.ok()) {
    RecordEval11Event(endpoint_index, "native_endpoint_replace_failed",
                      "endpoint=" + EndpointToString(endpoint) +
                          " status=" + status.ToString());
    return status;
  }
  options_.owners[endpoint_index] = endpoint;
  endpoints_[endpoint_index] = std::move(state);
  RecordEval11Event(endpoint_index, "native_endpoint_replace_done",
                    "endpoint=" + EndpointToString(endpoint));
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::ReconnectEndpoint(
    size_t endpoint_index) {
  if (endpoint_index >= options_.owners.size()) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB reconnect endpoint index is out of range");
  }
  if (endpoint_index >= endpoints_.size()) {
    return ROCKSDB_NAMESPACE::Status::Corruption(
        "NoFDB endpoint state is inconsistent");
  }
  const NoFDBHighPerformanceClientEndpoint& endpoint =
      options_.owners[endpoint_index];
  if (endpoint.host.empty() || endpoint.port == 0) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "invalid NoFDB reconnect endpoint");
  }
  MarkEndpointFailed(endpoint_index,
                     ROCKSDB_NAMESPACE::Status::IOError(
                         "NoFDB owner endpoint reconnecting"));
  std::unique_ptr<EndpointState> state(new EndpointState);
  RecordEval11Event(endpoint_index, "native_endpoint_reconnect_begin",
                    "endpoint=" + EndpointToString(endpoint));
  ROCKSDB_NAMESPACE::Status status = ConnectEndpointState(endpoint, state.get());
  if (!status.ok()) {
    RecordEval11Event(endpoint_index, "native_endpoint_reconnect_failed",
                      "endpoint=" + EndpointToString(endpoint) +
                          " status=" + status.ToString());
    return status;
  }
  endpoints_[endpoint_index] = std::move(state);
  RecordEval11Event(endpoint_index, "native_endpoint_reconnect_done",
                    "endpoint=" + EndpointToString(endpoint));
  return ROCKSDB_NAMESPACE::Status::OK();
}

size_t NoFDBHighPerformanceClient::OwnerForKey(
    const ROCKSDB_NAMESPACE::Slice& key) const {
  if (options_.owners.empty()) {
    return 0;
  }
  return static_cast<size_t>(
      StableNoFDBOwnerHashBytes(key.data(), key.size()) %
      options_.owners.size());
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitGet(
    const ROCKSDB_NAMESPACE::Slice& key,
    NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id) {
  return Submit(kNoFDBNativeGet, key, ROCKSDB_NAMESPACE::Slice(), ticket,
                trace_id);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitPut(
    const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value,
    NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id) {
  return Submit(kNoFDBNativePut, key, value, ticket, trace_id);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitDelete(
    const ROCKSDB_NAMESPACE::Slice& key,
    NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id) {
  return Submit(kNoFDBNativeDelete, key, ROCKSDB_NAMESPACE::Slice(), ticket,
                trace_id);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitPutToEndpoint(
    size_t endpoint_index, const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value,
    NoFDBHighPerformanceClientTicket** ticket,
    bool rpc_replica_forwarded, uint64_t trace_id) {
  return SubmitToEndpoint(endpoint_index, kNoFDBNativePut, key, value, ticket,
                          trace_id, rpc_replica_forwarded);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitDeleteToEndpoint(
    size_t endpoint_index, const ROCKSDB_NAMESPACE::Slice& key,
    NoFDBHighPerformanceClientTicket** ticket,
    bool rpc_replica_forwarded, uint64_t trace_id) {
  return SubmitToEndpoint(endpoint_index, kNoFDBNativeDelete, key,
                          ROCKSDB_NAMESPACE::Slice(), ticket, trace_id,
                          rpc_replica_forwarded);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitControlToEndpoint(
    size_t endpoint_index, const ROCKSDB_NAMESPACE::Slice& command,
    NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id) {
  return SubmitToEndpoint(endpoint_index, kNoFDBNativeControl, command,
                          ROCKSDB_NAMESPACE::Slice(), ticket, trace_id,
                          false);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::Submit(
    NoFDBNativeOp op, const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value,
    NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id) {
  if (ticket == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB high-performance client requires ticket output");
  }
  *ticket = nullptr;
  if (!connected_) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB high-performance client is not connected");
  }
  const size_t owner = OwnerForKey(key);
  return SubmitToEndpoint(owner, op, key, value, ticket, trace_id, false);
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitToEndpoint(
    size_t owner, NoFDBNativeOp op, const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value,
    NoFDBHighPerformanceClientTicket** ticket, uint64_t trace_id,
    bool rpc_replica_forwarded) {
  if (ticket == nullptr) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB high-performance client requires ticket output");
  }
  *ticket = nullptr;
  if (!connected_) {
    return ROCKSDB_NAMESPACE::Status::InvalidArgument(
        "NoFDB high-performance client is not connected");
  }
  if (owner >= endpoints_.size() || endpoints_[owner] == nullptr) {
    return ROCKSDB_NAMESPACE::Status::IOError(
        "NoFDB native owner endpoint is unavailable");
  }
  if (endpoints_[owner]->failed) {
    RecordEval11Event(owner, "native_endpoint_submit_reconnect_required",
                      "op=" + std::to_string(static_cast<int>(op)));
    if (!options_.auto_reconnect_failed_endpoint) {
      return ROCKSDB_NAMESPACE::Status::IOError(
          "NoFDB native owner endpoint is failed and awaits replacement");
    }
    ROCKSDB_NAMESPACE::Status reconnect = ReconnectEndpoint(owner);
    if (!reconnect.ok()) {
      return reconnect;
    }
  }
  EndpointState* endpoint = endpoints_[owner].get();

  uint64_t correlation_id = next_correlation_id_++;
  if (trace_id != 0) {
    correlation_id = trace_id;
    if (next_correlation_id_ <= trace_id) {
      next_correlation_id_ = trace_id + 1;
    }
  }

  std::unique_ptr<NoFDBHighPerformanceClientTicket> owned(
      new NoFDBHighPerformanceClientTicket);
  owned->correlation_id_ = correlation_id;
  owned->owner_index_ = owner;
  NoFDBHighPerformanceClientTicket* raw = owned.get();

  ROCKSDB_NAMESPACE::Status status;
  if (options_.transport ==
      NoFDBHighPerformanceClientTransport::kNativeTcp) {
    status = SubmitTcp(endpoint, op, correlation_id, trace_id, key, value,
                       rpc_replica_forwarded);
  } else {
    status = SubmitRdma(endpoint, op, correlation_id, trace_id, key, value,
                        raw, rpc_replica_forwarded);
  }
  if (!status.ok()) {
    RecordEval11Event(owner, "native_endpoint_submit_failed",
                      "op=" + std::to_string(static_cast<int>(op)) +
                          " status=" + status.ToString());
    return status;
  }
  by_correlation_[correlation_id] = raw;
  tickets_.push_back(std::move(owned));
  *ticket = raw;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitTcp(
    EndpointState* endpoint, NoFDBNativeOp op, uint64_t correlation_id,
    uint64_t trace_id, const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value, bool rpc_replica_forwarded) {
  if (endpoint == nullptr || endpoint->failed) {
    return ROCKSDB_NAMESPACE::Status::IOError(
        "NoFDB native TCP endpoint is unavailable");
  }
  const bool prepared_wal_payload = false;
  const size_t payload_offset =
      prepared_wal_payload ? kNoFDBNativePreparedWALPayloadOffset
                           : kNoFDBNativeRequestHeaderSize;
  std::string* frame = nullptr;
  ROCKSDB_NAMESPACE::Status status = endpoint->tcp_endpoint.PrepareOutputFrame(
      payload_offset + key.size() + value.size(), &frame);
  if (!status.ok()) {
    return status;
  }
  size_t encoded = 0;
  status = EncodeNoFDBNativeRequestToBuffer(
      op, correlation_id, trace_id, key, value, prepared_wal_payload,
      rpc_replica_forwarded, &(*frame)[0], frame->size(), &encoded);
  if (!status.ok()) {
    endpoint->tcp_endpoint.AbortOutputFrame(frame);
    return status;
  }
  endpoint->tcp_endpoint.CommitOutputFrame(frame, encoded);
  ROCKSDB_NAMESPACE::Status io_status;
  endpoint->tcp_endpoint.DrainWrite(&io_status);
  if (!io_status.ok()) {
    endpoint->failed = true;
    return io_status;
  }
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::SubmitRdma(
    EndpointState* endpoint, NoFDBNativeOp op, uint64_t correlation_id,
    uint64_t trace_id, const ROCKSDB_NAMESPACE::Slice& key,
    const ROCKSDB_NAMESPACE::Slice& value,
    NoFDBHighPerformanceClientTicket* ticket, bool rpc_replica_forwarded) {
  if (endpoint == nullptr || endpoint->failed) {
    return ROCKSDB_NAMESPACE::Status::IOError(
        "NoFDB native RDMA endpoint is unavailable");
  }
  NoFDBNativeRdmaBuffer* send = endpoint->rdma_endpoint.AcquireSendBuffer();
  if (send == nullptr) {
    return ROCKSDB_NAMESPACE::Status::Busy(
        "NoFDB native client send buffers are full");
  }

  const bool prepared_wal_payload = false;
  size_t encoded = 0;
  ROCKSDB_NAMESPACE::Status status = EncodeNoFDBNativeRequestToBuffer(
      op, correlation_id, trace_id, key, value, prepared_wal_payload,
      rpc_replica_forwarded, send->char_data(), send->capacity(), &encoded);
  if (!status.ok()) {
    endpoint->rdma_endpoint.ReleaseSendBuffer(send);
    return status;
  }

  status =
      endpoint->rdma_endpoint.PostSend(send, static_cast<uint32_t>(encoded));
  if (!status.ok()) {
    endpoint->rdma_endpoint.ReleaseSendBuffer(send);
    return status;
  }
  if (ticket != nullptr) {
    ticket->send_buffer_ = send;
  }
  by_send_buffer_[send] = ticket;
  return ROCKSDB_NAMESPACE::Status::OK();
}

ROCKSDB_NAMESPACE::Status NoFDBHighPerformanceClient::StatusFromResponse(
    const NoFDBNativeResponseView& response) const {
  const std::string text = SliceToString(response.status_text);
  switch (response.status_code) {
    case 0:
      return ROCKSDB_NAMESPACE::Status::OK();
    case 1:
      return ROCKSDB_NAMESPACE::Status::NotFound(text);
    case 2:
      return ROCKSDB_NAMESPACE::Status::Busy(text);
    case 3:
      return ROCKSDB_NAMESPACE::Status::InvalidArgument(text);
    case 4:
      return ROCKSDB_NAMESPACE::Status::NotSupported(text);
    default:
      return ROCKSDB_NAMESPACE::Status::IOError(text.empty()
                                                    ? "NoFDB native RPC failed"
                                                    : text);
  }
}

void NoFDBHighPerformanceClient::MarkEndpointFailed(
    size_t owner_index, const ROCKSDB_NAMESPACE::Status& status) {
  if (owner_index >= endpoints_.size() || endpoints_[owner_index] == nullptr) {
    return;
  }
  if (endpoints_[owner_index]->failed) {
    return;
  }
  RecordEval11Event(owner_index, "native_endpoint_mark_failed",
                    "status=" + status.ToString());
  endpoints_[owner_index]->failed = true;
  endpoints_[owner_index]->tcp_endpoint.Close();
  endpoints_[owner_index]->rdma_endpoint.Shutdown();
  for (auto it = by_send_buffer_.begin(); it != by_send_buffer_.end();) {
    NoFDBHighPerformanceClientTicket* ticket = it->second;
    if (ticket != nullptr && ticket->owner_index_ == owner_index) {
      ticket->send_buffer_ = nullptr;
      it = by_send_buffer_.erase(it);
    } else {
      ++it;
    }
  }
  for (auto& ticket : tickets_) {
    if (ticket != nullptr && ticket->owner_index_ == owner_index &&
        !ticket->completed_) {
      ticket->status_ = status;
      ticket->completed_ = true;
      by_correlation_.erase(ticket->correlation_id_);
    }
  }
}

void NoFDBHighPerformanceClient::RecordEval11Event(
    size_t owner_index, const std::string& event,
    const std::string& detail) const {
  if (options_.eval11_event_file.empty()) {
    return;
  }
  if (eval11_event_count_ >= kMaxEval11ClientEvents) {
    return;
  }
  ++eval11_event_count_;
  std::ofstream out(options_.eval11_event_file, std::ios::out | std::ios::app);
  if (!out.is_open()) {
    return;
  }
  out << SystemNowNs() << '\t' << event << '\t'
      << "owner=" << owner_index;
  if (!detail.empty()) {
    out << ' ' << detail;
  }
  out << '\n';
}

void NoFDBHighPerformanceClient::FailEndpoint(
    size_t endpoint_index, const ROCKSDB_NAMESPACE::Status& status) {
  MarkEndpointFailed(endpoint_index, status);
}

void NoFDBHighPerformanceClient::CompleteTicketWithStatus(
    NoFDBHighPerformanceClientTicket* ticket,
    const ROCKSDB_NAMESPACE::Status& status) {
  if (ticket == nullptr || ticket->completed_) {
    return;
  }
  ticket->status_ = status;
  ticket->completed_ = true;
  by_correlation_.erase(ticket->correlation_id_);
  if (ticket->send_buffer_ != nullptr) {
    by_send_buffer_.erase(ticket->send_buffer_);
    ticket->send_buffer_ = nullptr;
  }
}

uint32_t NoFDBHighPerformanceClient::Poll(uint32_t budget) {
  if (!connected_) {
    return 0;
  }
  uint32_t total = 0;
  for (size_t owner = 0; owner < endpoints_.size(); ++owner) {
    EndpointState* endpoint = endpoints_[owner].get();
    if (endpoint == nullptr || endpoint->failed) {
      continue;
    }
    const uint32_t remaining = budget == 0 ? 0 : budget - total;
    if (budget != 0 && remaining == 0) {
      break;
    }
    const uint32_t n =
        options_.transport == NoFDBHighPerformanceClientTransport::kNativeTcp
            ? PollTcpEndpoint(owner, endpoint, remaining)
            : PollRdmaEndpoint(owner, endpoint, remaining);
    total += n;
  }
  return total;
}

uint32_t NoFDBHighPerformanceClient::PollTcpEndpoint(
    size_t owner, EndpointState* endpoint, uint32_t budget) {
  if (endpoint == nullptr || endpoint->failed) {
    return 0;
  }
  uint32_t total = 0;
  ROCKSDB_NAMESPACE::Status io_status;
  const bool write_first = endpoint->tcp_endpoint.has_pending_output();
  if (write_first) {
    endpoint->tcp_endpoint.DrainWrite(&io_status);
    if (!io_status.ok()) {
      MarkEndpointFailed(owner, io_status);
      return total;
    }
  }
  endpoint->tcp_endpoint.DrainRead(&io_status);
  if (!io_status.ok()) {
    MarkEndpointFailed(owner, io_status);
    return total;
  }
  if (!write_first) {
    endpoint->tcp_endpoint.DrainWrite(&io_status);
    if (!io_status.ok()) {
      MarkEndpointFailed(owner, io_status);
      return total;
    }
  }
  for (;;) {
    if (budget != 0 && total >= budget) {
      break;
    }
    if (endpoint->tcp_endpoint.input_size() == 0) {
      break;
    }
    NoFDBNativeResponseView response;
    size_t consumed = 0;
    std::string error;
    const NoFDBNativeDecodeResult result = TryDecodeNoFDBNativeResponse(
        endpoint->tcp_endpoint.input_data(), endpoint->tcp_endpoint.input_size(),
        options_.max_response_size, &response, &consumed, &error);
    if (result == NoFDBNativeDecodeResult::kNeedMore) {
      break;
    }
    if (result == NoFDBNativeDecodeResult::kProtocolError) {
      MarkEndpointFailed(owner, ROCKSDB_NAMESPACE::Status::Corruption(error));
      break;
    }
    auto it = by_correlation_.find(response.correlation_id);
    if (it != by_correlation_.end()) {
      NoFDBHighPerformanceClientTicket* ticket = it->second;
      ticket->status_ = StatusFromResponse(response);
      ticket->server_receive_ns_ = response.server_receive_ns;
      ticket->server_reply_ns_ = response.server_reply_ns;
      if (ticket->status_.ok() && response.value.size() != 0) {
        ticket->value_.assign(response.value.data(), response.value.size());
      }
      ticket->completed_ = true;
      by_correlation_.erase(it);
      ++total;
    }
    endpoint->tcp_endpoint.ConsumeInput(consumed);
  }
  if (endpoint->tcp_endpoint.closing() &&
      endpoint->tcp_endpoint.input_size() == 0) {
    MarkEndpointFailed(owner,
                       ROCKSDB_NAMESPACE::Status::IOError(
                           "NoFDB native TCP endpoint closed"));
  }
  return total;
}

uint32_t NoFDBHighPerformanceClient::PollRdmaEndpoint(
    size_t owner, EndpointState* endpoint, uint32_t budget) {
  if (endpoint == nullptr || endpoint->failed) {
    return 0;
  }
  endpoint->rdma_completions.clear();
  endpoint->rdma_endpoint.Poll(&endpoint->rdma_completions, budget);
  uint32_t total = 0;
  for (const NoFDBNativeRdmaCompletion& completion :
       endpoint->rdma_completions) {
    if (completion.type == NoFDBNativeRdmaCompletion::Type::kSend) {
      auto it = by_send_buffer_.find(completion.buffer);
      if (it != by_send_buffer_.end()) {
        if (it->second != nullptr) {
          it->second->send_buffer_ = nullptr;
        }
        by_send_buffer_.erase(it);
      }
      endpoint->rdma_endpoint.ReleaseSendBuffer(completion.buffer);
      continue;
    }
    if (completion.type == NoFDBNativeRdmaCompletion::Type::kError) {
      auto it = by_send_buffer_.find(completion.buffer);
      if (it != by_send_buffer_.end()) {
        if (it->second != nullptr) {
          it->second->send_buffer_ = nullptr;
        }
        by_send_buffer_.erase(it);
      }
      endpoint->rdma_endpoint.ReleaseSendBuffer(completion.buffer);
      MarkEndpointFailed(owner, completion.status);
      continue;
    }

    NoFDBNativeResponseView response;
    size_t consumed = 0;
    std::string error;
    const NoFDBNativeDecodeResult result = TryDecodeNoFDBNativeResponse(
        completion.buffer->char_data(), completion.byte_len,
        options_.max_response_size, &response, &consumed, &error);
    if (result != NoFDBNativeDecodeResult::kFrame ||
        consumed != completion.byte_len) {
      endpoint->rdma_endpoint.RepostRecv(completion.buffer);
      MarkEndpointFailed(owner, ROCKSDB_NAMESPACE::Status::Corruption(error));
      continue;
    }
    auto it = by_correlation_.find(response.correlation_id);
    if (it != by_correlation_.end()) {
      NoFDBHighPerformanceClientTicket* ticket = it->second;
      ticket->status_ = StatusFromResponse(response);
      ticket->server_receive_ns_ = response.server_receive_ns;
      ticket->server_reply_ns_ = response.server_reply_ns;
      if (ticket->status_.ok() && response.value.size() != 0) {
        ticket->value_.assign(response.value.data(), response.value.size());
      }
      ticket->completed_ = true;
      by_correlation_.erase(it);
      ++total;
    }
    endpoint->rdma_endpoint.RepostRecv(completion.buffer);
  }
  return total;
}

void NoFDBHighPerformanceClient::Reap(
    NoFDBHighPerformanceClientTicket* ticket) {
  if (ticket == nullptr || !ticket->completed_ ||
      ticket->send_buffer_ != nullptr) {
    return;
  }
  for (auto it = tickets_.begin(); it != tickets_.end(); ++it) {
    if (it->get() == ticket) {
      by_correlation_.erase(ticket->correlation_id_);
      tickets_.erase(it);
      return;
    }
  }
}

}  // namespace nofdb_rpc
