"""
CST435 Assignment 2 - Multi-Container MPI Diagnostics & Verification Test
Verifies:
  1. Multi-container rank placement, container IP, CPU/memory limits, and shared volume access
  2. Inter-container MPI point-to-point latency (ping-pong RTT via MPI.Wtime)
  3. Master-worker scatter -> local word count -> gather correctness
"""

from collections import Counter
import os
from pathlib import Path
import platform
import socket
import mpi4py
from mpi4py import MPI


def read_cgroup_cpu_limit():
    """Read Docker container CPU quota from cgroup v2 or v1, if available."""
    try:
        # cgroup v2
        cpu_max = Path("/sys/fs/cgroup/cpu.max")
        if cpu_max.exists():
            quota_str, period_str = cpu_max.read_text().strip().split()
            if quota_str != "max":
                return f"{int(quota_str) / int(period_str):.1f} vCPU"
        # cgroup v1 fallback
        quota_p = Path("/sys/fs/cgroup/cpu/cpu.cfs_quota_us")
        period_p = Path("/sys/fs/cgroup/cpu/cpu.cfs_period_us")
        if quota_p.exists() and period_p.exists():
            q = int(quota_p.read_text().strip())
            p = int(period_p.read_text().strip())
            if q > 0 and p > 0:
                return f"{q / p:.1f} vCPU"
    except Exception:
        pass
    return f"{os.cpu_count()} host cores"


def read_cgroup_mem_limit():
    """Read Docker container memory limit from cgroup v2 or v1, if available."""
    try:
        for path in ("/sys/fs/cgroup/memory.max", "/sys/fs/cgroup/memory/memory.limit_in_bytes"):
            p = Path(path)
            if p.exists():
                val = p.read_text().strip()
                if val.isdigit():
                    gb = int(val) / (1024 ** 3)
                    if gb < 1024:  # ignore 'unlimited' sentinel
                        return f"{gb:.1f} GB"
    except Exception:
        pass
    return "unlimited"


def measure_ping_pong_latency(comm, rank, size, iterations=20):
    """Measure average round-trip latency (ms) between Rank 0 and each worker."""
    latencies = {}
    payload = b"x" * 1024  # 1 KB test message

    comm.Barrier()
    for target in range(1, size):
        if rank == 0:
            # Warm-up
            comm.send(payload, dest=target, tag=100)
            comm.recv(source=target, tag=101)

            start = MPI.Wtime()
            for _ in range(iterations):
                comm.send(payload, dest=target, tag=100)
                comm.recv(source=target, tag=101)
            elapsed_ms = ((MPI.Wtime() - start) / iterations) * 1000.0
            latencies[target] = elapsed_ms
        elif rank == target:
            # Warm-up
            msg = comm.recv(source=0, tag=100)
            comm.send(msg, dest=0, tag=101)

            for _ in range(iterations):
                msg = comm.recv(source=0, tag=100)
                comm.send(msg, dest=0, tag=101)
    comm.Barrier()
    return latencies


def main():
    comm = MPI.COMM_WORLD
    rank = comm.Get_rank()
    size = comm.Get_size()
    hostname = socket.gethostname()
    ip_addr = socket.gethostbyname(hostname)
    cpu_limit = read_cgroup_cpu_limit()
    mem_limit = read_cgroup_mem_limit()
    workspace_ok = Path("/workspace/mpi_test.py").exists() and Path("/workspace/hostfile").exists()

    # 1. Gather node diagnostics from every container
    node_info = comm.gather(
        {
            "rank": rank,
            "host": hostname,
            "ip": ip_addr,
            "cpu": cpu_limit,
            "mem": mem_limit,
            "workspace_ok": workspace_ok,
        },
        root=0,
    )

    # 2. Measure inter-container MPI round-trip latency (1 KB ping-pong)
    latencies = measure_ping_pong_latency(comm, rank, size, iterations=20)

    if rank == 0:
        mpi_ver = ".".join(map(str, MPI.Get_version()))
        print("=" * 72)
        print(f"CST435 MPI Cluster Diagnostics ({size} process(es))")
        print(f"Python {platform.python_version()} | mpi4py {mpi4py.__version__} | MPI Standard {mpi_ver}")
        print("=" * 72)
        print(f"{'Rank':<6}{'Role':<8}{'Container':<14}{'IP Address':<16}{'CPU':<10}{'RAM':<9}{'Volume':<8}{'RTT (ms)'}")
        print("-" * 72)
        for info in sorted(node_info, key=lambda x: x["rank"]):
            r = info["rank"]
            role = "MASTER" if r == 0 else "WORKER"
            vol = "OK" if info["workspace_ok"] else "MISSING"
            rtt = "-" if r == 0 else f"{latencies[r]:.3f}"
            print(
                f"{r:<6}{role:<8}{info['host']:<14}{info['ip']:<16}"
                f"{info['cpu']:<10}{info['mem']:<9}{vol:<8}{rtt}"
            )

    # 3. Mini scatter -> local word count -> gather verification
    if rank == 0:
        sample_reviews = [
            "read great story character good life",
            "one good story read time like",
            "great character story read would life",
            "like good read one time story",
        ]
        chunks = [sample_reviews[i::size] for i in range(size)]
    else:
        chunks = None

    local_chunk = comm.scatter(chunks, root=0)

    local_counts = Counter()
    for review in local_chunk:
        local_counts.update(review.split())

    gathered_counts = comm.gather(local_counts, root=0)

    if rank == 0:
        total_counts = Counter()
        for c in gathered_counts:
            total_counts.update(c)

        expected = {"read": 4, "story": 4, "good": 3}
        passed = all(total_counts.get(k) == v for k, v in expected.items()) and all(
            i["workspace_ok"] for i in node_info
        )

        print("-" * 72)
        print("Mini Distributed Word-Count Verification (Top 5):")
        for word, freq in total_counts.most_common(5):
            print(f"  {word:<12}: {freq}")
        print("=" * 72)
        status = "PASSED" if passed else "FAILED"
        print(f"STATUS: Multi-container MPI cluster verification {status}!")
        print("=" * 72)


if __name__ == "__main__":
    main()
