import argparse
import csv
import os
from collections import Counter

from mpi4py import MPI


def parse_args():
    parser = argparse.ArgumentParser(description="Parallel MPI word-frequency counter")
    parser.add_argument(
        "--input",
        required=True,
        help="Path to input CSV file containing a 'review/text' column",
    )
    parser.add_argument(
        "--output",
        required=True,
        help="Path to output CSV file (Word,Frequency)",
    )
    return parser.parse_args()


def compute_byte_chunks(path, num_chunks):
    """Split a file into contiguous byte ranges aligned to line boundaries.

    Returns a list of (start, end) byte offsets for each chunk. Boundaries are
    aligned to newlines so every rank can read its own slice independently
    (chunked I/O) without sending raw file data over MPI.
    """
    file_size = os.path.getsize(path)
    if num_chunks <= 1 or file_size == 0:
        return [(0, file_size) for _ in range(num_chunks)]

    approx_chunk = file_size // num_chunks
    boundaries = [0]

    with open(path, "rb") as f:
        for i in range(1, num_chunks):
            pos = i * approx_chunk
            if pos >= file_size:
                boundaries.append(file_size)
                continue
            f.seek(pos)
            f.readline()  # Advance to the end of the current line
            boundaries.append(min(f.tell(), file_size))

    boundaries.append(file_size)

    # Ensure boundaries are non-decreasing (can happen for tiny files / many ranks)
    for i in range(1, len(boundaries)):
        if boundaries[i] < boundaries[i - 1]:
            boundaries[i] = boundaries[i - 1]

    return [(boundaries[i], boundaries[i + 1]) for i in range(num_chunks)]


def count_range(path, start, end):
    """Count words in the byte range [start, end) of a preprocessed CSV file.

    Tokenization matches the baseline: str(review).split() over preprocessed text.
    """
    local_counts = Counter()
    review_count = 0
    word_count = 0

    if start >= end:
        return local_counts, review_count, word_count

    with open(path, "rb") as f:
        f.seek(start)
        while f.tell() < end:
            raw_line = f.readline()
            if not raw_line:
                break

            # Decode defensively; preprocessed data is expected to be UTF-8/ASCII
            line = raw_line.decode("utf-8-sig", errors="replace").rstrip("\r\n")
            if not line:
                continue

            # Skip the CSV header (present only in the chunk that starts at byte 0)
            if line == "review/text":
                continue

            # The dataset is preprocessed to lowercase letters and spaces by handle simple CSV quoting defensively
            if len(line) >= 2 and line[0] == '"' and line[-1] == '"':
                line = line[1:-1].replace('""', '"')

            line = line.strip()
            if not line:
                continue

            tokens = line.split()
            if not tokens:
                continue

            local_counts.update(tokens)
            review_count += 1
            word_count += len(tokens)

    return local_counts, review_count, word_count


def write_output(path, total_counts):
    """Write full word frequencies as deterministic CSV (Word,Frequency)."""
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)

    # Deterministic ordering for exact-match verification
    ordered = sorted(total_counts.items(), key=lambda item: (-item[1], item[0]))

    with open(path, "w", encoding="utf-8", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["Word", "Frequency"])
        writer.writerows(ordered)


def main():
    args = parse_args()
    comm = MPI.COMM_WORLD
    rank = comm.Get_rank()
    size = comm.Get_size()

    input_path = args.input
    output_path = args.output

    # Rank 0 validates input and computes byte chunks
    error = None
    chunks = None
    if rank == 0:
        if not os.path.isfile(input_path):
            error = f"Input file not found: {input_path}"
            chunks = [(0, 0) for _ in range(size)]
        else:
            chunks = compute_byte_chunks(input_path, size)

    error = comm.bcast(error, root=0)
    chunks = comm.bcast(chunks, root=0)
    if error:
        if rank == 0:
            raise FileNotFoundError(error)
        return

    # Each rank gets its own contiguous byte range (no raw row data sent over MPI)
    start, end = chunks[rank]

    # Synchronize before timing the parallel work
    comm.Barrier()
    t_start = MPI.Wtime()

    local_counts, local_reviews, local_words = count_range(input_path, start, end)

    # Aggregate locally-computed Counters/totals (small MPI payload vs raw text)
    gathered_counts = comm.gather(local_counts, root=0)
    total_reviews = comm.reduce(local_reviews, op=MPI.SUM, root=0)
    total_words = comm.reduce(local_words, op=MPI.SUM, root=0)

    total_counts = None
    if rank == 0:
        total_counts = Counter()
        for partial in gathered_counts:
            total_counts.update(partial)

    comm.Barrier()
    t_end = MPI.Wtime()

    if rank == 0:
        elapsed = t_end - t_start
        unique_words = len(total_counts)
        avg_words = (total_words / total_reviews) if total_reviews else 0.0

        write_output(output_path, total_counts)

        print(f"Dataset analysed:           {os.path.basename(input_path)}")
        print(f"MPI ranks:                  {size}")
        print(f"Total reviews processed:    {total_reviews:,}")
        print(f"Total word count:           {total_words:,}")
        print(f"Unique word count:          {unique_words:,}")
        print(f"Average words per review:   {avg_words:.2f}")
        print(f"Word-counting time:         {elapsed:.4f} seconds")
        print(f"Output saved to:            {output_path}")

        print("\nTop 10 most frequent words:")
        for word, freq in total_counts.most_common(10):
            print(f"  {word:<20} {freq:,}")


if __name__ == "__main__":
    main()
