#!/usr/bin/env bash
# Reproduce the open-source formal results for openhwfoundation/cv32e40p PR #1073 (issue #1010).
#
#   ./run.sh                 # quick set: COREV_PULP=0 proof, covers, COREV_PULP=1 FPU=0 proof (~15 min)
#   ./run.sh all             # adds the reduced-assumption proof and the FPU=1 covers (~30 min)
#   ./run.sh <job> [<job>]   # run named jobs only (see JOB TABLE below)
#
# Environment overrides:
#   RTL_REF=<sha|branch>     cv32e40p revision to check (default: PR #1073 head)
#   USE_PATH_TOOLS=1         use yosys/sby already on PATH instead of the pinned oss-cad-suite
#   WORK=<dir>               scratch directory (default: ./work)
set -euo pipefail

KIT=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$KIT/work}
RTL_REPO=${RTL_REPO:-https://github.com/openhwfoundation/cv32e40p.git}
RTL_REF=${RTL_REF:-20d85cf148c50be0e96ef9fc27fa2c7133babf0e}
OCS_TAG=2026-09-11
mkdir -p "$WORK"

# ---- tools: pinned oss-cad-suite release (Yosys 0.69, SBY 0.69, yosys-slang built in) ----
if [ "${USE_PATH_TOOLS:-0}" != 1 ]; then
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)  plat=linux-x64 ;;
    Darwin-arm64)  plat=darwin-arm64 ;;
    Darwin-x86_64) plat=darwin-x64 ;;
    *) echo "No pinned oss-cad-suite build for $(uname -sm); set USE_PATH_TOOLS=1"; exit 1 ;;
  esac
  if [ ! -x "$WORK/oss-cad-suite/bin/sby" ]; then
    tgz="oss-cad-suite-$plat-${OCS_TAG//-/}.tgz"
    echo "Downloading $tgz (500-750 MB, once)"
    curl -fL# --retry 3 -o "$WORK/$tgz" "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/$OCS_TAG/$tgz"
    tar -xzf "$WORK/$tgz" -C "$WORK" && rm "$WORK/$tgz"
    # macOS: the release is not notarised, clear quarantine so the binaries start
    [ "$(uname -s)" = Darwin ] && xattr -dr com.apple.quarantine "$WORK/oss-cad-suite" 2>/dev/null || true
  fi
  export PATH="$WORK/oss-cad-suite/bin:$PATH"
fi
echo "Tools: $(yosys -V | cut -d' ' -f1-2), $(sby --version 2>&1 | head -1)"

# ---- RTL: one pinned revision, shallow ----
RTL="$WORK/cv32e40p"
if [ "$(git -C "$RTL" rev-parse HEAD 2>/dev/null)" != "$RTL_REF" ]; then
  rm -rf "$RTL"; git init -q "$RTL"
  git -C "$RTL" fetch -q --depth 1 "$RTL_REPO" "$RTL_REF" || git -C "$RTL" fetch -q --depth 1 "$RTL_REPO" pull/1073/head
  git -C "$RTL" checkout -q FETCH_HEAD
fi
echo "RTL:   cv32e40p $(git -C "$RTL" rev-parse HEAD)"

# File list = upstream's FPU manifest, minus testbench-only files, with a pass-through clock gate
grep -v -e '^//' -e '^[[:space:]]*$' -e tracer_pkg -e tb_wrapper -e sim_clock_gate "$RTL/cv32e40p_fpu_manifest.flist" \
  | sed "s#\${DESIGN_RTL_DIR}#$RTL/rtl#" > "$WORK/rtl.f"
echo "$KIT/cg_passthrough.sv" >> "$WORK/rtl.f"

# ---- JOB TABLE: name  mode  COREV_PULP  FPU  extra-defines ----
job() {
  case $1 in
    nopulp_prove)        echo "prove 0 0" ;;
    pulp_fpu0_cover)     echo "cover 1 0" ;;
    pulp_fpu0_prove)     echo "prove 1 0" ;;
    pulp_fpu0_min_prove) echo "prove 1 0 -D MINIMAL_ENV" ;;
    pulp_fpu1_cover)     echo "cover 1 1" ;;
    *) return 1 ;;
  esac
}
quick="nopulp_prove pulp_fpu0_cover pulp_fpu0_prove"
case "${1:-}" in
  "")  jobs=$quick ;;
  all) jobs="$quick pulp_fpu0_min_prove pulp_fpu1_cover" ;;
  *)   jobs="$*" ;;
esac

fail=0
for name in $jobs; do
  spec=$(job "$name") || { echo "unknown job: $name"; exit 1; }
  set -- $spec; mode=$1 pulp=$2 fpu=$3; shift 3
  if [ "$mode" = prove ]; then eng="abc pdr"; depth=""; else eng="smtbmc yices"; depth="depth 40"; fi
  cat > "$WORK/$name.sby" <<SBY
[options]
mode $mode
$depth

[engines]
$eng

[script]
read_slang -f $WORK/rtl.f $KIT/env_1010.sv --top cv32e40p_top -G COREV_PULP=$pulp -G FPU=$fpu $*
prep -top cv32e40p_top
SBY
  start=$(date +%s)
  # One job at a time, lowest CPU priority
  nice -n 19 sby -f "$WORK/$name.sby" > "$WORK/$name.log" 2>&1 || true
  st=$(grep -oE 'DONE \([A-Z]+' "$WORK/$name.log" | tail -1 | cut -d'(' -f2)
  [ "$st" = PASS ] || fail=1
  printf '%-20s %-5s COREV_PULP=%s FPU=%s  %-6s %5ss\n' "$name" "$mode" "$pulp" "$fpu" "${st:-ERROR}" $(( $(date +%s) - start ))
  [ "$mode" = cover ] && grep -oE 'reached cover statement .*u_chk_1010\.[a-z_0-9]+.* step [0-9]+' "$WORK/$name.log" \
    | sed -E 's/.*u_chk_1010\.([a-z_0-9]+).* (step [0-9]+)/    \1 reached at \2/'
done
[ $fail = 0 ] && echo "All jobs PASS (proofs hold, covers reached)." || { echo "Some job did not PASS; see $WORK/<job>.log"; exit 1; }
