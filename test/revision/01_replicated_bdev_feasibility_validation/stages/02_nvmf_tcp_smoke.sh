#!/usr/bin/env bash

set -euo pipefail

echo "ERROR: NVMe-oF/TCP smoke is deprecated and disabled for revision tests." >&2
echo "ERROR: Use an RDMA-only NVMe-oF stage; TCP is not accepted as a revision gate." >&2
exit 2
