#ifndef NOFDB_STORAGE_KV_LATENCY_TRACE_REQUEST_TRACE_H
#define NOFDB_STORAGE_KV_LATENCY_TRACE_REQUEST_TRACE_H

#include <cstdint>
#include <memory>
#include <atomic>
#include <mutex>
#include <string>
#include <vector>

namespace kv_latency_trace {

enum class OperationType {
  kInsert,
  kRead,
  kUnknown,
};

const char* OperationTypeName(OperationType operation);

struct StorageEvent {
  std::string layer;
  std::string file_type;
  std::string operation;
  std::uint64_t bytes = 0;
  std::uint64_t latency_ns = 0;
  bool ok = true;
};

struct RequestRecord {
  std::string method;
  std::string phase;
  OperationType operation = OperationType::kUnknown;
  std::uint64_t thread_id = 0;
  std::uint64_t op_id = 0;
  std::uint64_t start_ns = 0;
  std::uint64_t end_ns = 0;
  bool ok = true;
  std::vector<StorageEvent> foreground_storage;
};

struct TraceConfig {
  bool enabled = false;
  std::string method;
  std::string phase = "load";
  std::string samples_output;
  std::string summary_output;
  std::uint64_t sample_start_op = 10000;
  std::uint64_t sample_limit = 10000;
  std::uint64_t sample_stride = 1;
};

class RequestTraceRecorder;

class RequestTraceScope {
 public:
  RequestTraceScope() = default;
  RequestTraceScope(RequestTraceRecorder* recorder, OperationType operation,
                    std::uint64_t thread_id, std::uint64_t op_id);
  RequestTraceScope(const RequestTraceScope&) = delete;
  RequestTraceScope& operator=(const RequestTraceScope&) = delete;
  RequestTraceScope(RequestTraceScope&& other) noexcept;
  RequestTraceScope& operator=(RequestTraceScope&& other) noexcept;
  ~RequestTraceScope();

  explicit operator bool() const { return active_; }
  void Finish(bool ok);
  void AddStorageEvent(const StorageEvent& event);

 private:
  void MoveFrom(RequestTraceScope&& other) noexcept;
  void ResetThreadLocal();

  RequestTraceRecorder* recorder_ = nullptr;
  RequestRecord record_;
  RequestTraceScope* previous_scope_ = nullptr;
  bool active_ = false;
  bool finished_ = false;
};

class RequestTraceRecorder {
 public:
  explicit RequestTraceRecorder(TraceConfig config);

  bool enabled() const { return config_.enabled; }
  const std::string& method() const { return config_.method; }
  const std::string& phase() const { return config_.phase; }

  std::uint64_t NextOpId();
  bool ShouldSample(std::uint64_t op_id) const;
  RequestTraceScope MakeScope(OperationType operation, std::uint64_t thread_id);

  void RecordCompleted(RequestRecord record);
  void RecordSynthetic(OperationType operation, std::uint64_t thread_id,
                       std::uint64_t op_id, std::uint64_t start_ns,
                       std::uint64_t end_ns, bool ok,
                       std::vector<StorageEvent> foreground_storage);
  void Export(const std::string& label);
  void ResetForPhase(const std::string& phase);

 private:
  friend class RequestTraceScope;

  struct Aggregate {
    std::uint64_t requests = 0;
    std::uint64_t failed_requests = 0;
    std::uint64_t total_kv_e2e_ns = 0;
    std::uint64_t total_lsm_internal_ns = 0;
    std::uint64_t total_storage_fg_ns = 0;
    std::uint64_t total_storage_fg_ops = 0;
    std::uint64_t total_storage_fg_bytes = 0;
  };

  void AddToAggregate(const RequestRecord& record);
  bool WriteSamples(const std::string& path, bool append) const;
  bool WriteSummary(const std::string& path, const std::string& label,
                    bool append) const;

  TraceConfig config_;
  std::atomic<std::uint64_t> next_op_id_{0};
  mutable std::mutex mutex_;
  Aggregate aggregate_;
  std::vector<RequestRecord> samples_;
  bool samples_header_written_ = false;
  bool summary_header_written_ = false;
};

std::uint64_t NowNs();

RequestTraceScope* CurrentRequestTraceScope();
void RecordForegroundStorageEvent(const char* layer, const char* file_type,
                                  const char* operation,
                                  std::uint64_t bytes,
                                  std::uint64_t latency_ns, bool ok);

std::unique_ptr<RequestTraceRecorder> MakeRecorderFromRawValues(
    bool enabled, const std::string& method, const std::string& phase,
    const std::string& samples_output, const std::string& summary_output,
    std::uint64_t sample_start_op, std::uint64_t sample_limit,
    std::uint64_t sample_stride);

}  // namespace kv_latency_trace

#endif  // NOFDB_STORAGE_KV_LATENCY_TRACE_REQUEST_TRACE_H
