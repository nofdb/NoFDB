#include "device/replicated_bdev_device.h"

#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>

#include "channel/replicated_bdev_channel.h"
#include "module/replicated_bdev_module.h"
#include "replicated_bdev/spdk/replicated_bdev.h"
#include "spdk/bdev.h"
#include "spdk/env.h"
#include "spdk/thread.h"
#include "spdk/uuid.h"

namespace replicated_bdev {

namespace {

std::mutex& RegistryMutex() {
  static std::mutex* mutex = new std::mutex();
  return *mutex;
}

std::unordered_map<std::string, ReplicatedBdevDevice*>& Registry() {
  static auto* registry =
      new std::unordered_map<std::string, ReplicatedBdevDevice*>();
  return *registry;
}

int StatusToErrno(const Status& status) {
  switch (status.code()) {
    case StatusCode::kOk:
      return 0;
    case StatusCode::kInvalidArgument:
      return -EINVAL;
    case StatusCode::kNoReplica:
      return -ENODEV;
    case StatusCode::kUnsupported:
      return -ENOTSUP;
    case StatusCode::kIoError:
      return -EIO;
  }
  return -EIO;
}

void CompleteCreate(SpdkReplicatedBdevCreateComplete cb_fn,
                    void* cb_arg,
                    int rc) {
  if (cb_fn != nullptr) {
    cb_fn(cb_arg, rc);
  }
}

Status RegisterDeviceName(ReplicatedBdevDevice* device) {
  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto& registry = Registry();
  if (registry.find(device->options.name) != registry.end()) {
    return Status::InvalidArgument("replicated bdev name already exists");
  }
  registry.emplace(device->options.name, device);
  return Status::Ok();
}

void RemoveDeviceName(ReplicatedBdevDevice* device) {
  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto& registry = Registry();
  auto it = registry.find(device->options.name);
  if (it != registry.end() && it->second == device) {
    registry.erase(it);
  }
}

ReplicatedBdevDevice* FindDeviceLocked(const std::string& name) {
  auto& registry = Registry();
  auto it = registry.find(name);
  if (it == registry.end()) {
    return nullptr;
  }
  return it->second;
}

void FreeDeviceAfterIoDeviceUnregister(void* io_device) {
  auto* device = static_cast<ReplicatedBdevDevice*>(io_device);
  std::free(device->bdev.name);
  delete device;
}

void CloseReplicaDescOnOpenThread(void* ctx) {
  auto* desc = static_cast<spdk_bdev_desc*>(ctx);
  spdk_bdev_close(desc);
}

void CloseReplicaDesc(ReplicatedBdevDevice* device, spdk_bdev_desc* desc) {
  if (desc == nullptr) {
    return;
  }
  if (device->open_thread != nullptr && device->open_thread != spdk_get_thread()) {
    spdk_thread_send_msg(device->open_thread, CloseReplicaDescOnOpenThread,
                         desc);
    return;
  }
  spdk_bdev_close(desc);
}

void HandleReplicaEvent(spdk_bdev_event_type type,
                        spdk_bdev* /*bdev*/,
                        void* event_ctx) {
  if (type != SPDK_BDEV_EVENT_REMOVE) {
    return;
  }

  auto* device = static_cast<ReplicatedBdevDevice*>(event_ctx);
  spdk_bdev_unregister(&device->bdev, nullptr, nullptr);
}

void InitializeBdevFromFirstReplica(ReplicatedBdevDevice* device) {
  auto* first_replica = device->replicas.front().bdev;
  std::memset(&device->bdev, 0, sizeof(device->bdev));

  device->bdev.name = strdup(device->options.name.c_str());
  device->bdev.product_name = const_cast<char*>("replicated_bdev");
  spdk_uuid_generate(&device->bdev.uuid);

  device->bdev.write_cache = first_replica->write_cache;
  device->bdev.required_alignment = first_replica->required_alignment;
  device->bdev.optimal_io_boundary = first_replica->optimal_io_boundary;
  device->bdev.blocklen = device->block_size;
  device->bdev.blockcnt = device->block_count;

  device->bdev.md_interleave = first_replica->md_interleave;
  device->bdev.md_len = first_replica->md_len;
  device->bdev.dif_type = first_replica->dif_type;
  device->bdev.dif_is_head_of_md = first_replica->dif_is_head_of_md;
  device->bdev.dif_check_flags = first_replica->dif_check_flags;

  device->bdev.ctxt = device;
  device->bdev.fn_table = ReplicatedBdevFnTable();
  device->bdev.module = ReplicatedBdevModule();
}

void CleanupPartiallyCreatedDevice(ReplicatedBdevDevice* device) {
  if (device == nullptr) {
    return;
  }
  if (device->io_device_registered) {
    spdk_io_device_unregister(device, nullptr);
    device->io_device_registered = false;
  }
  ReleaseReplicas(&device->replicas);
  std::free(device->bdev.name);
  device->bdev.name = nullptr;
}

}  // namespace

ReplicatedBdevDevice* DeviceFromBdev(spdk_bdev* bdev) {
  return static_cast<ReplicatedBdevDevice*>(bdev->ctxt);
}

int DestructReplicatedBdevDevice(void* ctx) {
  auto* device = static_cast<ReplicatedBdevDevice*>(ctx);
  RemoveDeviceName(device);

  for (auto& replica : device->replicas) {
    if (replica.claimed && replica.bdev != nullptr) {
      spdk_bdev_module_release_bdev(replica.bdev);
      replica.claimed = false;
    }
    CloseReplicaDesc(device, replica.desc);
    replica.desc = nullptr;
    replica.bdev = nullptr;
  }

  device->io_device_registered = false;
  spdk_io_device_unregister(device, FreeDeviceAfterIoDeviceUnregister);
  return 0;
}

bool ReplicatedBdevIoTypeSupported(void* ctx,
                                   enum spdk_bdev_io_type io_type) {
  if (io_type != SPDK_BDEV_IO_TYPE_READ &&
      io_type != SPDK_BDEV_IO_TYPE_WRITE &&
      io_type != SPDK_BDEV_IO_TYPE_FLUSH &&
      io_type != SPDK_BDEV_IO_TYPE_WRITE_ZEROES &&
      io_type != SPDK_BDEV_IO_TYPE_UNMAP) {
    return false;
  }

  auto* device = static_cast<ReplicatedBdevDevice*>(ctx);
  for (const auto& replica : device->replicas) {
    if (!spdk_bdev_io_type_supported(replica.bdev, io_type)) {
      return false;
    }
  }
  return true;
}

spdk_io_channel* GetReplicatedBdevIoChannel(void* ctx) {
  return spdk_get_io_channel(ctx);
}

int GetReplicatedBdevMemoryDomains(void* ctx,
                                   struct spdk_memory_domain** domains,
                                   int array_size) {
  auto* device = static_cast<ReplicatedBdevDevice*>(ctx);
  if (device->replicas.empty()) {
    return 0;
  }
  return spdk_bdev_get_memory_domains(device->replicas[0].bdev, domains,
                                      array_size);
}

int CreateSpdkReplicatedBdev(const SpdkReplicatedBdevOptions& options,
                             SpdkReplicatedBdevCreateComplete cb_fn,
                             void* cb_arg) {
  Status status = ValidateSpdkReplicatedBdevOptions(options);
  if (!status.ok()) {
    int rc = StatusToErrno(status);
    CompleteCreate(cb_fn, cb_arg, rc);
    return rc;
  }

  {
    std::lock_guard<std::mutex> lock(RegistryMutex());
    if (FindDeviceLocked(options.name) != nullptr) {
      CompleteCreate(cb_fn, cb_arg, -EEXIST);
      return -EEXIST;
    }
  }

  std::unique_ptr<ReplicatedBdevDevice> device(new ReplicatedBdevDevice());
  device->options = options;
  device->required_replica_count = EffectiveRequiredReplicaCount(options);
  device->read_replica_index = PreferredReadReplicaIndex(options);
  device->open_thread = spdk_get_thread();
  ReplicatedBdevTraceConfig trace_config;
  trace_config.enabled = options.enable_trace;
  trace_config.sample_rate = options.trace_sample_rate;
  trace_config.max_events = options.trace_max_events;
  device->trace.Configure(trace_config);
  ReplicatedBdevMonitorConfig monitor_config;
  monitor_config.attribution_enabled =
      options.enable_metrics && options.enable_attribution_monitor;
  monitor_config.trace_enabled = options.enable_trace;
  monitor_config.trace_sample_rate = options.trace_sample_rate;
  monitor_config.trace_max_events = options.trace_max_events;
  monitor_config.replica_count = options.replicas.size();
  monitor_config.ticks_hz = spdk_get_ticks_hz();
  device->monitor.Configure(monitor_config);

  status = OpenAndClaimReplicas(options, ReplicatedBdevModule(),
                                HandleReplicaEvent, device.get(),
                                &device->replicas);
  if (!status.ok()) {
    int rc = StatusToErrno(status);
    CompleteCreate(cb_fn, cb_arg, rc);
    return rc;
  }

  status = ValidateReplicaGeometry(device->replicas, &device->block_size,
                                   &device->block_count);
  if (!status.ok()) {
    int rc = StatusToErrno(status);
    CleanupPartiallyCreatedDevice(device.get());
    CompleteCreate(cb_fn, cb_arg, rc);
    return rc;
  }

  InitializeBdevFromFirstReplica(device.get());
  if (device->bdev.name == nullptr) {
    CleanupPartiallyCreatedDevice(device.get());
    CompleteCreate(cb_fn, cb_arg, -ENOMEM);
    return -ENOMEM;
  }

  spdk_io_device_register(device.get(), CreateReplicatedBdevChannel,
                          DestroyReplicatedBdevChannel,
                          sizeof(ReplicatedBdevChannel),
                          device->options.name.c_str());
  device->io_device_registered = true;

  status = RegisterDeviceName(device.get());
  if (!status.ok()) {
    int rc = StatusToErrno(status);
    CleanupPartiallyCreatedDevice(device.get());
    CompleteCreate(cb_fn, cb_arg, rc);
    return rc;
  }

  int rc = spdk_bdev_register(&device->bdev);
  if (rc != 0) {
    RemoveDeviceName(device.get());
    CleanupPartiallyCreatedDevice(device.get());
    CompleteCreate(cb_fn, cb_arg, rc);
    return rc;
  }

  device.release();
  CompleteCreate(cb_fn, cb_arg, 0);
  return 0;
}

int DeleteSpdkReplicatedBdev(const std::string& bdev_name,
                             SpdkReplicatedBdevDeleteComplete cb_fn,
                             void* cb_arg) {
  return spdk_bdev_unregister_by_name(bdev_name.c_str(), ReplicatedBdevModule(),
                                      cb_fn, cb_arg);
}

Status GetSpdkReplicatedBdevMetrics(
    const std::string& bdev_name,
    ReplicationMetricsSnapshot* snapshot) {
  if (snapshot == nullptr) {
    return Status::InvalidArgument("metrics snapshot output must not be null");
  }

  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto* device = FindDeviceLocked(bdev_name);
  if (device == nullptr) {
    return Status::NoReplica("replicated bdev not found");
  }

  *snapshot = device->metrics.Snapshot();
  return Status::Ok();
}

Status ResetSpdkReplicatedBdevMetrics(const std::string& bdev_name) {
  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto* device = FindDeviceLocked(bdev_name);
  if (device == nullptr) {
    return Status::NoReplica("replicated bdev not found");
  }

  device->metrics.Reset();
  return Status::Ok();
}

Status GetSpdkReplicatedBdevMonitor(
    const std::string& bdev_name,
    ReplicatedBdevMonitorSnapshot* snapshot) {
  if (snapshot == nullptr) {
    return Status::InvalidArgument("monitor snapshot output must not be null");
  }

  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto* device = FindDeviceLocked(bdev_name);
  if (device == nullptr) {
    return Status::NoReplica("replicated bdev not found");
  }

  *snapshot = device->monitor.Snapshot();
  snapshot->replica_bdev_names.reserve(device->replicas.size());
  for (const auto& replica : device->replicas) {
    snapshot->replica_bdev_names.push_back(
        replica.bdev == nullptr ? "" : spdk_bdev_get_name(replica.bdev));
  }
  snapshot->trace_event_count = device->trace.EventCount();
  snapshot->trace_dropped_events = device->trace.DroppedEventCount();
  return Status::Ok();
}

Status ResetSpdkReplicatedBdevMonitor(const std::string& bdev_name) {
  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto* device = FindDeviceLocked(bdev_name);
  if (device == nullptr) {
    return Status::NoReplica("replicated bdev not found");
  }

  device->monitor.Reset();
  return Status::Ok();
}

Status GetSpdkReplicatedBdevTrace(const std::string& bdev_name,
                                  PerRequestTraceSnapshot* snapshot) {
  if (snapshot == nullptr) {
    return Status::InvalidArgument("trace snapshot output must not be null");
  }

  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto* device = FindDeviceLocked(bdev_name);
  if (device == nullptr) {
    return Status::NoReplica("replicated bdev not found");
  }

  *snapshot = device->trace.Snapshot();
  return Status::Ok();
}

Status ResetSpdkReplicatedBdevTrace(const std::string& bdev_name) {
  std::lock_guard<std::mutex> lock(RegistryMutex());
  auto* device = FindDeviceLocked(bdev_name);
  if (device == nullptr) {
    return Status::NoReplica("replicated bdev not found");
  }

  device->trace.Reset();
  return Status::Ok();
}

}  // namespace replicated_bdev
