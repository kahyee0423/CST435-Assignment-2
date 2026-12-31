# CST435 Assignment 2 — Parallel Amazon Book Reviews Word Frequency Analysis

A distributed data-parallel word frequency analysis system built with **Python MPI (`mpi4py`)**, **OpenMPI**, **Docker**, and **Docker Swarm** deployed across **4 Microsoft Azure Ubuntu 24.04 LTS VMs** (`Malaysia West`).

---

## Problem Statement

Sequential text processing of millions of Amazon book reviews on a single node is computationally slow and does not scale efficiently with growing dataset sizes. As data volume increases, a single-process execution becomes a bottleneck in both runtime and resource utilization.

This project investigates:

- How can we accelerate large-scale word frequency analysis by distributing the workload across multiple Docker containers using Python MPI (`mpi4py`)?
- How does multi-container / multi-VM execution compare against single-container execution in terms of runtime, speedup, and efficiency?

## Project Goals

- **Containerized Cluster Deployment:** Set up a reproducible multi-node OpenMPI environment using Docker, Docker Compose (local development), and **Docker Swarm on Microsoft Azure** (4-VM public cloud cluster).
- **Data Parallelism with MPI:** Implement a distributed word frequency counter using Python `mpi4py` to split the workload across multiple container nodes.
- **Correctness Verification:** Ensure the parallel MPI output matches the sequential baseline output exactly across all tested dataset sizes.
- **Performance Benchmarking:** Evaluate and compare single-container (`-np 1`) vs. multi-container (`-np 2`, `-np 4`) execution across small, medium, and large datasets using runtime, speedup, and parallel efficiency metrics.

---

## Repository Structure

```text
CST435-Assignment-2/
├── Dockerfile                 # Unified Python 3.11 + OpenMPI + mpi4py + SSH + NLTK image
├── requirements.txt           # Python dependencies (mpi4py, pandas, nltk, numpy, matplotlib)
├── docker-compose.yml         # Local 4-container Docker Compose cluster (dev/testing)
├── docker-stack.yml           # 4-VM Azure Docker Swarm stack (mpi-overlay 10.10.0.0/24, dnsrr)
├── cluster.ps1                # Windows PowerShell helper for local Docker Compose cluster
├── swarm_setup.sh             # Azure Manager VM setup, NFS, deploy, status & MPI test helper
├── setup_workers.sh           # Automated Azure Worker VM provisioning (Docker, NFS, Swarm join)
├── hostfile & hostfiles/      # OpenMPI hostfiles for 1, 2, and 4 containers (hosts_1/2/4)
├── mpi_test.py                # Multi-node MPI diagnostics (IPs, vCPU/RAM, RTT latency, scatter/gather)
├── book_review_python.ipynb   # Dataset cleaning, splitting (100k/500k/1M) & sequential baseline
├── mpi_wordcount.py           # Parallel MPI word frequency analysis script
├── benchmark.sh               # Automated multi-VM benchmarking script
└── output/                    # Benchmark and verification outputs
```

---

## Cluster Setup (Docker & Azure Docker Swarm)

### Option A: Local Development Cluster (Windows PowerShell + Docker Compose)
```powershell
# 1. Build the shared image once and start all 4 containers (waits until SSH healthchecks pass)
.\cluster.ps1 up

# 2. Check container health, bridge IPs, and 1.0 vCPU / 2 GiB RAM limits
.\cluster.ps1 status

# 3. Verify passwordless SSH and run 1 -> 2 -> 4 container MPI diagnostics
.\cluster.ps1 ssh
.\cluster.ps1 test
.\cluster.ps1 scale-test

# 4. Stop and remove containers when finished
.\cluster.ps1 down
```

### Option B: Public Cloud 4-VM Cluster (Microsoft Azure + Docker Swarm)
Deployed across 4 Ubuntu 24.04 LTS VMs in Azure `Malaysia West` (`vnet/snet-malaysiawest-1`): `vm-master` (`Standard_B2als_v2`, `172.16.0.4`) and `vm-worker1`–`vm-worker3` (`Standard_DS1_v2`, `172.16.0.5`–`7`).

```bash
# On vm-master (one-time provisioning):
./swarm_setup.sh init-manager 172.16.0.4     # Initialize Swarm & mpi-overlay (10.10.0.0/24)
./swarm_setup.sh setup-nfs-server            # Export shared /srv/cst435 via NFSv4
./swarm_setup.sh build-image                 # Build cst435-mpi-node:latest once
docker save cst435-mpi-node:latest -o /srv/cst435/cst435-mpi-node.tar

# Provision all 3 workers (Docker, NFS mount, image load, swarm join):
./setup_workers.sh

# Label workers, deploy stack cst435 (1 container pinned per VM), and verify:
docker node update --label-add worker=1 vm-worker1
docker node update --label-add worker=2 vm-worker2
docker node update --label-add worker=3 vm-worker3
./swarm_setup.sh deploy
./swarm_setup.sh status
./swarm_setup.sh scale-test
```

---

## Sequential Execution Results

### `small_dataset.csv`
```text
Dataset analysed: small_dataset
Total reviews processed: 100,000
Total word count: 7,254,101
Unique word count: 153,056
Average words per review: 72.54
Word-counting time: 1.7038 seconds
Processing throughput: 58,694.02 reviews/second
```

### `medium_dataset.csv`
```text
Dataset analysed: medium_dataset
Total reviews processed: 500,000
Total word count: 36,260,068
Unique word count: 374,400
Average words per review: 72.52
Word-counting time: 7.1314 seconds
Processing throughput: 70,112.05 reviews/second
```

### `large_dataset.csv`
```text
Dataset analysed: large_dataset
Total reviews processed: 1,000,000
Total word count: 72,511,172
Unique word count: 559,763
Average words per review: 72.51
Word-counting time: 17.6224 seconds
Processing throughput: 56,745.85 reviews/second
```

---

## MPI Script Execution Commands

**MPI script:** `mpi_wordcount.py`

### Step 1: Transfer files from Windows machine
**Run in Windows PowerShell:**
```powershell
scp -i .\vm-master_key.pem .\mpi_wordcount.py azureuser@<VM_MASTER_PUBLIC_IP>:/tmp/
scp -i .\vm-master_key.pem -r .\processed_datasets azureuser@<VM_MASTER_PUBLIC_IP>:/tmp/
```

### Step 2: Connect to Azure VM (`vm-master`)
```powershell
cd <path-to-repo>\CST435-Assignment-2
ssh -i .\vm-master_key.pem azureuser@<VM_MASTER_PUBLIC_IP>
```

To verify cluster status:
```bash
cd /srv/cst435
./swarm_setup.sh status      # Confirm 4 VMs & 4 containers running
./swarm_setup.sh test 4      # Check multi-VM MPI connectivity
./swarm_setup.sh scale-test  # Check 1 -> 2 -> 4 VM scaling
```

### Step 3: Copy files into the shared Azure project directory
**Run inside SSH (`azureuser@vm-master:`):**
```bash
sudo cp /tmp/mpi_wordcount.py /srv/cst435/
sudo cp -r /tmp/processed_datasets /srv/cst435/
sudo mkdir -p /srv/cst435/output
ls /srv/cst435/  # Verify all required files are copied
```

### Step 4: Run MPI script across VMs

1. Prepare MPI environment:
```bash
MASTER_CID=$(docker ps --filter "name=cst435_mpi-master" -q | head -n 1)
MCA="--mca btl_tcp_if_include 10.10.0.0/24 --mca oob_tcp_if_include 10.10.0.0/24"
```

2. Run MPI processes across 1, 2, and 4 VMs for all datasets:
```bash
for DATASET in small medium large; do
    for N in 1 2 4; do
        echo "======================================"
        echo "Dataset: ${DATASET}, MPI Processes: ${N}"
        echo "======================================"

        docker exec $MASTER_CID mpirun $MCA \
            --hostfile /workspace/hostfiles/hosts_${N} \
            -np ${N} \
            python3 /workspace/mpi_wordcount.py \
            --input /workspace/processed_datasets/${DATASET}_dataset.csv \
            --output /workspace/output/${DATASET}_np${N}.csv
    done
done
```

3. Download output CSV files to local project directory (**Windows PowerShell**):
```powershell
New-Item -ItemType Directory -Force -Path .\output
scp -i .\vm-master_key.pem azureuser@<VM_MASTER_PUBLIC_IP>:/srv/cst435/output/*.csv .\output\
```

---

## MPI Result Verification

### 1. Across ranks for all datasets (`np1` vs `np2` vs `np4`)

![MPI Output Hash Verification](image.png)

```powershell
foreach ($ds in 'small','medium','large') {
  $h1 = (Get-FileHash ".\output\${ds}_np1.csv").Hash
  $h2 = (Get-FileHash ".\output\${ds}_np2.csv").Hash
  $h4 = (Get-FileHash ".\output\${ds}_np4.csv").Hash
  "$ds : np1==np2=$($h1 -eq $h2)  np1==np4=$($h1 -eq $h4)"
}
```

Expected outcome:
```text
small : np1==np2=True  np1==np4=True
medium : np1==np2=True  np1==np4=True
large : np1==np2=True  np1==np4=True
```

### 2. Across MPI output vs. sequential baseline
```powershell
foreach ($ds in 'small','medium','large') {
  $baseline = Get-Content ".\processed_datasets\${ds}_dataset_top10_words.csv"
  $mpi      = Get-Content ".\output\${ds}_np4.csv" | Select-Object -First 11
  $diff     = Compare-Object $baseline $mpi
  if ($diff) { "$ds : TOP10 MISMATCH"; $diff } else { "$ds : TOP10 MATCH" }
}
```

Expected outcome:
```text
small : TOP10 MATCH
medium : TOP10 MATCH
large : TOP10 MATCH
```

---

## Benchmarking Script Execution Commands

### Step 1: Transfer the benchmarking script to Azure VM
```powershell
scp -i .\vm-master_key.pem .\benchmark.sh azureuser@<VM_MASTER_PUBLIC_IP>:/srv/cst435/
```

### Step 2: Connect to Azure VM
```powershell
ssh -i .\vm-master_key.pem azureuser@<VM_MASTER_PUBLIC_IP>
```

### Step 3: Prepare the benchmarking script
```bash
cd /srv/cst435
sed -i 's/\r$//' benchmark.sh
chmod +x benchmark.sh
```

### Step 4: Verify cluster status
```bash
./swarm_setup.sh status
./swarm_setup.sh test 4
```

### Step 5: Run performance benchmarking and exit SSH
```bash
./benchmark.sh
exit
```

### Step 6: Download output `.txt` and `.csv` files to local project directory (Windows PowerShell)
```powershell
New-Item -ItemType Directory -Force -Path .\output
scp -i .\vm-master_key.pem azureuser@<VM_MASTER_PUBLIC_IP>:/srv/cst435/output/benchmark_* .\output\
scp -i .\vm-master_key.pem azureuser@<VM_MASTER_PUBLIC_IP>:/srv/cst435/benchmark_performance.txt .\output\
```
