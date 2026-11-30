# cv32e40p #1010 / PR #1073: open-source formal reproduction

One command reruns the open-source formal results behind
[openhwfoundation/cv32e40p#1073](https://github.com/openhwfoundation/cv32e40p/pull/1073). No licences are needed.

```sh
./run.sh        # quick set, about 15 minutes on one core
./run.sh all    # adds two more jobs, about 30 minutes
```

The script downloads the pinned tools and RTL into `./work`. It runs one job at a time at low CPU priority (`nice -n 19`).
Output of the quick set from a fresh copy (Apple M-series, `nice -n 19`; times vary by machine):

```
nopulp_prove         prove COREV_PULP=0 FPU=0  PASS       4s
pulp_fpu0_cover      cover COREV_PULP=1 FPU=0  PASS       8s
    c_hwloop_state reached at step 7
    c_step_outside_debug reached at step 14
pulp_fpu0_prove      prove COREV_PULP=1 FPU=0  PASS     826s
All jobs PASS (proofs hold, covers reached).
```

## What is pinned

| Item | Version |
| --- | --- |
| RTL | `openhwfoundation/cv32e40p` at `20d85cf148c50be0e96ef9fc27fa2c7133babf0e` (PR #1073 head). Override with `RTL_REF=<sha>`, for example the current `dev`. |
| Tools | [oss-cad-suite 2026-09-11](https://github.com/YosysHQ/oss-cad-suite-build/releases/tag/2026-09-11): Yosys 0.69, SymbiYosys 0.69, yosys-slang. Builds for Linux x64 and macOS. Set `USE_PATH_TOOLS=1` to use your own tools. |
| File list | Generated from upstream's `cv32e40p_fpu_manifest.flist`. Testbench-only files are dropped. |

## Jobs

| Job | Mode | Config | What it shows |
| --- | --- | --- | --- |
| `nopulp_prove` | prove (abc pdr) | COREV_PULP=0 | The hardware-loop state does not exist, so the assertion holds trivially. |
| `pulp_fpu0_cover` | cover (depth 40) | COREV_PULP=1, FPU=0 | Both halves of the property can happen: `DECODE_HWLOOP` is reachable, and so is single-step outside debug mode. The proof is not vacuous. |
| `pulp_fpu0_prove` | prove (abc pdr, unbounded) | COREV_PULP=1, FPU=0 | The assertion holds. |
| `pulp_fpu0_min_prove` | prove | COREV_PULP=1, FPU=0, `MINIMAL_ENV` | The assertion still holds without the "no hardware-loop CSR writes" assumption. |
| `pulp_fpu1_cover` | cover | COREV_PULP=1, FPU=1 | Same covers on the FPU build. |

## Files

- `env_1010.sv`: the environment and the checker.
  - The assumptions are a one-for-one translation of the active assumes in `scripts/formal/src`: no scan; the OBI rules on both buses with the same outstanding counters; no CSR writes to `0xCC0`-`0xCC6`.
  - Reset is held low in cycle 0, as Questa does on its own.
  - The PR property is checked as the equivalent immediate assertion:
    `!((ctrl_fsm_cs == DECODE_HWLOOP) && debug_single_step_i && !debug_mode_q)`.
- `cg_passthrough.sv`: replaces `cv32e40p_clock_gate` with a wire, so the clock is always on.

## Limits

- yosys-slang cannot read the concurrent SVA in `scripts/formal/src`. The property therefore runs as an immediate assertion with the same antecedent and consequent, in the translated environment above. The concurrent SVA text in the PR was checked with Verilator lint only.
- These are not Questa runs.
- The proof uses the pass-through clock gate. With the real clock-gate model, and with FPU=1, the proof did not finish in two hours. No counterexample was found in either case, but neither is proven.
