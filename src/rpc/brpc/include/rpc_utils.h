#ifndef RPC_UTILS_H
#define RPC_UTILS_H

#include <iostream>
#include <fstream>
#include <sstream>
#include <string>
#include <limits>
#include <cstdint>
#include <bitset>
#include <queue>
#include <chrono>

#include <gflags/gflags.h>
#include <brpc/server.h>
#include <brpc/rdma/rdma_helper.h>

#include "db.pb.h"

#define NOFDB_INFO(fmt, ...) do { \
    printf("[INFO] " fmt, ##__VA_ARGS__); \
} while(0)

#define NOFDB_ERROR(fmt, ...) do { \
    printf("[%s:%d][%s] " fmt, __FILE__, __LINE__, __func__, ##__VA_ARGS__); \
} while(0)

using nofdb::DBMaintainService;
using nofdb::DBNode;
using nofdb::DBKVS;
using nofdb::DBReplication;
using nofdb::DBMaintainRequest;
using nofdb::DBMaintainReply;

/** Info Structures */

struct ReplicationInfo
{
  uint32_t node_id;
  // FIXME: 这里应该不是 node_ip，而是 node_tr_info
  std::string node_ip;
  // LBA are the same

  ReplicationInfo() {}

  ReplicationInfo(const uint32_t &id, const std::string &ip)
  {
    node_id = id;
    node_ip = ip;
  }
};

struct KVSInfo
{
  uint32_t kvs_id;
  uint32_t belong_to_node_id;
  uint32_t required_cpu_core_num;
  std::string using_cpu_cores;
  std::string using_ports;
  std::vector<ReplicationInfo> replications;
};

struct NodeInfo
{
  uint32_t node_id;
  std::string node_ip;
  uint32_t maintainer_port;
  std::vector<KVSInfo> kvses;
  std::string remaining_cpu_cores;    // bitmap string
  std::string remaining_ports;
};

/** KVS, node_id, port 映射表 */
struct ClientConfigureTableEntry
{
  uint32_t kvs_id;
  uint32_t node_id;
  std::string node_ip;
  std::string using_ports;

  ClientConfigureTableEntry(const uint32_t &kvs_id_, const uint32_t &node_id_,
                            const std::string &node_ip_, std::string &using_ports_)
  {
    kvs_id = kvs_id_;
    node_id = node_id_;
    node_ip = node_ip_;
    using_ports = using_ports_;
  }
};


inline double calculate_cpu_utilization(uint64_t &last_total_time, uint64_t &last_process_time)
{
  std::ifstream proc_stat("/proc/stat");
  std::ifstream self_stat("/proc/self/stat");

  if (!proc_stat.is_open() || !self_stat.is_open())
  {
    return -1.0; // Error opening files
  }

  proc_stat.seekg(0);
  self_stat.seekg(0);

  std::string line;
  uint64_t user, nice, system, idle, iowait, irq, softirq, steal;
  uint64_t utime, stime;

  if (std::getline(proc_stat, line))
  {
    std::istringstream iss(line);
    iss.ignore(5, ' '); // Skip "cpu"
    iss >> user >> nice >> system >> idle >> iowait >> irq >> softirq >> steal;
  }
  else
  {
    return -1.0; // Error reading /proc/stat
  }

  if (std::getline(self_stat, line))
  {
    std::istringstream iss(line);
    for (int i = 0; i < 13; ++i)
    {
      iss.ignore(std::numeric_limits<std::streamsize>::max(), ' ');
    }
    iss >> utime >> stime;
  }
  else
  {
    return -1.0; // Error reading /proc/self/stat
  }

  uint64_t total_time = user + nice + system + idle + iowait + irq + softirq + steal;
  uint64_t process_time = utime + stime;

  double utilization = 0.0;
  if (last_total_time > 0 && last_process_time > 0)
  {
    uint64_t total_delta = total_time - last_total_time;
    uint64_t process_delta = process_time - last_process_time;
    if (total_delta > 0)
    {
      int num_cores = std::thread::hardware_concurrency();
      utilization = 100.0 * process_delta / (total_delta / num_cores);
    }
  }

  last_total_time = total_time;
  last_process_time = process_time;

  return utilization;
}

inline std::string hexToBinary(const std::string &hexStr)
{
  std::string cleanHexStr = hexStr;
  if (cleanHexStr.substr(0, 2) == "0x" || cleanHexStr.substr(0, 2) == "0X")
  {
    cleanHexStr = cleanHexStr.substr(2);
  }
  std::string binaryStr;
  for (char hexChar : cleanHexStr)
  {
    int hexValue = (hexChar >= '0' && hexChar <= '9') ? hexChar - '0' : (hexChar - 'A' + 10);
    std::bitset<4> bin(hexValue);
    binaryStr += bin.to_string();
  }
  binaryStr = binaryStr.substr(binaryStr.find('1'));
  return binaryStr;
}

/** 
 * @brief split the alternate ports string, and check validation
 * @param ports_str format is as: <uint16_t>;<uint16_t>;<uint16_t>;<uint16_t>
 * @param ports_num get the mount of alternate ports
 * @param separator default is: ','
 * @return std::queue
 */
inline std::queue<uint16_t> split_ports_string(const std::string &ports_str, size_t &ports_num, 
                                        const char separator = ',')
{
  std::stringstream ss(ports_str);
  std::string token;
  std::queue<uint16_t> all_ports;
  ports_num = 0;
  while (std::getline(ss, token, separator))
  {
    int port = std::stoi(token);
    if (port < 0 || port > 65535)
    {
      NOFDB_ERROR("Error: Invalid port! Valid port Range is: 0 ~ 65535\n");
      // exit program
      exit(EXIT_FAILURE);
    }
    all_ports.push(static_cast<uint16_t>(port));
    ports_num++;
  }

  return all_ports;
}

/** 
 * @brief split the server_addrs in NoFDBConfig. serves the ReplicationInfo
 * @param server_addrs all nodes server infos like: "0,xxxx|1,xxxx|2,xxxx"
 * @param separator_node default is: '|'. separate different nodes' info
 * @param separator_id_ip default is: ','. separate node's id and ip
 * @return std::pair
 */
inline std::vector<std::pair<uint32_t, std::string>> 
split_server_addrs(const std::string &server_addrs, 
                    const char separator_node = '|',
                    const char separator_id_ip = ',')
{
  std::vector<std::pair<uint32_t, std::string>> res;
  std::istringstream ss(server_addrs);
  std::string segment;
  while (std::getline(ss, segment, separator_node))
  {
    // separate id and ip
    size_t comma_pos = segment.find(',');
    // not safe. should check valid before static_cast
    uint32_t node_id = static_cast<uint32_t>(std::stoi(segment.substr(0, comma_pos)));
    std::string node_ip = segment.substr(comma_pos + 1);
    res.emplace_back(node_id, node_ip);
  }
  return res;
}

/**
 * @brief Serialize DBNode message to String, for convenience of sending maintain messages
 * @param node_info NodeInfo structure to be serialized to string
 * @return std::string
 */
inline std::string SerializeNodeInfoToString(const NodeInfo &node_info)
{
  DBNode dbnode_msg;
  dbnode_msg.set_node_id(node_info.node_id);
  dbnode_msg.set_node_ip(node_info.node_ip);
  dbnode_msg.set_maintainer_port(node_info.maintainer_port);
  dbnode_msg.set_remaining_cpu_cores(node_info.remaining_cpu_cores);
  dbnode_msg.set_remaining_ports(node_info.remaining_ports);
  // add kvses
  for (size_t i = 0; i < node_info.kvses.size(); i++)
  {
    DBKVS *db_kvs = dbnode_msg.add_kvses();
    db_kvs->set_kvs_id(node_info.kvses[i].kvs_id);
    db_kvs->set_belong_to_node_id(node_info.kvses[i].belong_to_node_id);
    db_kvs->set_required_cpu_core_num(node_info.kvses[i].required_cpu_core_num);
    // db_kvs->set_using_cpu_cores(node_info.kvses[i].using_cpu_cores);
    db_kvs->set_using_ports(node_info.kvses[i].using_ports);
    // add replications
    for (size_t j = 0; j < node_info.kvses[i].replications.size(); j++)
    {
      DBReplication *db_rep = db_kvs->add_replications();
      db_rep->set_node_id(node_info.kvses[i].replications[j].node_id);
      db_rep->set_node_ip(node_info.kvses[i].replications[j].node_ip);
    }
  }

  // 序列化
  std::string dbnode_msg_str;
  dbnode_msg.SerializeToString(&dbnode_msg_str);

  return dbnode_msg_str;
}

/**
 * @brief Parse DBNode message from string
 * @param dbnode_data DBNode message string
 * @return NodeInfo
 */
inline NodeInfo ParseNodeInfoFromString(const std::string &dbnode_data)
{
  DBNode dbnode_msg;
  if (!dbnode_msg.ParseFromString(dbnode_data))
  {
    NOFDB_ERROR("Failed to parse DBNode serialized message string\n");
    exit(EXIT_FAILURE);
  }
  // protobuf parsed succeeded
  NodeInfo new_node_info;
  new_node_info.node_id = dbnode_msg.node_id();
  new_node_info.node_ip = dbnode_msg.node_ip();
  new_node_info.maintainer_port = dbnode_msg.maintainer_port();
  new_node_info.remaining_cpu_cores = dbnode_msg.remaining_cpu_cores();
  new_node_info.remaining_ports = dbnode_msg.remaining_ports();
  // fill kvses
  for (int i = 0; i < dbnode_msg.kvses_size(); i++)
  {
    KVSInfo new_kvs_info;
    DBKVS dbkvs_msg = dbnode_msg.kvses(i);
    new_kvs_info.kvs_id = dbkvs_msg.kvs_id();
    new_kvs_info.belong_to_node_id = dbkvs_msg.belong_to_node_id();
    new_kvs_info.required_cpu_core_num = dbkvs_msg.required_cpu_core_num();
    // new_kvs_info.using_cpu_cores = dbkvs_msg.using_cpu_cores();
    new_kvs_info.using_ports = dbkvs_msg.using_ports();
    // fill replications
    for (int j = 0; j < dbkvs_msg.replications_size(); j++)
    {
      ReplicationInfo new_rep_info;
      DBReplication dbrep_msg = dbkvs_msg.replications(j);
      new_rep_info.node_id = dbrep_msg.node_id();
      new_rep_info.node_ip = dbrep_msg.node_ip();
      new_kvs_info.replications.push_back(new_rep_info);
    }
    new_node_info.kvses.push_back(new_kvs_info);
  }

  return new_node_info;
}


// Timer
class NoFDBTimer
{
public:
	NoFDBTimer() : tp_(std::chrono::high_resolution_clock::now()) {}
	void Reset()
	{
		tp_ = std::chrono::high_resolution_clock::now();
        // std::cout << std::endl << "Timer is reset" << std::endl;
	}
	double GetDurationSec()
	{
		auto tt = std::chrono::high_resolution_clock::now();
		return std::chrono::duration_cast<std::chrono::duration<double>>(tt - tp_).count();
	}
	double GetDurationMs()
	{
		auto tt = std::chrono::high_resolution_clock::now();
		return std::chrono::duration_cast<std::chrono::duration<double, std::milli>>(tt - tp_).count();
	}
	double GetDurationUs()
	{
		auto tt = std::chrono::high_resolution_clock::now();
		return std::chrono::duration_cast<std::chrono::duration<double, std::micro>>(tt - tp_).count();
	}
	uint64_t GetDurationNs()
	{
		auto tt = std::chrono::high_resolution_clock::now();
		return std::chrono::duration_cast<std::chrono::duration<uint64_t, std::nano>>(tt - tp_).count();
	}

private:
	std::chrono::high_resolution_clock::time_point tp_;
};

inline int parse_brpc_point(const std::string &addr, butil::EndPoint &point){
  if (butil::str2endpoint(addr.c_str(), &point) < 0) {
    std::cerr << "Invalid listen address:" << addr;
    return -1;
  } 
  return 0;
}


#endif // RPC_UTILS_H
