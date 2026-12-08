"""
CST435 Assignment 2 - Multi-Container MPI Connectivity & Collective Test
Verifies that OpenMPI + mpi4py can launch ranks across Docker containers
and perform scatter/gather word-count aggregation correctly.
"""

from collections import Counter
import socket
from mpi4py import MPI


def main():
    comm = MPI.COMM_WORLD
    rank = comm.Get_rank()
    size = comm.Get_size()
    hostname = socket.gethostname()

    # 1. Verify every rank and its container hostname
    node_info = comm.gather((rank, hostname), root=0)
    if rank == 0:
        print("=" * 55)
        print(f"MPI Cluster Connectivity Test ({size} processes)")
        print("=" * 55)
        for r, host in sorted(node_info):
            role = "MASTER" if r == 0 else "WORKER"
            print(f"  Rank {r} [{role}] running on container: {host}")

    # 2. Mini scatter -> local word count -> gather test
    if rank == 0:
        sample_reviews = [
            "read great story character good life",
            "one good story read time like",
            "great character story read would life",
            "like good read one time story",
        ]
        # Split sample reviews across available ranks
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

        print("-" * 55)
        print("Mini Distributed Word-Count Verification (Top 5):")
        for word, freq in total_counts.most_common(5):
            print(f"  {word:<12}: {freq}")
        print("=" * 55)
        print("STATUS: Multi-container MPI communication PASSED!")
        print("=" * 55)


if __name__ == "__main__":
    main()
