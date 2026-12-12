#include "kv_latency_trace/request_trace.h"

#include <algorithm>
#include <chrono>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <mutex>
#include <utility>

namespace kv_latency_trace {
namespace {

thread_local RequestTraceScope* tls_current_scope = nullptr;

std::string EscapeTsv(std::string value) {
  for (char& ch : value) {
    if (ch == '\t' || ch == '\n' || ch == '\r') {
      ch = ' ';
    }
  }
  return value;
}

std::uint64_t StorageLatencyNs(const RequestRecord& record) {
  std::uint64_t total = 0;
  for (const StorageEvent& event : record.foreground_storage) {
    total += event.latency_ns;
  }
  return total;
}

std::uint64_t StorageOps(const RequestRecord& record) {
  return static_cast<std::uint64_t>(record.foreground_storage.size());
}

std::uint64_t StorageBytes(const RequestRecord& record) {
  std::uint64_t total = 0;
  for (const StorageEvent& event : record.foreground_storage) {
    total += event.bytes;
  }
  return total;
}

std::string EventList(const RequestRecord& record) {
  std::ostringstream out;
  for (std::size_t i = 0; i < record.foreground_storage.size(); ++i) {
    const StorageEvent& event = record.foreground_storage[i];
    if (i != 0) {
      out << ';';
    }
    out << EscapeTsv(event.layer) << ':' << EscapeTsv(event.file_type) << ':'
        << EscapeTsv(event.operation) << ':' << event.bytes << ':'
        << event.latency_ns << ':' << (event.ok ? 1 : 0);
  }
  return out.str();
}

}  // namespace

const char* OperationTypeName(OperationType operation) {
  switch (operation) {
    case OperationType::kInsert:
      return "insert";
    case OperationType::kRead:
      return "read";
    case OperationType::kUnknown:
    default:
      return "unknown";
  }
}

std::uint64_t NowNs() {
  return static_cast<std::uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

RequestTraceScope::RequestTraceScope(RequestTraceRecorder* recorder,
                                     OperationType operation,
                                     std::uint64_t thread_id,
                                     std::uint64_t op_id)
    : recorder_(recorder),
      previous_scope_(tls_current_scope),
      active_(recorder != nullptr && recorder->enabled()) {
  if (!active_) {
    return;
  }
  record_.method = recorder_->method();
  record_.phase = recorder_->phase();
  record_.operation = operation;
  record_.thread_id = thread_id;
  record_.op_id = op_id;
  record_.start_ns = NowNs();
  tls_current_scope = this;
}

RequestTraceScope::RequestTraceScope(RequestTraceScope&& other) noexcept {
  MoveFrom(std::move(other));
}

RequestTraceScope& RequestTraceScope::operator=(
    RequestTraceScope&& other) noexcept {
  if (this != &other) {
    if (active_ && !finished_) {
      Finish(false);
    }
    MoveFrom(std::move(other));
  }
  return *this;
}

RequestTraceScope::~RequestTraceScope() {
  if (active_ && !finished_) {
    Finish(false);
  }
}

void RequestTraceScope::Finish(bool ok) {
  if (!active_ || finished_) {
    return;
  }
  record_.end_ns = NowNs();
  record_.ok = ok;
  RequestRecord completed = std::move(record_);
  finished_ = true;
  ResetThreadLocal();
  recorder_->RecordCompleted(std::move(completed));
}

void RequestTraceScope::AddStorageEvent(const StorageEvent& event) {
  if (!active_ || finished_) {
    return;
  }
  record_.foreground_storage.push_back(event);
}

void RequestTraceScope::MoveFrom(RequestTraceScope&& other) noexcept {
  recorder_ = other.recorder_;
  record_ = std::move(other.record_);
  previous_scope_ = other.previous_scope_;
  active_ = other.active_;
  finished_ = other.finished_;
  if (active_ && tls_current_scope == &other) {
    tls_current_scope = this;
  }
  other.recorder_ = nullptr;
  other.previous_scope_ = nullptr;
  other.active_ = false;
  other.finished_ = true;
}

void RequestTraceScope::ResetThreadLocal() {
  if (tls_current_scope == this) {
    tls_current_scope = previous_scope_;
  }
  previous_scope_ = nullptr;
  active_ = false;
}

RequestTraceRecorder::RequestTraceRecorder(TraceConfig config)
    : config_(std::move(config)) {
  if (config_.sample_stride == 0) {
    config_.sample_stride = 1;
  }
  if (config_.method.empty()) {
    config_.method = "unknown";
  }
  if (config_.phase.empty()) {
    config_.phase = "load";
  }
}

std::uint64_t RequestTraceRecorder::NextOpId() {
  return next_op_id_.fetch_add(1, std::memory_order_relaxed);
}

bool RequestTraceRecorder::ShouldSample(std::uint64_t op_id) const {
  if (!config_.enabled) {
    return false;
  }
  if (op_id < config_.sample_start_op) {
    return false;
  }
  const std::uint64_t offset = op_id - config_.sample_start_op;
  if (config_.sample_limit != 0 &&
      offset / config_.sample_stride >= config_.sample_limit) {
    return false;
  }
  return offset % config_.sample_stride == 0;
}

RequestTraceScope RequestTraceRecorder::MakeScope(OperationType operation,
                                                  std::uint64_t thread_id) {
  const std::uint64_t op_id = NextOpId();
  if (!ShouldSample(op_id)) {
    return RequestTraceScope();
  }
  return RequestTraceScope(this, operation, thread_id, op_id);
}

void RequestTraceRecorder::RecordCompleted(RequestRecord record) {
  if (!config_.enabled || record.start_ns == 0 || record.end_ns < record.start_ns) {
    return;
  }
  std::lock_guard<std::mutex> lock(mutex_);
  AddToAggregate(record);
  samples_.push_back(std::move(record));
}

void RequestTraceRecorder::RecordSynthetic(
    OperationType operation, std::uint64_t thread_id, std::uint64_t op_id,
    std::uint64_t start_ns, std::uint64_t end_ns, bool ok,
    std::vector<StorageEvent> foreground_storage) {
  if (!ShouldSample(op_id)) {
    return;
  }
  RequestRecord record;
  record.method = config_.method;
  record.phase = config_.phase;
  record.operation = operation;
  record.thread_id = thread_id;
  record.op_id = op_id;
  record.start_ns = start_ns;
  record.end_ns = end_ns;
  record.ok = ok;
  record.foreground_storage = std::move(foreground_storage);
  RecordCompleted(std::move(record));
}

void RequestTraceRecorder::Export(const std::string& label) {
  if (!config_.enabled) {
    return;
  }
  std::lock_guard<std::mutex> lock(mutex_);
  if (aggregate_.requests == 0) {
    return;
  }
  if (!config_.samples_output.empty()) {
    if (WriteSamples(config_.samples_output, samples_header_written_)) {
      samples_header_written_ = true;
    } else {
      std::cerr << "WARN: Eval09 request trace samples export failed: "
                << config_.samples_output << std::endl;
    }
  }
  if (!config_.summary_output.empty()) {
    if (WriteSummary(config_.summary_output, label, summary_header_written_)) {
      summary_header_written_ = true;
    } else {
      std::cerr << "WARN: Eval09 request trace summary export failed: "
                << config_.summary_output << std::endl;
    }
  }
}

void RequestTraceRecorder::ResetForPhase(const std::string& phase) {
  std::lock_guard<std::mutex> lock(mutex_);
  config_.phase = phase.empty() ? "run" : phase;
  next_op_id_.store(0, std::memory_order_relaxed);
  aggregate_ = Aggregate();
  samples_.clear();
}

void RequestTraceRecorder::AddToAggregate(const RequestRecord& record) {
  const std::uint64_t kv_ns = record.end_ns - record.start_ns;
  const std::uint64_t storage_ns = StorageLatencyNs(record);
  const std::uint64_t lsm_ns = kv_ns > storage_ns ? kv_ns - storage_ns : 0;
  ++aggregate_.requests;
  if (!record.ok) {
    ++aggregate_.failed_requests;
  }
  aggregate_.total_kv_e2e_ns += kv_ns;
  aggregate_.total_lsm_internal_ns += lsm_ns;
  aggregate_.total_storage_fg_ns += storage_ns;
  aggregate_.total_storage_fg_ops += StorageOps(record);
  aggregate_.total_storage_fg_bytes += StorageBytes(record);
}

bool RequestTraceRecorder::WriteSamples(const std::string& path,
                                        bool append) const {
  std::ofstream out(path, append ? (std::ios::out | std::ios::app)
                                 : (std::ios::out | std::ios::trunc));
  if (!out) {
    return false;
  }
  if (!append) {
    out << "method\tphase\top_type\tthread_id\top_id\tstatus\t"
        << "kv_e2e_us\tlsm_internal_us\tstorage_fg_us\tstorage_fg_ops\t"
        << "storage_fg_bytes\tevents\n";
  }
  out << std::fixed << std::setprecision(3);
  for (const RequestRecord& record : samples_) {
    const double kv_us =
        static_cast<double>(record.end_ns - record.start_ns) / 1000.0;
    const double storage_us =
        static_cast<double>(StorageLatencyNs(record)) / 1000.0;
    const double lsm_us = std::max(0.0, kv_us - storage_us);
    out << EscapeTsv(record.method) << '\t' << EscapeTsv(record.phase) << '\t'
        << OperationTypeName(record.operation) << '\t' << record.thread_id
        << '\t' << record.op_id << '\t' << (record.ok ? "ok" : "error")
        << '\t' << kv_us << '\t' << lsm_us << '\t' << storage_us << '\t'
        << StorageOps(record) << '\t' << StorageBytes(record) << '\t'
        << EventList(record) << '\n';
  }
  return true;
}

bool RequestTraceRecorder::WriteSummary(const std::string& path,
                                        const std::string& label,
                                        bool append) const {
  std::ofstream out(path, append ? (std::ios::out | std::ios::app)
                                 : (std::ios::out | std::ios::trunc));
  if (!out) {
    return false;
  }
  if (!append) {
    out << "method\tphase\tlabel\tsampled_requests\tfailed_requests\t"
        << "avg_kv_e2e_us\tavg_lsm_internal_us\tavg_storage_fg_us\t"
        << "storage_fg_ops_per_request\tstorage_fg_bytes_per_request\t"
        << "residual_us\tresidual_ratio\n";
  }
  const double requests =
      aggregate_.requests == 0 ? 1.0 : static_cast<double>(aggregate_.requests);
  const double avg_kv_us =
      static_cast<double>(aggregate_.total_kv_e2e_ns) / requests / 1000.0;
  const double avg_lsm_us =
      static_cast<double>(aggregate_.total_lsm_internal_ns) / requests / 1000.0;
  const double avg_storage_us =
      static_cast<double>(aggregate_.total_storage_fg_ns) / requests / 1000.0;
  const double residual_us = avg_kv_us - avg_lsm_us - avg_storage_us;
  const double residual_ratio = avg_kv_us == 0.0 ? 0.0 : residual_us / avg_kv_us;
  out << std::fixed << std::setprecision(6);
  out << EscapeTsv(config_.method) << '\t' << EscapeTsv(config_.phase) << '\t'
      << EscapeTsv(label) << '\t' << aggregate_.requests << '\t'
      << aggregate_.failed_requests << '\t' << avg_kv_us << '\t'
      << avg_lsm_us << '\t' << avg_storage_us << '\t'
      << static_cast<double>(aggregate_.total_storage_fg_ops) / requests
      << '\t'
      << static_cast<double>(aggregate_.total_storage_fg_bytes) / requests
      << '\t' << residual_us << '\t' << residual_ratio << '\n';
  return true;
}

RequestTraceScope* CurrentRequestTraceScope() { return tls_current_scope; }

void RecordForegroundStorageEvent(const char* layer, const char* file_type,
                                  const char* operation,
                                  std::uint64_t bytes,
                                  std::uint64_t latency_ns, bool ok) {
  RequestTraceScope* scope = CurrentRequestTraceScope();
  if (scope == nullptr) {
    return;
  }
  StorageEvent event;
  event.layer = layer == nullptr ? "unknown" : layer;
  event.file_type = file_type == nullptr ? "unknown" : file_type;
  event.operation = operation == nullptr ? "unknown" : operation;
  event.bytes = bytes;
  event.latency_ns = latency_ns;
  event.ok = ok;
  scope->AddStorageEvent(event);
}

std::unique_ptr<RequestTraceRecorder> MakeRecorderFromRawValues(
    bool enabled, const std::string& method, const std::string& phase,
    const std::string& samples_output, const std::string& summary_output,
    std::uint64_t sample_start_op, std::uint64_t sample_limit,
    std::uint64_t sample_stride) {
  TraceConfig config;
  config.enabled = enabled;
  config.method = method;
  config.phase = phase;
  config.samples_output = samples_output;
  config.summary_output = summary_output;
  config.sample_start_op = sample_start_op;
  config.sample_limit = sample_limit;
  config.sample_stride = sample_stride;
  return std::unique_ptr<RequestTraceRecorder>(
      new RequestTraceRecorder(std::move(config)));
}

}  // namespace kv_latency_trace
