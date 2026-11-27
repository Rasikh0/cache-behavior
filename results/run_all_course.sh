#!/bin/bash
# Rerun all Part 2 studies with address randomization turned off
echo "study,size_kb,assoc,block,miss_rate,total,cold,capacity,mapping,replacement" > results_course.csv

run() {
  out=$(setarch "$(uname -m)" -R "$PIN_ROOT/pin" -t obj-intel64/cache.so \
        -dl1_c "$2" -dl1_a "$3" -b "$4" -- ./matmul 2>&1)
  rate=$(echo "$out" | grep -o 'Miss rate: *[0-9.]*' | awk '{print $3}')
  counts=$(echo "$out" | grep -A1 'Total' | tail -1 | awk '{print $1","$2","$3","$4","$5}')
  echo "$1,$2,$3,$4,$rate,$counts" | tee -a results_course.csv
}

for b in 8 16 32 64 128;   do run block 32 1 "$b";     done
for c in 16 32 64 128 256; do run capacity "$c" 1 64;  done
for a in 1 2 4 8 16;       do run assoc 64 "$a" 64;    done
