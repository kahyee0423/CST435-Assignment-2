<#
.SYNOPSIS
    CST435 Assignment 2 - Docker MPI Cluster Helper Script (Person 2)
.EXAMPLE
    .\cluster.ps1 up
    .\cluster.ps1 status
    .\cluster.ps1 ssh
    .\cluster.ps1 test
    .\cluster.ps1 test -Nodes 2
    .\cluster.ps1 down
#>
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidateSet("up", "status", "ssh", "test", "scale-test", "down")]
    [string]$Action,

    [ValidateSet(1, 2, 4)]
    [int]$Nodes = 4
)

$ErrorActionPreference = "Stop"

switch ($Action) {
    "up" {
        Write-Host "`n[1/2] Building shared MPI image once (mpi-master)..." -ForegroundColor Cyan
        docker compose build mpi-master
        Write-Host "`n[2/2] Starting 4-node MPI cluster (waiting for workers to become healthy)..." -ForegroundColor Cyan
        docker compose up -d --force-recreate
        docker ps --filter "name=mpi-"
    }
    "status" {
        Write-Host "`n=== Running MPI Containers ===" -ForegroundColor Cyan
        docker ps --filter "name=mpi-" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

        Write-Host "`n=== Docker Bridge Network (mpi-net) ===" -ForegroundColor Cyan
        docker network inspect cst435-assignment-2_mpi-net --format "{{range .Containers}}{{.Name}}: {{.IPv4Address}}`n{{end}}"

        Write-Host "=== Container Resource Allocation (CPU & Memory Limits) ===" -ForegroundColor Cyan
        docker stats --no-stream --format "table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.MemPerc}}" mpi-master mpi-worker1 mpi-worker2 mpi-worker3
    }
    "ssh" {
        Write-Host "`n=== Verifying Passwordless SSH & Worker Environment ===" -ForegroundColor Cyan
        foreach ($worker in @("mpi-worker1", "mpi-worker2", "mpi-worker3")) {
            Write-Host "Checking $worker..." -ForegroundColor Yellow
            docker exec mpi-master ssh $worker "hostname; which python3; env | grep NLTK_DATA"
        }
    }
    "test" {
        $hostfile = "/workspace/hostfiles/hosts_$Nodes"
        Write-Host "`n=== Running MPI Cluster Diagnostic ($Nodes container(s)) ===" -ForegroundColor Cyan
        docker exec mpi-master mpirun --hostfile $hostfile -np $Nodes python3 /workspace/mpi_test.py
    }
    "scale-test" {
        foreach ($n in @(1, 2, 4)) {
            $hostfile = "/workspace/hostfiles/hosts_$n"
            Write-Host "`n=== Scaling Test: $n container(s) ===" -ForegroundColor Cyan
            docker exec mpi-master mpirun --hostfile $hostfile -np $n python3 /workspace/mpi_test.py
        }
    }
    "down" {
        Write-Host "`nStopping and removing MPI cluster..." -ForegroundColor Cyan
        docker compose down
    }
}
