SPDK_ROOT_DIR ?= /users/cooliang/setups/NoFDB/deps/spdk-nofdb
NOFDB_REPO_DIR ?= /users/cooliang/setups/NoFDB

include $(SPDK_ROOT_DIR)/mk/spdk.common.mk
include $(SPDK_ROOT_DIR)/mk/spdk.modules.mk

APP = replicated_bdev_smoke

CXX_SRCS := replicated_bdev_smoke.cpp

CXXFLAGS += -std=c++17
CXXFLAGS += -I$(NOFDB_REPO_DIR)/src/storage/replicated_bdev/include
CXXFLAGS += -I$(NOFDB_REPO_DIR)/src/storage/replicated_bdev/src
CXXFLAGS += -I$(NOFDB_REPO_DIR)/src/storage/replicated_bdev/src/spdk
CXXFLAGS += -I$(SPDK_ROOT_DIR)/module/bdev/malloc

SPDK_LIB_LIST = $(ALL_MODULES_LIST) event event_bdev conf

ifeq ($(OS),Linux)
SPDK_LIB_LIST += event_nbd
endif

ifeq ($(SPDK_ROOT_DIR)/lib/env_dpdk,$(CONFIG_ENV))
SPDK_LIB_LIST += env_dpdk_rpc
endif

include $(SPDK_ROOT_DIR)/mk/spdk.app_cxx.mk
