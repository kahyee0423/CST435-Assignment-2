## Problem statements

Sequential text processing of millions of Amazon book reviews on a single node is computationally slow and does not scale efficiently with growing dataset sizes. As data volume increases, a single-process execution becomes a bottleneck in both runtime and resource utilization.

This project investigates:

- How can we accelerate large-scale word frequency analysis by distributing the workload across multiple Docker containers using Python MPI (mpi4py)
- How does multi-container execution compare against single-container execution in terms of runtime, speedup, and efficiency?

## Project goals

- Containerized Cluster Deployment: Set up a multi-container environment using Docker and Docker Compose configured for MPI communication.

- Data Parallelism with MPI: Implement a distributed word frequency counter using Python mpi4py to split the workload across multiple container nodes.

- Correctness Verification: Ensure the parallel MPI output matches the sequential baseline output exactly across all tested dataset sizes.

- Performance Benchmarking: Evaluate and compare single-container (baseline) vs. multi-container (parallel MPI) execution across small, medium, and large datasets using runtime, speedup, and parallel efficiency metrics.

## Project task distribution

### Person 1 — Dataset & Baseline Implementation

- Source a dataset of Amazon book reviews containing at least 1,000,000+ records.
- Preprocess and split the dataset into three input sizes: small, medium, and large.
- Implement the sequential (non-MPI) Python baseline script for word frequency analysis.

### Person 2 — Docker Infrastructure & MPI Networking

- Build the Dockerfile
- Create docker-compose.yml to launch and network multiple containers (1 master with 3 worker container) with a shared volume for datasets and outputs.
- Configure and verify passwordless SSH / hostfile setup so mpirun can execute tasks across containers seamlessly.

### Person 3 — Parallel MPI Script & Verification

- Implement the parallel word frequency script using Python mpi4py (data parallelism across arbitrary MPI ranks/containers).
- Ensure the script accepts configurable input/output paths via CLI arguments and reports accurate execution time (MPI.Wtime()).
- Verify that the MPI output matches the baseline output 100% across test runs.
- Optimize the MPI code (e.g., efficient tokenization, local collections.Counter aggregation before communication, reduced MPI overhead / chunked I/O).

### Person 4 — Benchmarking & Performance Analysis

- Write a benchmarking/automation script to run performance tests across single-container and multi-container setups for all dataset sizes (small, medium, large).
- Collect and record execution runtimes, then calculate speedup and efficiency

## Sequential execution result

### small_dataset.csv

```
Dataset analysed: small_dataset
Total reviews processed: 100,000
Total word count: 7,254,101
Unique word count: 153,056
Average words per review: 72.54
Word-counting time: 1.7038 seconds
Processing throughput: 58,694.02 reviews/second
```

### medium_dataset.csv

```
Dataset analysed: medium_dataset
Total reviews processed: 500,000
Total word count: 36,260,068
Unique word count: 374,400
Average words per review: 72.52
Word-counting time: 7.1314 seconds
Processing throughput: 70,112.05 reviews/second
```

### large_dataset.csv

```
Dataset analysed: large_dataset
Total reviews processed: 1,000,000
Total word count: 72,511,172
Unique word count: 559,763
Average words per review: 72.51
Word-counting time: 17.6224 seconds
Processing throughput: 56,745.85 reviews/second
```

## MPI script execution command

**MPI script refers to `mpi_wordcout.py`**

### Step 1: Transfer files from window machine

**Run in window Power shell**

```
scp -i .\vm-master_key.pem .\mpi_wordcount.py azureuser@85.211.176.10:/tmp/

scp -i .\vm-master_key.pem -r .\processed_datasets azureuser@85.211.176.10:/tmp/
```

### Step 2: To connect Azure VM

```
cd C:\Users\ASUS\Documents\usm\Y4S1\CST435-Assignment-2
ssh -i .\vm-master_key.pem azureuser@85.211.176.10
```

To verify cluster status:

```
cd /srv/cst435

./swarm_setup.sh status      #confirm 4 container running

./swarm_setup.sh test 4      #check mpi connectivity

./swarm_setup.sh scale-test  #check scaling
```

### Step 3: Copy files into the azure project directory

**Run in ssh and make sure terminal shows `azureuser@vm-master:`**

```
sudo cp /tmp/mpi_wordcount.py /srv/cst435/

sudo cp -r /tmp/processed_datasets /srv/cst435/

sudo mkdir -p /srv/cst435/output

ls /srv/cst435/ # To verify all files you needed are copied
```

### Step 4: Run MPI script across VMs

1. Prepare MPI environment

```
MASTER_CID=$(docker ps --filter "name=cst435_mpi-master" -q | head -n 1)


MCA="--mca btl_tcp_if_include 10.10.0.0/24 --mca oob_tcp_if_include 10.10.0.0/24"
```

2. To run mpi processes

```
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

3. Download output CSV files to project directory

```
New-Item -ItemType Directory -Force -Path .\output

scp -i .\vm-master_key.pem azureuser@85.211.176.10:/srv/cst435/output/*.csv .\output\
```

## MPI result verification

### 1. Across ranks for all datasets (np1 vs np2 vs np4)

![alt text](image.png)

```
foreach ($ds in 'small','medium','large') {
  $h1 = (Get-FileHash ".\output\${ds}_np1.csv").Hash
  $h2 = (Get-FileHash ".\output\${ds}_np2.csv").Hash
  $h4 = (Get-FileHash ".\output\${ds}_np4.csv").Hash
  "$ds : np1==np2=$($h1 -eq $h2)  np1==np4=$($h1 -eq $h4)"
}
```

Expected outcome:

```
small : np1==np2=True  np1==np4=True
medium : np1==np2=True  np1==np4=True
large : np1==np2=True  np1==np4=True
```

### 2. Across mpi output with baseline

```
foreach ($ds in 'small','medium','large') {
  $baseline = Get-Content ".\processed_datasets\${ds}_dataset_top10_words.csv"
  $mpi      = Get-Content ".\output\${ds}_np4.csv" | Select-Object -First 11
  $diff     = Compare-Object $baseline $mpi
  if ($diff) { "$ds : TOP10 MISMATCH"; $diff } else { "$ds : TOP10 MATCH" }
}
```

Expected outcome:

```
small : TOP10 MATCH
medium : TOP10 MATCH
large : TOP10 MATCH
```
## Benchmarking script execution command
## Step 1: Transfer the benchmarking script to Azure VM 
scp -i .\vm-master_key.pem .\benchmark.sh azureuser@85.211.176.10:/srv/cst435/ 

## Step 2: Connect to Azure VM 
ssh -i .\vm-master_key.pem azureuser@85.211.176.10 

## Step 3: Prepare the benchmarking script 
cd /srv/cst435 
sed -i 's/\r$//' benchmark.sh 
chmod +x benchmark.sh 

## Step 4: Verify cluster status 
./swarm_setup.sh status 
./swarm_setup.sh test 4 

## Step 5: Run performance benchmarking 
./benchmark.sh

## Step 6: Download output txt and csv files to project directory
exit

## csv files
New-Item -ItemType Directory -Force -Path .\output
scp -i .\vm-master_key.pem azureuser@85.211.176.10:/srv/cst435/output/benchmark_* .\output\

## txt file
scp -i .\vm-master_key.pem azureuser@85.211.176.10:/srv/cst435/benchmark_performance.txt .\output\