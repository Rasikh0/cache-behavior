# Dynamic Instrumentation and Cache Behavior with Intel Pin

Homework 2. We use Intel Pin 4.4 and the course cache simulator to (1) trace how the simulator handles memory accesses and measure its overhead, (2) study how block size, capacity and associativity affect misses, (3) examine the locality of a linked list and a hash map, and (4) reduce misses in matrix multiplication with loop tiling.

## Authors

| Name | UNI | Parts | Time spent |
|---|---|---|---|
| Arthur Roshal | ar4857 | 1–2 | 3–9 pm 10/22/26; 12–1:30 pm and 2:30–4:30 pm 10/23/26 |
| Fara Rasikh | fr2559 | 3–4 | 6–11 pm 10/22/26 |

## Repository contents

| File | Purpose |
|---|---|
| `matrixmultiply.c` | Course test program (Part 2) |
| `matrixmultiply_tiled.c` | Tiled `multMat` (Part 4); `-DT=` sets the tile size, `-DCHECK` verifies the result |
| `mm.c` | Matrix multiply with global arrays; 100×100 for the slowdown measurement (Part 1, 5(d)) and 64×64 for the preliminary runs; `-DN=` sets the size |
| `linkedlist.c`, `hashmap.c` | Course programs (Part 3) |
| `linkedlist_addr.c` | `linkedlist.c` variant that prints each node's address |
| `run_all_course.sh` | Runs the 15 Part 2 configurations → `results_course.csv` |
| `run_tiling_course.sh` | Runs the 12 Part 4 configurations → `tiling_course.csv` |
| `collect_data.sh` | Part 1 5(d) timings and Part 3 simulator runs and summaries → `data/` |
| `plot_part2.py` | Produces Figures 1–3 from `results_course.csv` |
| `results_course.csv`, `tiling_course.csv`, `data/` | Raw results used in the report |
| `run_all.sh`, `results.csv` | Preliminary Part 2 runs using `mm.c` (64×64, `-O1`) before switching to the course program; not used in the results |

## Environment

- CloudLab node, Ubuntu 24.04, x86-64, reached over SSH with key authentication
- Intel Pin 4.4 and the course cache simulator built against it (the Pin 3.28 User Guide [1] was our API reference)
- Course programs compiled with `gcc -O0 -g`. At higher optimization levels gcc may delete the multiplication in `matrixmultiply.c`, because its result is never used.
- ASLR disabled with `setarch -R` for Parts 2 and 3. With ASLR on, run-to-run differences in where the stack and library data landed changed the conflict-miss count of an identical configuration by more than 20%.

## Build and run

Run everything from the cache simulator's directory on the CloudLab node, with `PIN_ROOT` set to the Pin 4.4 directory.

```bash
# Part 2 and Part 4 baseline
gcc -O0 -g matrixmultiply.c -o matmul

# Part 4 tiled versions
for T in 8 16 32; do gcc -O0 -g -DT=$T matrixmultiply_tiled.c -o matmul_tiled_$T; done

# Check that the tiled result matches the untiled product
gcc -O0 -g -DT=16 -DCHECK matrixmultiply_tiled.c -o matmul_check && ./matmul_check

# Preliminary runs (run_all.sh)
gcc -O1 -DN=64 mm.c -o mm64

bash run_all_course.sh      # Part 2 -> results_course.csv
bash run_tiling_course.sh   # Part 4 -> tiling_course.csv
bash collect_data.sh        # Part 1 5(d) and Part 3 -> data/
python3 plot_part2.py       # Figures 1-3 from results_course.csv
```

---

## Part 1: Understanding Pin

### Setup checks (items 1–4)

Pin 4.4 was installed and tested by running the `inscount0` example on `/bin/ls`. With no options, the cache simulator modeled the expected default cache (32KB, 8-way, 64B lines) and wrote its output files. All four suggested flags worked on both machines; for example, `-h` lists the pintool switches, line-information controls, general switches and statistics switches. Everything except the pintool switches are Pin's own flags. (Our favorite flag is `-ifeellucky`.)

### 5(a) How the simulator processes a load

Line 1000 registers `Trace` (`TRACE_AddInstrumentFunction`) and line 1001 registers a routine function; neither handles loads. Load handling starts in `Instruction`, registered at line 1002 with `INS_AddInstrumentFunction`:

1. **`Instruction(ins)`** — instrumentation time, once per static instruction. `INS_IsMemoryRead` and `INS_IsStandardMemop` identify an ordinary load, `FirstReadSize` returns its size, and `INS_InsertPredicatedCall` attaches `LoadSingleLine` (≤ 4 bytes) or `LoadMultipleLines` (> 4 bytes). It also attaches `FetchSingleLine`/`FetchMultipleLines` to every instruction to model instruction fetch.
2. **`LoadSingleLine(inst_addr, addr)`** — analysis time, every execution. Sends the access through `AccessSingleLine` to four caches: `inf_dl1`, `fa_opt_dl1`, `sa_opt_dl1` and `sa_lru_dl1` (the last one's result is the reported hit or miss). `LoadMultipleLines` calls `AccessMultipleLines`, which accesses only the first line and then calls `AccessSingleLine`.
3. **`Cache::AccessSingleLine`** — `inf_dl1` (infinite sets) and `sa_lru_dl1` (LRU sets). `SplitAddr` splits the address into tag and set index; `Map` assigns IDs for the per-instruction, per-address and per-time output files; `set.mru_id()` feeds set-lifetime statistics; `set.Find` searches the set and on a hit moves the tag to the MRU position; on a miss `set.Replace` evicts the LRU tag and inserts the new one; `IncInst`, `IncAddr`, `IncTime` and `Inc` record the outcome.
4. **`OptimalCache::AccessSingleLine`** — `fa_opt_dl1` and `sa_opt_dl1` (optimal sets). `SplitAddr`, then `Access`, which calls `Map` three times and `set.ref()`, and buffers the reference with `set.Lookahead`. Optimal replacement needs future knowledge, so hits and misses are decided later: once a set has buffered `lookahead_distance + process_window` references, `Process` (the "stack process" of Sugumar and Abraham [2]) resolves them. At exit, `ProcessAllSets` flushes the remaining references.

### 5(b) Stores

Stores take the same path through the `INS_IsMemoryWrite` branch, calling `StoreSingleLine` or `StoreMultipleLines` and then the same `AccessSingleLine` methods, marked as stores. A store miss allocates the block only in a write-allocate cache; all L1 caches here are write-allocate, so store misses behave like load misses.

### 5(c) The Pin API call at line 701

```c
INS_InsertPredicatedCall(ins, IPOINT_BEFORE, (AFUNPTR)FetchSingleLine,
                         IARG_INST_PTR, IARG_END);
```

At instrumentation time, for every instruction of 4 bytes or fewer, this inserts a call to the analysis routine `FetchSingleLine` immediately before (`IPOINT_BEFORE`) each execution of that instruction. `AFUNPTR` casts the routine to Pin's generic function-pointer type, `IARG_INST_PTR` passes the instruction's address, and `IARG_END` ends the argument list. "Predicated" means that for a predicated instruction (e.g. `CMOVcc` or a `REP`-prefixed string instruction) the call is made only when the predicate is true, unlike `INS_InsertCall` [1]. `FetchSingleLine` models instruction fetch into an L1 instruction cache; that cache is disabled by default (`-il1` is false), so the routine returns immediately, but it still costs a function call before every executed instruction.

### 5(d) Simulator slowdown

Test program: 100×100 integer matrix multiply (`mm.c`, `gcc -O1`), 7.35 million instructions and 2.10 million data references.

| Run | Time (s) | Slowdown vs. native |
|---|---:|---:|
| Native | 0.003 | 1× |
| Pin, no tool | 0.430 | ~140× |
| Pin + `inscount0` (trivial call per instruction) | 0.666 | ~220× |
| Pin + cache simulator | 19.414 | **~6,500×** |

The cache simulator slows the program by about 6,500× by wall-clock time (about 19,000× by user time, 0.001 s vs. 18.97 s; the native time is near the timer's resolution and is mostly process startup).

- Pin's JIT translation is only about 2% of the simulator's run time.
- A trivial analysis call before every instruction adds about 0.24 s for 7.35 million calls.
- The remaining ~97% is the simulation itself, about 9 µs per data reference: each reference is simulated in four caches with several map lookups for statistics; the two optimal caches buffer and re-process references with lookahead (`Process` copies the set's lookahead trace and tag maps on each call); and the fully associative cache manages 512 ways. Every instruction also pays a register-saving call to `FetchSingleLine`, and every basic block a call to `IncInst`.

---

## Part 2: Cache parameter sensitivity

Test program: `matrixmultiply.c` (two 64×64 `int` matrices, `-O0`), about 4.84 million data references per run.

The simulator classifies each miss by comparing four caches simulated in parallel:

- **Cold** — misses in an infinite cache.
- **Capacity** — hits in the infinite cache but misses in a fully associative cache of the same size with optimal replacement.
- **Mapping (conflict)** — hits there but misses in a set-associative cache with optimal replacement.
- **Replacement** — hits there but misses in the real set-associative LRU cache.

About 2,060 cold misses are unavoidable: 768 for the 48KB of matrices at 64B blocks, the rest from program startup and the C library. Because `-O0` code makes many extra accesses to loop variables that almost always hit, miss rates are small, so total misses are the better basis for comparison. In the tables, miss rate = misses ÷ 4.84 million references, and miss types are percentages of all misses.

### 2.1 Block size (32KB, direct-mapped)

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#8172B3, #C44E52, #DD8452, #4C72B0"}}}}%%
%% Stacked bars: each series is a running total (cold, +capacity, +mapping, +replacement), drawn largest first
xychart-beta
    title "Block size study: 32KB direct-mapped cache"
    x-axis "Block size (B)" ["8", "16", "32", "64", "128"]
    y-axis "Number of misses" 0 --> 18000
    bar [15876, 9879, 6531, 5760, 9263]
    bar [14916, 9011, 5727, 4393, 5755]
    bar [11411, 6551, 3727, 2167, 1304]
    bar [11257, 6412, 3602, 2060, 1202]
```

<sub>🟦 Cold &nbsp; 🟧 Capacity &nbsp; 🟥 Mapping (conflict) &nbsp; 🟪 Replacement &nbsp;·&nbsp; bar height = total misses</sub>

*Figure 1. Misses by type versus block size.*

| Block | Miss rate | Misses | Cold | Capacity | Mapping | Replacement |
|---|---:|---:|---:|---:|---:|---:|
| 8B | 0.328% | 15,876 | 70.9% | 1.0% | 22.1% | 6.0% |
| 16B | 0.204% | 9,879 | 64.9% | 1.4% | 24.9% | 8.8% |
| 32B | 0.135% | 6,531 | 55.2% | 1.9% | 30.6% | 12.3% |
| **64B** | **0.119%** | **5,760** | 35.8% | 1.9% | 38.6% | 23.7% |
| 128B | 0.191% | 9,263 | 13.0% | 1.1% | 48.1% | 37.9% |

Cold misses roughly halve with each doubling of the block (11,257 → 1,202) because the row-wise sweeps of `matA` and `result` use the extra bytes in each block (spatial locality). But in a fixed 32KB cache, larger blocks mean fewer lines (4,096 → 256), so conflict and replacement misses grow, and at 128B they outweigh the cold-miss savings. The result is a U-shaped curve with its minimum at **64B**.

### 2.2 Capacity (direct-mapped, 64B blocks)

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#8172B3, #C44E52, #DD8452, #4C72B0"}}}}%%
%% Stacked bars: each series is a running total (cold, +capacity, +mapping, +replacement), drawn largest first
xychart-beta
    title "Capacity study: direct-mapped, 64B blocks"
    x-axis "Capacity (KB)" ["16", "32", "64", "128", "256"]
    y-axis "Number of misses" 0 --> 110000
    bar [100568, 5760, 2718, 2627, 2487]
    bar [52078, 4393, 2593, 2506, 2404]
    bar [3058, 2167, 2060, 2060, 2060]
    bar [2060, 2060, 2060, 2060, 2060]
```

<sub>🟦 Cold &nbsp; 🟧 Capacity &nbsp; 🟥 Mapping (conflict) &nbsp; 🟪 Replacement &nbsp;·&nbsp; bar height = total misses</sub>

*Figure 2. Misses by type versus capacity.*

| Capacity | Miss rate | Misses | Cold | Capacity | Mapping | Replacement |
|---|---:|---:|---:|---:|---:|---:|
| 16KB | 2.08% | 100,568 | 2.0% | 1.0% | 48.7% | 48.2% |
| 32KB | 0.119% | 5,760 | 35.8% | 1.9% | 38.6% | 23.7% |
| 64KB | 0.0562% | 2,718 | 75.8% | 0.0% | 19.6% | 4.6% |
| 128KB | 0.0543% | 2,627 | 78.4% | 0.0% | 17.0% | 4.6% |
| 256KB | 0.0514% | 2,487 | 82.8% | 0.0% | 13.8% | 3.3% |

At 16KB, each of the three 16KB arrays covers every set, so `matA`, `matB` and `result` (which `-O0` code loads and stores on every `k` iteration) keep evicting each other: 97% of misses are mapping or replacement misses. At 32KB the arrays partly separate and misses fall 17-fold. From 64KB up, the 48KB working set fits, capacity misses disappear, and the total approaches the cold-miss floor. The remaining conflicts involve stack and library data and shrink as the number of sets grows.

### 2.3 Associativity (64KB, 64B blocks)

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#8172B3, #C44E52, #DD8452, #4C72B0"}}}}%%
%% Stacked bars: each series is a running total (cold, +capacity, +mapping, +replacement), drawn largest first
xychart-beta
    title "Associativity study: 64KB cache, 64B blocks"
    x-axis "Associativity (ways)" ["1", "2", "4", "8", "16"]
    y-axis "Number of misses" 0 --> 3000
    bar [2718, 2375, 2243, 2238, 2219]
    bar [2593, 2244, 2072, 2060, 2060]
    bar [2060, 2060, 2060, 2060, 2060]
    bar [2060, 2060, 2060, 2060, 2060]
```

<sub>🟦 Cold &nbsp; 🟧 Capacity &nbsp; 🟥 Mapping (conflict) &nbsp; 🟪 Replacement &nbsp;·&nbsp; bar height = total misses</sub>

*Figure 3. Misses by type versus associativity.*

| Ways | Miss rate | Misses | Cold | Capacity | Mapping | Replacement |
|---|---:|---:|---:|---:|---:|---:|
| 1 | 0.0562% | 2,718 | 75.8% | 0.0% | 19.6% | 4.6% |
| 2 | 0.0491% | 2,375 | 86.7% | 0.0% | 7.7% | 5.5% |
| 4 | 0.0464% | 2,243 | 91.8% | 0.0% | 0.5% | 7.6% |
| 8 | 0.0462% | 2,238 | 92.0% | 0.0% | 0.0% | 8.0% |
| 16 | 0.0459% | 2,219 | 92.8% | 0.0% | 0.0% | 7.2% |

Conflict misses fall from 533 to 184, 12, then 0 as more ways let blocks that map to the same set coexist; from 8 ways on, the cache behaves like a fully associative one for this program. Replacement misses rise slightly (125 → about 160–180) because with more ways LRU has more chances to evict a block that optimal replacement would keep. Returns diminish beyond 4 ways (2,243 vs. 2,219 at 16 ways).

---

## Part 3: Cache locality

Both programs were compiled with `-O0 -g -no-pie` and simulated with the default cache (32KB, 8-way, 64B) under `setarch -R`. To separate each program's own accesses from startup and library activity, we summed the simulator's per-instruction output (`cache.dl1.inst.out`, which labels each instruction's function) and per-address output (`cache.dl1.addr.out`, which labels heap addresses with the `malloc` call that produced them); `hashArray`'s address came from `nm`. Summaries are in `data/*_locality_summary.txt`.

### 3.1 `linkedlist.c`

- **Temporal locality.** `insert`, `find` and `delete` all start at the head and walk forward, so earlier nodes are re-read by every later operation. Accesses per node fall by about two per position (nodes 10–29: 23, 21, 19, 17, 15, 13, 11, 9, 7, 4); `start` and the first node are touched most (40 each). The loop variable `pointer` (on the stack at `-O0`) is reused every iteration: 445 of `insert`'s 491 accesses hit the MRU line in their set. The recursive `print` places successive stack frames next to each other.
- **Spatial locality.** A node is 16 bytes (int, padding, pointer) in a 32-byte malloc chunk, so at most two nodes share a 64-byte line. Nodes are allocated in list order, so traversals mostly move forward through memory. But the interrupting `malloc(5*sizeof(int))` calls fall in the same 32-byte size class and take four of those slots, and node 5 reuses the chunk freed by `delete(start, 2)`, which sits before the buffer created by the first `printf` (4KB when output goes to a file, 1KB to a terminal). A traversal therefore jumps about 4KB after the first node (`0x4052c0` → `0x4062f0`, see `data/linkedlist_node_addresses.txt`). Together these put the 11 nodes on 9 cache lines instead of 6.
- **Pointer chasing.** The next node's address isn't known until the current node is loaded, which serializes accesses and defeats hardware prefetching (not modeled by the simulator).
- **Evidence.** `insert`, `find`, `delete` and `print` made 682 accesses with **0 misses**: the whole list is under 1KB and stays cached. Even first touches hit, most likely because malloc's header writes bring each line in just before the node is initialized.

### 3.2 `hashmap.c`

- **Spatial locality in the table.** `hashArray` is 20 pointers (160 bytes) in one contiguous block, and linear probing (`++hashIndex`) moves to the adjacent slot. The array's only misses were at slots 1, 4 and 12, one per cache line, so all 20 slots cost three misses.
- **Temporal locality from clustering.** Key 2 is inserted four times and keys 42 and 4 collide into the same region, filling slots 1–7. Each colliding insert re-walks from slot 2, so accesses fall along the probe chain (slots 2–7: 13, 11, 11, 9, 7, 5). Slots 17–18 (13 and 14 accesses) are reused by `insert(37)`, both `search(37)` calls and `delete`; slots nothing hashes to are touched only by `display` (and slot 19 by the final search). `hashCode` made 75 accesses, all to the MRU line (its argument and result on the stack), and `dummyItem` is shared by every deleted slot.
- **Weaker spatial locality in the items.** Every probe dereferences `hashArray[i]->key`, a separate 32-byte malloc chunk. The 40-byte interrupting allocations (48-byte chunks) break that spacing, so items straddle line boundaries, and slot order differs from allocation order: slot 7's item was allocated after keys 12, 14 and 17 and sits at `0x4054a0`, away from the cluster's other items (`0x405310`–`0x4053f0`). Probing adjacent slots still jumps around the heap. Items in the cluster are read more often (5–8 accesses vs. 4 for an isolated item).
- **Evidence.** `insert`, `search`, `delete`, `display` and `hashCode` made 739 accesses with only **3 misses** (the first accesses to the array's three lines); all twelve items had 0 misses.

### 3.3 Comparison

The linked list has no index, so every operation walks from the head, and its spatial locality depends entirely on allocation order, which the interrupting allocations and `printf`'s buffer disrupt. The hash map has a contiguous index with good spatial locality, but reaching the data still takes a pointer dereference per probe, and linear probing concentrates reuse in clusters. Both data sets are far smaller than the cache, so nearly every access hits after the first touch. Judging from the code (the instruction-cache option `-il1` was not enabled), both programs also have strong instruction locality: each operation's hot loop is a few instructions executed many times, stored contiguously and executed in order, and the recursive `print` re-executes the same body for every node.

---

## Part 4: Tiling

In `matrixmultiply_tiled.c`, `multMat` first zeroes `result`, then iterates over T×T tiles (loops `ii`, `jj`, `kk`) while keeping the original i-j-k order inside each tile, so any change comes from tiling alone. A `-DCHECK` build confirmed the tiled result matches the untiled product.

```c
void multMat(int matA[n][n], int matB[n][n]) {
    int result[n][n];
    for (int i = 0; i < n; i++)
        for (int j = 0; j < n; j++)
            result[i][j] = 0;

    // Tiled multiply: same i-j-k order as the original, one T x T tile at a time
    for (int ii = 0; ii < n; ii += T)
        for (int jj = 0; jj < n; jj += T)
            for (int kk = 0; kk < n; kk += T)
                for (int i = ii; i < ii + T; i++)
                    for (int j = jj; j < jj + T; j++)
                        for (int k = kk; k < kk + T; k++)
                            result[i][j] += matA[i][k] * matB[k][j];
}
```

Each version was simulated with 64B lines on three caches (`run_tiling_course.sh`). Total misses (miss rate):

| Cache | Original | T = 8 | T = 16 | T = 32 |
|---|---:|---:|---:|---:|
| 8KB, 8-way | 269,448 (5.57%) | 10,451 (0.19%) | **7,510 (0.14%)** | 85,681 (1.66%) |
| 16KB, direct-mapped | 100,568 (2.08%) | 105,989 (1.97%) | 104,767 (2.00%) | 105,066 (2.04%) |
| 32KB, 8-way (default) | 2,634 (0.054%) | 3,072 (0.057%) | 3,132 (0.060%) | 3,109 (0.060%) |

The tiled versions issue 5.2–5.4 million references vs. 4.84 million because of extra loop variables at `-O0`, so both counts and rates are shown.

**Result.** In the 8KB 8-way cache, tiling with T = 16 cut misses from 269,448 to 7,510, about **36× fewer** (miss rate 5.57% → 0.14%).

**Why tiling helps.** In the original code, computing each `result[i][j]` walks down a column of `matB`, touching 64 lines because rows are 256 bytes apart. The 8KB cache has 16 sets, and a 256-byte (4-line) stride maps those 64 lines onto only 4 sets, so 16 lines compete for 8 ways. LRU evicts each line before the walk returns to it, so nearly all of the 262,144 `matB` accesses miss. Tiling confines the walk to T rows: with T = 16, the `matB` tile needs only 4 lines per set, which fit alongside the `matA` and `result` tiles (3KB total), so each line is reused many times before eviction.

**Choosing T.** At T = 32, three tiles take 12KB, more than the cache, and the `matB` tile alone fills all 8 ways of its sets, so the cache thrashes again. At T = 8, each tile row is 32 bytes (half a line), so less of each loaded line is used within a tile. Rule of thumb: pick T so that 3·T²·4 bytes fits in the cache and a tile row is about one cache line long.

**When tiling doesn't help.**
- *32KB 8-way:* the original working set already fits and is within about 570 misses of the 2,060 cold-miss floor. Tiling has nothing to fix, and its overhead (the separate zeroing pass and a different reuse order) adds a few hundred misses.
- *16KB direct-mapped:* the misses are conflicts between three 16KB arrays that map onto the same sets. Tiling shrinks the working set but can't stop tiles of different arrays from landing on the same single-slot sets.

Tiling and associativity complement each other: the tiled program in an 8KB 8-way cache has about 13× fewer misses than the untiled program in a 16KB direct-mapped cache.

---

## Raw data

<details>
<summary><code>results_course.csv</code> (Part 2)</summary>

```csv
study,size_kb,assoc,block,miss_rate,total,cold,capacity,mapping,replacement
block,32,1,8,0.0033,15876,11257,154,3505,960
block,32,1,16,0.0020,9879,6412,139,2460,868
block,32,1,32,0.0013,6531,3602,125,2000,804
block,32,1,64,0.0012,5760,2060,107,2226,1367
block,32,1,128,0.0019,9263,1202,102,4451,3508
capacity,16,1,64,0.0208,100568,2060,998,49020,48490
capacity,32,1,64,0.0012,5760,2060,107,2226,1367
capacity,64,1,64,0.0006,2718,2060,0,533,125
capacity,128,1,64,0.0005,2627,2060,0,446,121
capacity,256,1,64,0.0005,2487,2060,0,344,83
assoc,64,1,64,0.0006,2718,2060,0,533,125
assoc,64,2,64,0.0005,2375,2060,0,184,131
assoc,64,4,64,0.0005,2243,2060,0,12,171
assoc,64,8,64,0.0005,2238,2060,0,0,178
assoc,64,16,64,0.0005,2219,2060,0,0,159
```

</details>

<details>
<summary><code>tiling_course.csv</code> (Part 4)</summary>

```csv
program,size_kb,assoc,refs,miss_rate,total,cold,capacity,mapping,replacement
matmul,16,1,4839256,0.0208,100568,2060,998,49020,48490
matmul_tiled_8,16,1,5392067,0.0197,105989,2060,1226,55221,47482
matmul_tiled_16,16,1,5233031,0.0200,104767,2060,1198,53667,47842
matmul_tiled_32,16,1,5160892,0.0204,105066,2060,1303,52947,48756
matmul,32,8,4839276,0.0005,2634,2060,107,62,405
matmul_tiled_8,32,8,5392085,0.0006,3072,2060,359,17,636
matmul_tiled_16,32,8,5233025,0.0006,3132,2060,359,18,695
matmul_tiled_32,32,8,5160880,0.0006,3109,2060,359,83,607
matmul,8,8,4839258,0.0557,269448,2060,12022,125344,130022
matmul_tiled_8,8,8,5392070,0.0019,10451,2060,2783,2649,2959
matmul_tiled_16,8,8,5233034,0.0014,7510,2060,2751,978,1721
matmul_tiled_32,8,8,5160896,0.0166,85681,2060,2348,11253,70020
```

</details>

## References

1. Intel Corporation. *Pin 3.28 User Guide.*
2. R. A. Sugumar and S. G. Abraham. "Efficient Simulation of Caches under Optimal Replacement with Applications to Miss Characterization." *Proc. ACM SIGMETRICS*, 1993.
