#!/bin/bash
echo "program,size_kb,assoc,refs,miss_rate,total,cold,capacity,mapping,replacement" > tiling_course.csv

run() {
  out=$(setarch "$(uname -m)" -R "$PIN_ROOT/pin" -t obj-intel64/cache.so \
        -dl1_c "$2" -dl1_a "$3" -b 64 -- ./"$1" 2>&1)
  refs=$(echo "$out" | grep -o 'References: *[0-9]*' | awk '{print $2}')
  rate=$(echo "$out" | grep -o 'Miss rate: *[0-9.]*' | awk '{print $3}')
  counts=$(echo "$out" | grep -A1 'Total' | tail -1 | awk '{print $1","$2","$3","$4","$5}')
  echo "$1,$2,$3,$refs,$rate,$counts" | tee -a tiling_course.csv
}

for cfg in "16 1" "32 8" "8 8"; do
  read c a <<< "$cfg"
  for p in matmul matmul_tiled_8 matmul_tiled_16 matmul_tiled_32; do run "$p" "$c" "$a"; done
done
