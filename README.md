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
