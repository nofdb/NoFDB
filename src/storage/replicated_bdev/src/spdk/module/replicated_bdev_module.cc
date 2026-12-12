#include "module/replicated_bdev_module.h"

#include "device/replicated_bdev_device.h"
#include "io/replicated_bdev_io.h"
#include "spdk/bdev_module.h"

namespace replicated_bdev {

namespace {

int ModuleInit() { return 0; }

void ModuleFini() {}

int GetIoContextSize() {
  return static_cast<int>(sizeof(ReplicatedBdevIo));
}

}  // namespace

const spdk_bdev_fn_table* ReplicatedBdevFnTable() {
  static spdk_bdev_fn_table table = [] {
    spdk_bdev_fn_table fn = {};
    fn.destruct = DestructReplicatedBdevDevice;
    fn.submit_request = SubmitReplicatedBdevRequest;
    fn.io_type_supported = ReplicatedBdevIoTypeSupported;
    fn.get_io_channel = GetReplicatedBdevIoChannel;
    fn.get_memory_domains = GetReplicatedBdevMemoryDomains;
    return fn;
  }();
  return &table;
}

spdk_bdev_module* ReplicatedBdevModule() {
  static spdk_bdev_module module = [] {
    spdk_bdev_module value = {};
    value.module_init = ModuleInit;
    value.module_fini = ModuleFini;
    value.name = "replicated_bdev";
    value.get_ctx_size = GetIoContextSize;
    return value;
  }();
  return &module;
}

}  // namespace replicated_bdev

SPDK_BDEV_MODULE_REGISTER(replicated_bdev,
                          replicated_bdev::ReplicatedBdevModule())
