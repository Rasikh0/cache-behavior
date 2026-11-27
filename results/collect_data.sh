#!/bin/bash
# Collects raw data for Part 1(d) and Part 3 into data/.
# Part 2 and Part 4 data are in results_course.csv and tiling_course.csv.
mkdir -p data
SIM="obj-intel64/cache.so"
NORAND="setarch $(uname -m) -R"

# ---- Part 1(d): slowdown on a 100x100 multiply ----
gcc -O1 -DN=100 mm.c -o mm100
{
  echo "== native =="
  { time ./mm100 > /dev/null; } 2>&1
  echo "== Pin, no tool =="
  { time $PIN_ROOT/pin -- ./mm100 > /dev/null; } 2>&1
  echo "== Pin + inscount0 (one trivial call per instruction) =="
  { time $PIN_ROOT/pin -t $PIN_ROOT/source/tools/ManualExamples/obj-intel64/inscount0.so -- ./mm100 > /dev/null; } 2>&1
  echo "== Pin + cache simulator =="
  { time $PIN_ROOT/pin -t $SIM -- ./mm100; } 2>&1
} > data/part1_timing.txt

# ---- Part 3: locality of linkedlist and hashmap ----
gcc -O0 -g -no-pie linkedlist.c -o linkedlist
gcc -O0 -g -no-pie hashmap.c -o hashmap
for p in linkedlist hashmap; do
  $NORAND $PIN_ROOT/pin -t $SIM -dl1_oa data/$p.addr.out -dl1_oi data/$p.inst.out \
      -- ./$p > data/${p}_sim_output.txt 2>&1
  {
    echo "== Accesses per function in $p =="
    awk -v img="$p" '$14==img {r[$13]+=$3; m[$13]+=$7; c[$13]+=$12; h[$13]+=$16}
      END {printf "%-24s %7s %7s %7s %9s\n","function","refs","misses","cold","hit-MRU";
           for (f in r) printf "%-24s %7d %7d %7d %9d\n", f, r[f], m[f], c[f], h[f]}' data/$p.inst.out
    echo
    echo "== Accesses per malloc'd object in $p =="
    awk 'NR>1 && $13>=0 {r[$13]+=$3; m[$13]+=$7; c[$13]+=$12; if (!($13 in a) || $2<a[$13]) a[$13]=$2}
      END {for (k in r) printf "%3d  0x%x  refs=%-5d misses=%-3d cold=%d\n", k, a[k], r[k], m[k], c[k]}' \
      data/$p.addr.out | sort -n
  } > data/${p}_locality_summary.txt
done

A=$((16#$(nm hashmap | awk '$3=="hashArray"{print $1}')))
{
  echo
  echo "== Accesses per hashArray slot (hashArray at $(printf '0x%x' $A)) =="
  awk -v a=$A 'NR>1 && $2>=a && $2<a+160 {s=int(($2-a)/8); r[s]+=$3; m[s]+=$7; c[s]+=$12}
    END {for (s in r) printf "slot %2d  refs=%-4d misses=%d cold=%d\n", s, r[s], m[s], c[s]}' \
    data/hashmap.addr.out | sort -k2 -n
} >> data/hashmap_locality_summary.txt

sed 's/printf("%d ",pointer->data);/printf("%d@%p ",pointer->data,(void*)pointer);/' linkedlist.c > linkedlist_addr.c
gcc -O0 -g -no-pie linkedlist_addr.c -o linkedlist_addr
$NORAND ./linkedlist_addr > data/linkedlist_node_addresses.txt

echo "Done. Files in data/:"
ls data
