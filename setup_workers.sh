#!/usr/bin/env bash
# CST435 Assignment 2 - Automated Worker VM Provisioning Script
# Run this on vm-master after init-manager, setup-nfs-server, and docker save.
# Usage:
#   chmod +x setup_workers.sh
#   ./setup_workers.sh [WORKER1_IP WORKER2_IP WORKER3_IP]

set -euo pipefail

MANAGER_IP="${MANAGER_IP:-172.16.0.4}"
SSH_USER="${SSH_USER:-azureuser}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/vm_key.pem}"
WORKSPACE_DIR="${WORKSPACE_DIR:-/srv/cst435}"
IMAGE_TAR="${WORKSPACE_DIR}/cst435-mpi-node.tar"

if [[ $# -gt 0 ]]; then
  WORKERS=("$@")
else
  WORKERS=("172.16.0.5" "172.16.0.6" "172.16.0.7")
fi

if [[ ! -f "${SSH_KEY}" ]]; then
  echo "[ERROR] SSH key not found at ${SSH_KEY}"
  exit 1
fi

if [[ ! -f "${IMAGE_TAR}" ]]; then
  echo "[ERROR] Saved Docker image not found at ${IMAGE_TAR}"
  echo "Run: docker save cst435-mpi-node:latest -o ${IMAGE_TAR}"
  exit 1
fi

TOKEN="$(docker swarm join-token -q worker)"

for IP in "${WORKERS[@]}"; do
  echo " Setting up worker VM: ${IP}"
  ssh -o StrictHostKeyChecking=no -i "${SSH_KEY}" "${SSH_USER}@${IP}" bash -s <<EOF
set -euo pipefail

if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sudo sh
fi
sudo usermod -aG docker ${SSH_USER}

sudo apt-get update -qq
sudo apt-get install -y -qq nfs-common

sudo mkdir -p ${WORKSPACE_DIR}
if ! grep -q "${MANAGER_IP}:${WORKSPACE_DIR}" /etc/fstab; then
  echo "${MANAGER_IP}:${WORKSPACE_DIR} ${WORKSPACE_DIR} nfs defaults,_netdev,nofail 0 0" | sudo tee -a /etc/fstab >/dev/null
fi
if ! mountpoint -q ${WORKSPACE_DIR}; then
  sudo mount -t nfs ${MANAGER_IP}:${WORKSPACE_DIR} ${WORKSPACE_DIR}
fi

sudo docker load -i ${IMAGE_TAR}

SWARM_STATE=\$(sudo docker info --format '{{.Swarm.LocalNodeState}}')
if [[ "\${SWARM_STATE}" != "active" ]]; then
  sudo docker swarm join --token ${TOKEN} ${MANAGER_IP}:2377
else
  echo "[INFO] Worker ${IP} is already active in Swarm."
fi
EOF
  echo "[OK] Worker ${IP} is ready!"
done

echo ""
echo "=== All workers configured! Current Swarm nodes ==="
docker node ls
