cmake_minimum_required(VERSION 3.14)

project(nofdb_brpc C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(Threads REQUIRED)
find_package(OpenSSL REQUIRED)
find_package(Protobuf REQUIRED)

set(NOFDB_REPO_ROOT "${CMAKE_CURRENT_LIST_DIR}/../../.." CACHE PATH "NoFDB repository root")
set(NOFDB_DEPS_PREFIX "" CACHE PATH "Optional install prefix for NoFDB dependencies")
set(NOFDB_BRPC_ROOT "${NOFDB_REPO_ROOT}/deps/brpc-nofdb" CACHE PATH "brpc-nofdb source root")
set(NOFDB_ROCKSDB_ROOT "${NOFDB_REPO_ROOT}/deps/rocksdb-nofdb" CACHE PATH "rocksdb-nofdb source root")
set(NOFDB_ROCKSDB_BUILD_DIR "${NOFDB_REPO_ROOT}/build/deps/rocksdb-nofdb" CACHE PATH "rocksdb-nofdb build output root")
set(NOFDB_SPDK_ROOT "${NOFDB_REPO_ROOT}/deps/spdk-nofdb" CACHE PATH "spdk-nofdb source root")

function(nofdb_require_found variable description)
  if(NOT DEFINED ${variable} OR "${${variable}}" STREQUAL "" OR "${${variable}}" MATCHES "-NOTFOUND$")
    message(FATAL_ERROR
      "Missing ${description}. Build/install dependencies first or set "
      "NOFDB_DEPS_PREFIX, NOFDB_BRPC_ROOT, or NOFDB_ROCKSDB_ROOT explicitly. "
      "${variable}='${${variable}}'")
  endif()
endfunction()

option(NOFDB_PLUGIN "Enable NoFDB plugin options in RocksDB" ON)
option(USE_NOFDB "Use NoFDB implementation through modified RocksDB" ON)
option(SYNC_WRITE "Enable synchronous write path" OFF)
option(CHECK_ALIVE "Enable monitor heartbeat checking" OFF)
option(PRINT_MSG "Print request and reply details" OFF)
option(DEBUG "Enable legacy debug hooks" OFF)
option(RPC_REPLICA "Enable RPC replication latency accounting" OFF)
option(NOFDB_ENABLE_DIAGNOSTICS "Enable NoFDB smoke diagnostics in server/client objects" OFF)
option(NOFDB_BRPC_BUILD_SERVERS "Build NoFDB full owner-poller server binary" ON)
option(NOFDB_BRPC_BUILD_LEGACY_CLIENT "Build legacy monitor-backed NoFDBClient wrapper" ON)
option(NOFDB_LOCAL_PROCESS_PROFILE "Build NoFDB RPC objects with the local-process foreground profile" ON)
option(NOFDB_WITH_NATIVE_RDMA "Build native RDMA owner data backend and high-performance client" OFF)
option(NOFDB_WAL_BUFFERED_NVMEOF_MODE "Build NoFDB RPC objects with WAL buffered NVMe-oF mode enabled" OFF)
option(NOFDB_BACKGROUND_CHUNKED_WRITE "Build NoFDB RPC objects with chunked background write enabled" ON)

set(NOFDB_PROTO "${NOFDB_REPO_ROOT}/src/proto/db.proto")
protobuf_generate_cpp(NOFDB_PROTO_SRCS NOFDB_PROTO_HDRS "${NOFDB_PROTO}")

find_path(ROCKSDB_INCLUDE_DIR
  NAMES rocksdb/db.h
  HINTS
    "${NOFDB_DEPS_PREFIX}/include"
    "${NOFDB_ROCKSDB_ROOT}/include"
)
nofdb_require_found(ROCKSDB_INCLUDE_DIR "RocksDB headers")

find_library(BRPC_LIB
  NAMES brpc libbrpc.a
  HINTS
    "${NOFDB_DEPS_PREFIX}/lib"
    "${NOFDB_BRPC_ROOT}/build/output/lib"
    "${NOFDB_BRPC_ROOT}/output/lib"
    "${NOFDB_BRPC_ROOT}/lib"
)
nofdb_require_found(BRPC_LIB "modified brpc library")

find_path(BRPC_INCLUDE_DIR
  NAMES brpc/options.pb.h
  HINTS
    "${NOFDB_DEPS_PREFIX}/include"
    "${NOFDB_BRPC_ROOT}/build/output/include"
    "${NOFDB_BRPC_ROOT}/output/include"
    "${NOFDB_BRPC_ROOT}/include"
    "${NOFDB_BRPC_ROOT}/src"
)
nofdb_require_found(BRPC_INCLUDE_DIR "modified brpc headers")

find_library(GLOG_LIB NAMES glog HINTS "${NOFDB_DEPS_PREFIX}/lib")
nofdb_require_found(GLOG_LIB "glog library")
find_library(GFLAGS_LIB NAMES gflags HINTS "${NOFDB_DEPS_PREFIX}/lib")
nofdb_require_found(GFLAGS_LIB "gflags library")
find_library(LEVELDB_LIB NAMES leveldb HINTS "${NOFDB_DEPS_PREFIX}/lib")
nofdb_require_found(LEVELDB_LIB "LevelDB library")
find_library(EVENT_LIB NAMES event HINTS "${NOFDB_DEPS_PREFIX}/lib")
nofdb_require_found(EVENT_LIB "libevent library")

if(NOFDB_WITH_NATIVE_RDMA)
  find_path(INFINIBAND_INCLUDE_DIR
    NAMES infiniband/verbs.h
    HINTS "${NOFDB_DEPS_PREFIX}/include"
  )
  nofdb_require_found(INFINIBAND_INCLUDE_DIR "libibverbs headers")
  find_library(IBVERBS_LIB
    NAMES ibverbs
    HINTS "${NOFDB_DEPS_PREFIX}/lib"
  )
  nofdb_require_found(IBVERBS_LIB "libibverbs library")
endif()

add_library(nofdb_brpc_options INTERFACE)
target_compile_options(nofdb_brpc_options INTERFACE -O2)
target_compile_definitions(nofdb_brpc_options
  INTERFACE
    $<$<BOOL:${NOFDB_PLUGIN}>:NOFDB_PLUGIN_ENABLED>
    $<$<BOOL:${USE_NOFDB}>:USE_NOFDB>
    $<$<BOOL:${SYNC_WRITE}>:SYNC_WRITE>
    $<$<BOOL:${CHECK_ALIVE}>:CHECK_ALIVE>
    $<$<BOOL:${PRINT_MSG}>:PRINT_MSG>
    $<$<BOOL:${DEBUG}>:DEBUG>
    $<$<BOOL:${RPC_REPLICA}>:RPC_REPLICA>
    $<$<BOOL:${NOFDB_ENABLE_DIAGNOSTICS}>:NOFDB_ENABLE_DIAGNOSTICS>
    $<$<BOOL:${NOFDB_LOCAL_PROCESS_PROFILE}>:NOFDB_LOCAL_PROCESS_PROFILE>
    $<$<BOOL:${NOFDB_WITH_NATIVE_RDMA}>:NOFDB_WITH_NATIVE_RDMA=1>
    $<$<BOOL:${NOFDB_WAL_BUFFERED_NVMEOF_MODE}>:NOFDB_WAL_BUFFERED_NVMEOF_MODE>
)

if(NOFDB_BACKGROUND_CHUNKED_WRITE)
  target_compile_definitions(nofdb_brpc_options INTERFACE NOFDB_BACKGROUND_CHUNKED_WRITE=1)
else()
  target_compile_definitions(nofdb_brpc_options INTERFACE NOFDB_BACKGROUND_CHUNKED_WRITE=0)
endif()

add_library(nofdb_proto STATIC ${NOFDB_PROTO_SRCS} ${NOFDB_PROTO_HDRS})
target_include_directories(nofdb_proto
  PUBLIC
    "${CMAKE_CURRENT_BINARY_DIR}"
    "${CMAKE_CURRENT_BINARY_DIR}/src/proto"
    ${Protobuf_INCLUDE_DIRS}
)
target_link_libraries(nofdb_proto PUBLIC ${Protobuf_LIBRARIES})

add_library(nofdb_native_rpc_common STATIC
  src/nofdb_native_rpc_wire.cc
  src/nofdb_native_tcp_transport.cc
  src/nofdb_native_rdma_transport.cc
  src/nofdb_owner_routing.cc
)

target_include_directories(nofdb_native_rpc_common
  PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
    "${ROCKSDB_INCLUDE_DIR}"
    "${NOFDB_ROCKSDB_ROOT}"
    $<$<BOOL:${NOFDB_WITH_NATIVE_RDMA}>:${INFINIBAND_INCLUDE_DIR}>
)

target_link_libraries(nofdb_native_rpc_common
  PUBLIC
    nofdb_brpc_options
    $<$<BOOL:${NOFDB_WITH_NATIVE_RDMA}>:${IBVERBS_LIB}>
)

find_library(ROCKSDB_LIB
  NAMES rocksdb librocksdb.a
  HINTS
    "${NOFDB_ROCKSDB_BUILD_DIR}"
    "${NOFDB_ROCKSDB_BUILD_DIR}/lib"
    "${NOFDB_DEPS_PREFIX}/lib"
    "${NOFDB_ROCKSDB_ROOT}/build"
    "${NOFDB_ROCKSDB_ROOT}/build/lib"
    "${NOFDB_ROCKSDB_ROOT}"
)
nofdb_require_found(ROCKSDB_LIB "modified RocksDB library")
include("${NOFDB_ROCKSDB_ROOT}/db/nofdb/table/cmake/FindSPDK.cmake")

set(NOFDB_ROCKSDB_RUNTIME_LIBS
  ${ROCKSDB_LIB}
  rt
  snappy
  z
  bz2
  lz4
  zstd
  ${SPDK_LIBRARY_DEPENDENCIES}
)

set(NOFDB_ROCKSDB_CLIENT_LIBS
  ${ROCKSDB_LIB}
  rt
  snappy
  z
  bz2
  lz4
  zstd
  ${SPDK_LIBRARY_DEPENDENCIES}
)

set(NOFDB_BRPC_CLIENT_SOURCES
  src/nofdb_connection.cc
  src/nofdb_high_performance_client.cc
)
if(NOFDB_BRPC_BUILD_LEGACY_CLIENT)
  list(APPEND NOFDB_BRPC_CLIENT_SOURCES
    src/nofdb_client.cc
    "${NOFDB_REPO_ROOT}/src/monitor/src/nofdb_monitor_brpc.cc")
endif()

add_library(nofdb_brpc_client STATIC ${NOFDB_BRPC_CLIENT_SOURCES})

target_include_directories(nofdb_brpc_client
  PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
    "${NOFDB_REPO_ROOT}/src/monitor/include"
    "${BRPC_INCLUDE_DIR}"
    "${NOFDB_BRPC_ROOT}/src"
    "${ROCKSDB_INCLUDE_DIR}"
    "${NOFDB_ROCKSDB_ROOT}"
)

target_link_libraries(nofdb_brpc_client
  PUBLIC
    nofdb_brpc_options
    nofdb_proto
    nofdb_native_rpc_common
    ${NOFDB_ROCKSDB_CLIENT_LIBS}
    ${BRPC_LIB}
    Threads::Threads
    ${GFLAGS_LIB}
    ${GLOG_LIB}
    ${LEVELDB_LIB}
    ${EVENT_LIB}
    ${Protobuf_LIBRARIES}
    OpenSSL::SSL
    OpenSSL::Crypto
    dl
)

if(NOFDB_BRPC_BUILD_SERVERS)
  set(NOFDB_SERVER_COMMON_LIBS
    nofdb_brpc_client
  )

  add_library(nofdb_full_rpc STATIC
    src/nofdb_baidu_std_minimal_codec.cc
    src/nofdb_full_rpc_latency_breakdown.cc
    src/nofdb_owner_batch_admission.cc
    src/nofdb_owner_native_tcp_poller.cc
    src/nofdb_owner_rdma_poller.cc
    src/nofdb_owner_socket_poller.cc
    src/nofdb_full_server.cc
  )

  target_include_directories(nofdb_full_rpc
    PUBLIC
      "${CMAKE_CURRENT_SOURCE_DIR}/include"
      "${NOFDB_REPO_ROOT}/src/monitor/include"
      "${BRPC_INCLUDE_DIR}"
      "${NOFDB_BRPC_ROOT}/src"
      "${ROCKSDB_INCLUDE_DIR}"
      "${NOFDB_ROCKSDB_ROOT}"
      ${SPDK_INCLUDE_DIRS}
  )

  target_link_directories(nofdb_full_rpc
    PUBLIC
      ${SPDK_LIBRARY_DIRS}
      ${SYS_LIBRARY_DIRS}
  )

  target_link_libraries(nofdb_full_rpc
    PUBLIC
      ${NOFDB_SERVER_COMMON_LIBS}
      nofdb_native_rpc_common
      ${NOFDB_ROCKSDB_RUNTIME_LIBS}
  )

  add_executable(nofdb_full_server src/nofdb_full_server_main.cc)
  target_include_directories(nofdb_full_server PRIVATE ${SPDK_INCLUDE_DIRS})
  target_link_directories(nofdb_full_server PRIVATE ${SPDK_LIBRARY_DIRS} ${SYS_LIBRARY_DIRS})
  target_link_libraries(nofdb_full_server PRIVATE nofdb_full_rpc)
endif()

message(STATUS "NOFDB_REPO_ROOT: ${NOFDB_REPO_ROOT}")
message(STATUS "NOFDB_BRPC_ROOT: ${NOFDB_BRPC_ROOT}")
message(STATUS "NOFDB_ROCKSDB_ROOT: ${NOFDB_ROCKSDB_ROOT}")
message(STATUS "NOFDB_BRPC_BUILD_SERVERS: ${NOFDB_BRPC_BUILD_SERVERS}")
message(STATUS "NOFDB_BRPC_BUILD_LEGACY_CLIENT: ${NOFDB_BRPC_BUILD_LEGACY_CLIENT}")
message(STATUS "NOFDB_ENABLE_DIAGNOSTICS: ${NOFDB_ENABLE_DIAGNOSTICS}")
message(STATUS "NOFDB_LOCAL_PROCESS_PROFILE: ${NOFDB_LOCAL_PROCESS_PROFILE}")
message(STATUS "NOFDB_WITH_NATIVE_RDMA: ${NOFDB_WITH_NATIVE_RDMA}")
message(STATUS "NOFDB_WAL_BUFFERED_NVMEOF_MODE: ${NOFDB_WAL_BUFFERED_NVMEOF_MODE}")
message(STATUS "NOFDB_BACKGROUND_CHUNKED_WRITE: ${NOFDB_BACKGROUND_CHUNKED_WRITE}")
if(NOFDB_WITH_NATIVE_RDMA)
  message(STATUS "IBVERBS_LIB: ${IBVERBS_LIB}")
endif()
if(NOFDB_BRPC_BUILD_SERVERS)
  message(STATUS "ROCKSDB_LIB: ${ROCKSDB_LIB}")
endif()
message(STATUS "BRPC_LIB: ${BRPC_LIB}")
message(STATUS "BRPC_INCLUDE_DIR: ${BRPC_INCLUDE_DIR}")
