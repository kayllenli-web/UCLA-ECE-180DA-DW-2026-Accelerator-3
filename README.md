# Group 3 CNN Accelerator

Four-lane CNN accelerator for ECE 180DA/DW. Four neighboring output positions
share one filter weight per MAC issue.

## Requirements

- Verilator 5.x
- GNU Make
- C++20 compiler, such as G++ 11+
- Python 3

Run commands from Linux or WSL.

## Setup and test

```bash
cd OoOFinalProject-Files
python3 tb/run_tests.py --lint
python3 tb/run_tests.py
```

The runner stops at the first failure. Build products are written to `build/`;
logs are written to `test_results/`.

## Results

```bash
cd OoOFinalProject-Files
python3 tb/run_tests.py acc_top --lint
python3 tb/run_tests.py acc_top
```

The passing run prints:

```text
tb_acc_top: E2E cycles=94041
tb_accelerator_top: PASS full dataflow and CSR completion
```

| Test | Result |
| --- | ---: |
| Full synthetic inference (`tb_acc_top`) | 94,041 cycles |

The cycle count includes loading, Conv1/Pool1, Conv2/Pool2, FC/argmax, result
writes, and CSR completion. It is a functional simulation result, not an FPGA
timing claim.

To reproduce the controller-stage timing and test two consecutive jobs without
resetting the accelerator, run these commands from `OoOFinalProject-Files`:

```bash
python3 tb/run_tests.py acc_report_timing --lint
python3 tb/run_tests.py acc_report_timing
```

The timing test checks that both jobs write the same ten logits, prediction,
and completion marker. Matching results across runs checks repeatability; it
does not compare those values with an independent CNN reference. Stage counts
depend on the synthetic memory responder and the controller-state boundaries.

## Known limitations

- The top-level tests do not compare the final logits or prediction with an
  independent CNN reference. The older golden-vector testbench uses different
  interfaces and is not included in the current test runner.
- The actual backend, memory subsystem, and accelerator have not been tested
  together. Compatibility with the course's two-port image-memory description
  remains unverified.
- The accelerator writes results to local storage, but the top-level interface
  does not expose a processor result-read port or a separate busy output. The
  result-store error output is not connected to the controller.
- The available simulation results do not establish FPGA resource use,
  frequency, or timing.
