#!/bin/bash

set -euo pipefail

cd /srv/cst435

# Benchmark configuration
DATASETS=(small medium large)
PROCESSES=(1 2 4)
REPETITIONS=3

# Save terminal output into a text file
PERFORMANCE_FILE="/srv/cst435/benchmark_performance.txt"

exec > >(tee "$PERFORMANCE_FILE") 2>&1

# Get MPI master container ID
MASTER_CID=$(docker ps \
    --filter "name=cst435_mpi-master" -q | head -n 1)

if [[ -z "$MASTER_CID" ]]; then
    echo "Error: MPI master container is not running."
    exit 1
fi

# MPI network configuration
MCA=(
    --mca btl_tcp_if_include 10.10.0.0/24
)

# Function to execute MPI word count
run_mpi() {
    local dataset=$1
    local processes=$2
    local run=$3

    docker exec "$MASTER_CID" mpirun "${MCA[@]}" \
        --hostfile "/workspace/hostfiles/hosts_${processes}" \
        -np "$processes" \
        python3 /workspace/mpi_wordcount.py \
        --input "/workspace/processed_datasets/${dataset}_dataset.csv" \
        --output "/workspace/output/benchmark_${dataset}_np${processes}_run${run}.csv"
}

echo "======================================"
echo "CST435 MPI Performance Benchmark"
echo "======================================"
echo "Repetitions: $REPETITIONS"

# Run performance benchmarks
for DATASET in "${DATASETS[@]}"; do

    for ((RUN=1; RUN<=REPETITIONS; RUN++)); do

        for N in "${PROCESSES[@]}"; do

            echo "======================================"
            echo "Dataset: $DATASET"
            echo "Containers: $N"
            echo "Run: $RUN/$REPETITIONS"
            echo "======================================"

            run_mpi "$DATASET" "$N" "$RUN"

        done
    done
done

echo "======================================"
echo "Benchmark completed successfully"
echo "======================================"