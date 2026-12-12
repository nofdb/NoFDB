#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: install_internal_ssh_key.sh [--config <path>]

Install the CloudLab internal SSH key used by NoF target control.
The key is generated on the NoF control node and authorized on all nodes in
the active evaluation config. It is used only for private 192.168.1.x traffic.
USAGE
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_PATH="$SCRIPT_DIR/config.cloudlab"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      CONFIG_PATH="$2"
      shift 2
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

# shellcheck source=config.cloudlab
source "$CONFIG_PATH"

NOFDB_EVAL_NOF_CONTROL_HOST="${NOFDB_EVAL_NOF_CONTROL_HOST:-${NOFDB_EVAL_CLIENT:-${NOFDB_EVAL_NODES[0]}}}"
NOFDB_SMOKE_INTERNAL_KEY="${NOFDB_SMOKE_INTERNAL_KEY:-/users/${NOFDB_EVAL_USER}/.ssh/nofdb_internal_ed25519}"

if declare -p NOFDB_EVAL_INTERNAL_SSH_NODES >/dev/null 2>&1; then
  internal_ssh_nodes=("${NOFDB_EVAL_INTERNAL_SSH_NODES[@]}")
elif [[ -n "${NOFDB_EVAL_CLIENT:-}" ]] &&
     declare -p NOFDB_EVAL_SERVERS >/dev/null 2>&1; then
  internal_ssh_nodes=("$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")
else
  internal_ssh_nodes=("${NOFDB_EVAL_NODES[@]}")
fi

if declare -p NOFDB_EVAL_INTERNAL_SSH_NODE_INTERNAL_IPS >/dev/null 2>&1; then
  internal_ssh_node_internal_ips=("${NOFDB_EVAL_INTERNAL_SSH_NODE_INTERNAL_IPS[@]}")
elif [[ -n "${NOFDB_EVAL_CLIENT_IP:-}" ]] &&
     declare -p NOFDB_EVAL_SERVER_IPS >/dev/null 2>&1; then
  internal_ssh_node_internal_ips=("$NOFDB_EVAL_CLIENT_IP" "${NOFDB_EVAL_SERVER_IPS[@]}")
else
  internal_ssh_node_internal_ips=("${NOFDB_EVAL_NODE_INTERNAL_IPS[@]}")
fi

if declare -p NOFDB_EVAL_INTERNAL_SSH_NODE_PUBLIC_IPS >/dev/null 2>&1; then
  internal_ssh_node_public_ips=("${NOFDB_EVAL_INTERNAL_SSH_NODE_PUBLIC_IPS[@]}")
elif declare -p NOFDB_EVAL_NODES >/dev/null 2>&1 &&
     declare -p NOFDB_EVAL_NODE_PUBLIC_IPS >/dev/null 2>&1; then
  internal_ssh_node_public_ips=()
  for active_node in "${internal_ssh_nodes[@]}"; do
    for ((i = 0; i < ${#NOFDB_EVAL_NODES[@]}; i++)); do
      if [[ "${NOFDB_EVAL_NODES[$i]}" == "$active_node" ]]; then
        [[ -n "${NOFDB_EVAL_NODE_PUBLIC_IPS[$i]:-}" ]] &&
          internal_ssh_node_public_ips+=("${NOFDB_EVAL_NODE_PUBLIC_IPS[$i]}")
        break
      fi
    done
  done
else
  internal_ssh_node_public_ips=()
fi

ssh_opts=(
  -o BatchMode=yes
  -o ConnectTimeout="${NOFDB_EVAL_SSH_CONNECT_TIMEOUT_SECONDS:-10}"
  -o ServerAliveInterval="${NOFDB_EVAL_SSH_SERVER_ALIVE_INTERVAL_SECONDS:-30}"
  -o ServerAliveCountMax="${NOFDB_EVAL_SSH_SERVER_ALIVE_COUNT_MAX:-6}"
  -o UserKnownHostsFile=/dev/null
  -o StrictHostKeyChecking=no
  -o LogLevel=ERROR
)

q() {
  printf '%q' "$1"
}

remote_bash() {
  local host="$1"
  shift
  local command="$*"
  ssh "${ssh_opts[@]}" "${NOFDB_EVAL_USER}@${host}" "bash -c $(q "$command")"
}

echo "[internal-ssh] control=$NOFDB_EVAL_NOF_CONTROL_HOST key=$NOFDB_SMOKE_INTERNAL_KEY"
echo "[internal-ssh] active nodes=${internal_ssh_nodes[*]}"

remote_bash "$NOFDB_EVAL_NOF_CONTROL_HOST" "
set -euo pipefail
key=$(q "$NOFDB_SMOKE_INTERNAL_KEY")
mkdir -p \"\$(dirname \"\$key\")\"
chmod 700 \"\$(dirname \"\$key\")\"
if [[ ! -f \"\$key\" ]]; then
  ssh-keygen -q -t ed25519 -N '' -f \"\$key\"
fi
chmod 600 \"\$key\"
chmod 644 \"\$key.pub\"
"

public_key="$(remote_bash "$NOFDB_EVAL_NOF_CONTROL_HOST" "cat $(q "$NOFDB_SMOKE_INTERNAL_KEY.pub")")"
[[ -n "$public_key" ]] || { echo "[internal-ssh] empty public key" >&2; exit 3; }

for host in "${internal_ssh_nodes[@]}"; do
  echo "[internal-ssh] authorize $host"
  remote_bash "$host" "
set -euo pipefail
public_key=$(q "$public_key")
mkdir -p ~/.ssh
chmod 700 ~/.ssh
touch ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
grep -qxF \"\$public_key\" ~/.ssh/authorized_keys || printf '%s\n' \"\$public_key\" >> ~/.ssh/authorized_keys
"
done

ssh_config_hosts=()
for host in "${internal_ssh_nodes[@]}"; do
  [[ -n "$host" ]] && ssh_config_hosts+=("$host")
done
for ip in "${internal_ssh_node_internal_ips[@]}"; do
  [[ -n "$ip" ]] && ssh_config_hosts+=("$ip")
done
for ip in "${internal_ssh_node_public_ips[@]}"; do
  [[ -n "$ip" ]] && ssh_config_hosts+=("$ip")
done

ssh_config_host_line="${ssh_config_hosts[*]}"
remote_bash "$NOFDB_EVAL_NOF_CONTROL_HOST" "
set -euo pipefail
key=$(q "$NOFDB_SMOKE_INTERNAL_KEY")
hosts=$(q "$ssh_config_host_line")
config=\"\$HOME/.ssh/config\"
start='# BEGIN NOFDB_EVAL_INTERNAL_SSH'
end='# END NOFDB_EVAL_INTERNAL_SSH'
mkdir -p \"\$(dirname \"\$config\")\"
touch \"\$config\"
chmod 600 \"\$config\"
tmp=\"\$(mktemp)\"
awk -v start=\"\$start\" -v end=\"\$end\" '
  \$0 == start { skip = 1; next }
  \$0 == end { skip = 0; next }
  !skip { print }
' \"\$config\" > \"\$tmp\"
{
  printf '%s\n' \"\$start\"
  printf 'Host %s\n' \"\$hosts\"
  printf '  User %s\n' $(q "$NOFDB_EVAL_USER")
  printf '  IdentityFile %s\n' \"\$key\"
  printf '  IdentitiesOnly yes\n'
  printf '  BatchMode yes\n'
  printf '  ConnectTimeout %s\n' $(q "${NOFDB_EVAL_SSH_CONNECT_TIMEOUT_SECONDS:-10}")
  printf '  ServerAliveInterval %s\n' $(q "${NOFDB_EVAL_SSH_SERVER_ALIVE_INTERVAL_SECONDS:-30}")
  printf '  ServerAliveCountMax %s\n' $(q "${NOFDB_EVAL_SSH_SERVER_ALIVE_COUNT_MAX:-6}")
  printf '  UserKnownHostsFile /dev/null\n'
  printf '  StrictHostKeyChecking no\n'
  printf '  LogLevel ERROR\n'
  printf '%s\n' \"\$end\"
} >> \"\$tmp\"
mv \"\$tmp\" \"\$config\"
chmod 600 \"\$config\"
"

known_hosts_commands="set -euo pipefail
mkdir -p ~/.ssh
touch ~/.ssh/known_hosts
chmod 600 ~/.ssh/known_hosts
"
for ip in "${internal_ssh_node_internal_ips[@]}"; do
  known_hosts_commands+="
ssh-keygen -R $(q "$ip") -f ~/.ssh/known_hosts >/dev/null 2>&1 || true
ssh-keyscan -T 5 $(q "$ip") >> ~/.ssh/known_hosts 2>/dev/null
"
done
known_hosts_commands+="
sort -u ~/.ssh/known_hosts -o ~/.ssh/known_hosts
"
remote_bash "$NOFDB_EVAL_NOF_CONTROL_HOST" "$known_hosts_commands"

test_commands="set -euo pipefail
key=$(q "$NOFDB_SMOKE_INTERNAL_KEY")
"
for ip in "${NOFDB_EVAL_SERVER_IPS[@]}"; do
  test_commands+="
ssh -i \"\$key\" -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 ${NOFDB_EVAL_USER}@$(q "$ip") hostname >/dev/null
echo PASS $(q "$ip")
"
done
remote_bash "$NOFDB_EVAL_NOF_CONTROL_HOST" "$test_commands"

echo "[internal-ssh] done"
