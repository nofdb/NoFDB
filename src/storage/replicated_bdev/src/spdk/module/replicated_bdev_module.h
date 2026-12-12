#ifndef REPLICATED_BDEV_SRC_SPDK_MODULE_REPLICATED_BDEV_MODULE_H
#define REPLICATED_BDEV_SRC_SPDK_MODULE_REPLICATED_BDEV_MODULE_H

struct spdk_bdev_fn_table;
struct spdk_bdev_module;

namespace replicated_bdev {

spdk_bdev_module* ReplicatedBdevModule();

const spdk_bdev_fn_table* ReplicatedBdevFnTable();

}  // namespace replicated_bdev

#endif  // REPLICATED_BDEV_SRC_SPDK_MODULE_REPLICATED_BDEV_MODULE_H
