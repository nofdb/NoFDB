#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  setup/evaluation/05_latency_breakdown/prepare_cassandra_family_env.sh --config <config> [--dry-run]

Prepares the CloudLab-side Cassandra-family baseline dependencies:
  - Internal SSH key for client-to-server private-network collection.
  - Java 8 and Maven on the YCSB client.
  - Java 8 JDK, Ant, and Apache Cassandra 3.11.4 binary distribution on servers.
  - YCSB 0.17.0 source tree on the client.
  - Presence of the Depart submodule in the remote NoFDB checkout.

The script downloads dependencies from the CloudLab nodes. It does not upload
large local artifacts over the external network.
USAGE
}

config=""
dry_run=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config="${2:-}"
      shift 2
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

[[ -n "$config" ]] || { echo "--config is required" >&2; exit 2; }
[[ -f "$config" ]] || { echo "config not found: $config" >&2; exit 2; }
if [[ "$config" != /* ]]; then
  config="$(pwd)/$config"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

# shellcheck disable=SC1090
source "$config"
export NOFDB_EVAL_REPO_ROOT="$REPO_ROOT"

# shellcheck disable=SC1091
source "$REPO_ROOT/test/evaluation/common/cloudlab_common.sh"

cloudlab_log "install internal SSH key for CloudLab private-network collection"
"$REPO_ROOT/setup/evaluation/install_internal_ssh_key.sh" --config "$config"

if declare -p NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVERS >/dev/null 2>&1; then
  prepare_client="$NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_CLIENT"
  prepare_servers=("${NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVERS[@]}")
else
  prepare_client="$NOFDB_EVAL_CLIENT"
  prepare_servers=("${NOFDB_EVAL_SERVERS[@]}")
fi

cassandra_root="${NOFDB_EVAL_CASSANDRA_SOURCE_ROOT:-${NOFDB_EVAL_HOME}/apache-cassandra-3.11.4}"
ycsb_root="${NOFDB_EVAL_BASELINE_JAVA_YCSB_ROOT:-${NOFDB_EVAL_HOME}/YCSB-0.17.0}"
cassandra_url="${NOFDB_EVAL_CASSANDRA_3114_URL:-https://archive.apache.org/dist/cassandra/3.11.4/apache-cassandra-3.11.4-bin.tar.gz}"
ycsb_source_url="${NOFDB_EVAL_YCSB_0170_SOURCE_URL:-https://github.com/brianfrankcooper/YCSB/archive/refs/tags/0.17.0.tar.gz}"
depart_root="${NOFDB_EVAL_DEPART_SOURCE_ROOT:-${NOFDB_EVAL_REMOTE_REPO}/deps/depart-nofdb}"

q() {
  printf '%q' "$1"
}

run_remote() {
  local host="$1"
  shift
  local command="$*"
  if [[ "$dry_run" -eq 1 ]]; then
    printf '[dry-run] %s: %s\n' "$host" "$command"
    return 0
  fi
  cloudlab_ssh_bash "$host" "$command"
}

prepare_server() {
  local host="$1"
  cloudlab_log "prepare Cassandra server dependency on $host"
  run_remote "$host" "
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y openjdk-8-jdk-headless ant python2 python-is-python2 build-essential >/tmp/nofdb_prepare_cassandra_java_ant.log 2>&1
sudo update-alternatives --set python /usr/bin/python2 >/tmp/nofdb_prepare_cassandra_python_alt.log 2>&1 || true
mkdir -p $(q "$(dirname "$cassandra_root")")
if [[ ! -x $(q "$cassandra_root/bin/cassandra") ]]; then
  tmp=/tmp/apache-cassandra-3.11.4-bin.tar.gz
  rm -f \"\$tmp\"
  wget -q -O \"\$tmp\" $(q "$cassandra_url")
  rm -rf $(q "$cassandra_root") $(q "$(dirname "$cassandra_root")/apache-cassandra-3.11.4")
  tar -xzf \"\$tmp\" -C $(q "$(dirname "$cassandra_root")")
fi
$(q "$cassandra_root/bin/cassandra") -v >/tmp/nofdb_prepare_cassandra_version.log 2>&1 || true
java -version >/tmp/nofdb_prepare_cassandra_java_version.log 2>&1
ant -version >/tmp/nofdb_prepare_cassandra_ant_version.log 2>&1
python --version >/tmp/nofdb_prepare_cassandra_python_version.log 2>&1
"
}

prepare_client_node() {
  local host="$1"
  cloudlab_log "prepare Java YCSB client dependency on $host"
  run_remote "$host" "
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
sudo apt-get update -qq
sudo apt-get install -y openjdk-8-jdk-headless maven python2 python-is-python2 build-essential >/tmp/nofdb_prepare_ycsb_java_maven.log 2>&1
sudo update-alternatives --set java /usr/lib/jvm/java-8-openjdk-amd64/jre/bin/java >/tmp/nofdb_prepare_ycsb_java_alt.log 2>&1 || true
sudo update-alternatives --set python /usr/bin/python2 >/tmp/nofdb_prepare_ycsb_python_alt.log 2>&1 || true
mkdir -p $(q "$(dirname "$ycsb_root")")
if [[ ! -x $(q "$ycsb_root/bin/ycsb") ]]; then
  tmp=/tmp/ycsb-0.17.0-source.tar.gz
  rm -f \"\$tmp\"
  wget -q -O \"\$tmp\" $(q "$ycsb_source_url")
  rm -rf $(q "$ycsb_root") $(q "$(dirname "$ycsb_root")/YCSB-0.17.0")
  tar -xzf \"\$tmp\" -C $(q "$(dirname "$ycsb_root")")
fi
cd $(q "$ycsb_root")
export JAVA_HOME=/usr/lib/jvm/java-8-openjdk-amd64
export PATH=\"\$JAVA_HOME/bin:\$PATH\"
mvn -q -pl site.ycsb:cassandra-binding -am package -DskipTests
java -version >/tmp/nofdb_prepare_ycsb_java_version.log 2>&1
mvn -version > /tmp/nofdb_prepare_ycsb_maven_version.log 2>&1
"
}

check_depart_source_on_server() {
  local host="$1"
  cloudlab_log "check remote Depart source on $host:$depart_root"
  run_remote "$host" "
set -euo pipefail
[[ -d $(q "$depart_root") ]] || { echo 'missing remote Depart source; pull NoFDB submodules first' >&2; exit 60; }
[[ -f $(q "$depart_root/build.xml") ]] || { echo 'missing Depart build.xml in remote source' >&2; exit 61; }
"
}

pids=()
for server in "${prepare_servers[@]}"; do
  prepare_server "$server" &
  pids+=("$!")
done
prepare_client_node "$prepare_client" &
pids+=("$!")

rc=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    rc=1
  fi
done

if [[ "$rc" -eq 0 ]]; then
  pids=()
  check_depart_source_on_server "$prepare_client" &
  pids+=("$!")
  for server in "${prepare_servers[@]}"; do
    check_depart_source_on_server "$server" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done
fi

exit "$rc"
