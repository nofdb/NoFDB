#ifndef NOF_CONFIG_H
#define NOF_CONFIG_H

namespace NoFConfig {

constexpr static int initiator_core_id = 1;
constexpr static bool initiator_polling_sleep = true;
constexpr static int initiator_startup_sleep_seconds = 1;
constexpr static int initiator_idle_sleep_us = 100;
constexpr static int controller_poll_interval_ms = 100;
constexpr static double read_timeout_seconds = 5;
constexpr static double write_timeout_seconds = 60;
constexpr static int shm_id = 100;

constexpr static const char* server_addrs =
    "0,trtype:rdma adrfam:IPv4 traddr:10.10.1.2 trsvcid:4420 "
    "subnqn:nqn.2024-12.io.spdk:0|"
    "1,trtype:rdma adrfam:IPv4 traddr:10.10.1.3 trsvcid:4420 "
    "subnqn:nqn.2024-12.io.spdk:1|"
    "2,trtype:rdma adrfam:IPv4 traddr:10.10.1.4 trsvcid:4420 "
    "subnqn:nqn.2024-12.io.spdk:2";

}  // namespace NoFConfig

#endif  // NOF_CONFIG_H
