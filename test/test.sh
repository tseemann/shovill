#!/usr/bin/env bats

setup_file() {
  export TESTDIR="$BATS_TEST_DIRNAME"
  export SHOVILL="$TESTDIR/../bin/shovill"
  export R1="$TESTDIR/R1.fq.gz"
  export R2="$TESTDIR/R2.fq.gz"
  export RAM="${RAM:-14}"
  export CPUS="${CPUS:-$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN || echo 2)}"
  export OUTROOT="$BATS_FILE_TMPDIR"
}

assert_assembly_ok() {
  local outdir="$1"
  local asm="$2"
  local expect_corr="$3"
  local expect_graph="$4"
  local keepfiles="${5:-0}"

  [ -s "$outdir/contigs.fa" ]
  [ -s "$outdir/shovill.log" ]
  [ -s "$outdir/${asm}.fasta" ]
  grep -qF "Done." "$outdir/shovill.log"

  # Verify contig header format
  local first_hdr
  first_hdr=$(grep -m1 '^>' "$outdir/contigs.fa")
  [[ "$first_hdr" =~ ^\>contig[0-9]{5}\ len=[0-9]+\ cov=[0-9.]+\ corr=[0-9]+\ origname=[^[:space:]]+\ sw=shovill-${asm}/ ]]

  # Verify assembled size is sensible for the ~170 kb test genome
  local sum_len
  sum_len=$(seqkit stats -T "$outdir/contigs.fa" | awk 'NR==2 {print $5}')
  [ "$sum_len" -ge 140000 ]
  [ "$sum_len" -le 200000 ]

  # Verify polishing output presence/absence
  if [ "$expect_corr" -eq 1 ]; then
    [ -f "$outdir/shovill.corrections" ]
  else
    [ ! -e "$outdir/shovill.corrections" ]
  fi

  # Verify assembly graph output when expected
  if [ -n "$expect_graph" ]; then
    [ -s "$outdir/$expect_graph" ]
    if [[ "$expect_graph" == *.gfa ]]; then
      grep -q $'^S\t' "$outdir/$expect_graph"
    fi
  fi

  # Verify intermediate cleanup vs --keepfiles
  if [ "$keepfiles" -eq 1 ]; then
    [ -e "$outdir/R1.fq.gz" ]
    [ -d "$outdir/$asm" ]
    if [ "$expect_corr" -eq 1 ]; then
      [ -s "$outdir/polypolish.R1.sam" ]
    fi
  else
    [ ! -e "$outdir/R1.fq.gz" ]
    [ ! -d "$outdir/$asm" ]
    [ ! -e "$outdir/polypolish.R1.sam" ]
  fi
}

@test "shovill --version" {
  run "$SHOVILL" --version
  [ "$status" -eq 0 ]
  [[ "$output" =~ ^shovill\ [0-9]+\.[0-9]+\.[0-9]+ ]]
}

@test "shovill --help" {
  run "$SHOVILL" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"SYNOPSIS"* ]]
  [[ "$output" == *"--assembler"* ]]
}

@test "shovill --check" {
  run "$SHOVILL" --check
  [ "$status" -eq 0 ]
  [[ "$output" == *"spades.py"* ]]
  [[ "$output" == *"skesa"* ]]
  [[ "$output" == *"megahit"* ]]
  [[ "$output" == *"velvetg"* ]]
  [[ "$output" == *"minia"* ]]
  [[ "$output" == *"tadpole.sh"* ]]
  [[ "$output" == *"idba_ud"* ]]
  [[ "$output" == *"fq2fa"* ]]
  [[ "$output" == *"fastp"* ]]
  [[ "$output" == *"polypolish"* ]]
}

@test "invalid option fails" {
  run "$SHOVILL" --doesnotexist
  [ "$status" -ne 0 ]
}

@test "invalid assembler fails" {
  run "$SHOVILL" --assembler bogus --outdir "$OUTROOT/bogus" --R1 "$R1" --R2 "$R2"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid --assembler"* ]]
}

@test "--plasmid rejected for non-spades assembler" {
  run "$SHOVILL" --assembler minia --plasmid --outdir "$OUTROOT/plasmid" --R1 "$R1" --R2 "$R2"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--plasmid"* ]]
}

@test "spades: --depth 25 --trim (and existing outdir guard)" {
  local out="$OUTROOT/spades"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler spades --depth 25 --trim
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" spades 1 "spades.gfa" 0
  grep -qF "Subsampling reads" "$out/shovill.log"
  grep -qF "Trimming reads with 'fastp'" "$out/shovill.log"

  # Existing outdir without --force should fail
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler spades
  [ "$status" -ne 0 ]
  [[ "$output" == *"already exists"* ]]
}

@test "skesa: --depth 25 --noreadcorr --nocorr" {
  local out="$OUTROOT/skesa"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler skesa --depth 25 --noreadcorr --nocorr
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" skesa 0 "skesa.gfa" 0
  grep -qF "Subsampling reads" "$out/shovill.log"
  grep -qF "Enabled --noreadcorr" "$out/shovill.log"
  grep -qF "User supplied --nocorr" "$out/shovill.log"
}

@test "megahit: --nostitch --kmers 41" {
  local out="$OUTROOT/megahit"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler megahit --nostitch --kmers 41
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" megahit 1 "megahit.fastg" 0
  grep -qF "Enabled --nostitch" "$out/shovill.log"
  grep -qF "Using kmers: 41" "$out/shovill.log"
}

@test "velvet: --trim --nocorr" {
  local out="$OUTROOT/velvet"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler velvet --trim --nocorr
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" velvet 0 "velvet.LastGraph" 0
  grep -qF "Trimming reads with 'fastp'" "$out/shovill.log"
  grep -qF "User supplied --nocorr" "$out/shovill.log"
}

@test "minia: --noreadcorr --nostitch --gsize 170k --keepfiles" {
  local out="$OUTROOT/minia"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler minia --noreadcorr --nostitch --gsize 170k --keepfiles
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" minia 1 "minia.gfa" 1
  grep -qF "Using genome size 170000 bp" "$out/shovill.log"
  grep -qF "Enabled --noreadcorr" "$out/shovill.log"
  grep -qF "Enabled --nostitch" "$out/shovill.log"
}

@test "tadpole: --depth 25" {
  local out="$OUTROOT/tadpole"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler tadpole --depth 25
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" tadpole 1 "tadpole.gfa" 0
  grep -qF "Subsampling reads" "$out/shovill.log"
}

@test "idba: --depth 25" {
  local out="$OUTROOT/idba"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler idba --depth 25
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" idba 1 "idba.gfa" 0
  grep -qF "Subsampling reads" "$out/shovill.log"
}

@test "invalid --reldepth fails" {
  run "$SHOVILL" --reldepth -0.1 --outdir "$OUTROOT/reldepth_neg" --R1 "$R1" --R2 "$R2"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--reldepth"* ]]

  run "$SHOVILL" --reldepth 1 --outdir "$OUTROOT/reldepth_one" --R1 "$R1" --R2 "$R2"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--reldepth"* ]]
}

@test "spades: --depth 25 --reldepth 0.25" {
  local out="$OUTROOT/spades_reldepth"
  run "$SHOVILL" --ram "$RAM" --cpus "$CPUS" --R1 "$R1" --R2 "$R2" \
    --outdir "$out" --assembler spades --depth 25 --reldepth 0.25
  [ "$status" -eq 0 ]
  assert_assembly_ok "$out" spades 1 "spades.gfa" 0
  grep -qF "Relative depth filter:" "$out/shovill.log"
}
