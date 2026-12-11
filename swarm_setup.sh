#!/usr/bin/env bash
# CST435 Assignment 2 - Multi-VM Docker Swarm Helper Script (Ubuntu Linux / Azure / GCP)
# Usage:
#   chmod +x swarm_setup.sh
#   ./swarm_setup.sh install-docker
#   ./swarm_setup.sh init-manager <MANAGER_PRIVATE_IP>
#   ./swarm_setup.sh setup-nfs-server
#   ./swarm_setup.sh setup-nfs-client <MANAGER_PRIVATE_IP>
#   ./swarm_setup.sh build-image
#   ./swarm_setup.sh deploy
#   ./swarm_setup.sh status
#   ./swarm_setup.sh test [1|2|4]
#   ./swarm_setup.sh scale-test
#   ./swarm_setup.sh remove

set -euo pipefail

STACK_NAME="cst435"
IMAGE_NAME="${MPI_IMAGE:-cst435-mpi-node:latest}"
WORKSPACE_DIR="${WORKSPACE_DIR:-/srv/cst435}"
OVERLAY_NET="mpi-overlay"
OVERLAY_SUBNET="10.10.0.0/24"
MCA_FLAGS="--mca btl_tcp_if_include ${OVERLAY_SUBNET} --mca oob_tcp_if_include ${OVERLAY_SUBNET}"

get_master_cid() {
  docker ps --filter "name=${STACK_NAME}_mpi-master" -q | head -n 1
}

case "${1:-help}" in
  install-docker)
    echo "[*] Installing Docker Engine on Ubuntu..."
    sudo apt-get update
    sudo apt-get install -y ca-certificates curl gnupg
    curl -fsSL https://get.docker.com | sudo sh
    sudo usermod -aG docker "$USER"
    echo "[OK] Docker installed. Log out and SSH back in (or run: newgrp docker)."
    ;;

  init-manager)
    MANAGER_IP="${2:?Usage: $0 init-manager <MANAGER_PRIVATE_IP>}"
    echo "[*] Initializing Docker Swarm on ${MANAGER_IP}..."
    docker swarm init --advertise-addr "${MANAGER_IP}" || true
    echo "[*] Creating attachable overlay network '${OVERLAY_NET}' (${OVERLAY_SUBNET})..."
    docker network inspect "${OVERLAY_NET}" >/dev/null 2>&1 || \
      docker network create --driver overlay --attachable --subnet "${OVERLAY_SUBNET}" "${OVERLAY_NET}"
    echo ""
    echo "=== Run this command on each Worker VM (vm-worker1, vm-worker2, vm-worker3) ==="
    docker swarm join-token worker -q | xargs -I {} echo "docker swarm join --token {} ${MANAGER_IP}:2377"
    ;;

  setup-nfs-server)
    echo "[*] Configuring NFS server exporting ${WORKSPACE_DIR}..."
    sudo apt-get update && sudo apt-get install -y nfs-kernel-server
    sudo mkdir -p "${WORKSPACE_DIR}"
    sudo chown -R "$USER:$USER" "${WORKSPACE_DIR}"
    if ! grep -q "^${WORKSPACE_DIR} " /etc/exports; then
      echo "${WORKSPACE_DIR} *(rw,sync,no_subtree_check,no_root_squash)" | sudo tee -a /etc/exports
    fi
    sudo exportfs -ra
    sudo systemctl enable --now nfs-kernel-server
    echo "[OK] NFS server ready at ${WORKSPACE_DIR}."
    ;;

  setup-nfs-client)
    MANAGER_IP="${2:?Usage: $0 setup-nfs-client <MANAGER_PRIVATE_IP>}"
    echo "[*] Mounting NFS share ${MANAGER_IP}:${WORKSPACE_DIR} -> ${WORKSPACE_DIR}..."
    sudo apt-get update && sudo apt-get install -y nfs-common
    sudo mkdir -p "${WORKSPACE_DIR}"
    sudo mount -t nfs "${MANAGER_IP}:${WORKSPACE_DIR}" "${WORKSPACE_DIR}"
    echo "[OK] Mounted ${WORKSPACE_DIR}. Contents:"
    ls -la "${WORKSPACE_DIR}"
    ;;

  build-image)
    echo "[*] Building ${IMAGE_NAME} from Dockerfile..."
    docker build -t "${IMAGE_NAME}" .
    echo "[OK] Built ${IMAGE_NAME}. If not using Docker Hub, save & load onto workers:"
    echo "     docker save ${IMAGE_NAME} -o ${WORKSPACE_DIR}/cst435-mpi-node.tar"
    echo "     (Then on each worker VM): docker load -i ${WORKSPACE_DIR}/cst435-mpi-node.tar"
    ;;

  deploy)
    echo "[*] Deploying Docker Swarm stack '${STACK_NAME}'..."
    WORKSPACE_DIR="${WORKSPACE_DIR}" MPI_IMAGE="${IMAGE_NAME}" \
      docker stack deploy -c docker-stack.yml "${STACK_NAME}"
    sleep 3
    docker stack services "${STACK_NAME}"
    docker stack ps "${STACK_NAME}"
    ;;

  status)
    echo "=== Swarm Nodes ==="
    docker node ls
    echo ""
    echo "=== Stack Services ==="
    docker stack services "${STACK_NAME}"
    echo ""
    echo "=== Running Tasks Across VMs ==="
    docker stack ps "${STACK_NAME}" --filter "desired-state=running"
    ;;

  test)
    NODES="${2:-4}"
    CID="$(get_master_cid)"
    if [[ -z "${CID}" ]]; then
      echo "[ERROR] mpi-master container not found on this manager node."
      exit 1
    fi
    echo "=== Running Multi-VM MPI Diagnostic (${NODES} node(s)) ==="
    docker exec "${CID}" mpirun ${MCA_FLAGS} \
      --hostfile "/workspace/hostfiles/hosts_${NODES}" \
      -np "${NODES}" python3 /workspace/mpi_test.py
    ;;

  scale-test)
    for n in 1 2 4; do
      "$0" test "${n}"
      echo ""
    done
    ;;

  remove)
    echo "[*] Removing Docker Swarm stack '${STACK_NAME}'..."
    docker stack rm "${STACK_NAME}"
    ;;

  *)
    echo "Usage: $0 {install-docker|init-manager <IP>|setup-nfs-server|setup-nfs-client <IP>|build-image|deploy|status|test [1|2|4]|scale-test|remove}"
    ;;
esac
