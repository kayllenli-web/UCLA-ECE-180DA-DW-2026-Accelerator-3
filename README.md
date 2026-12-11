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

To compare all ten logits, the predicted class, and the completion marker
against the six supplied vectors in `tb/vectors`:

```bash
python3 tb/run_tests.py acc_vectors --lint
python3 tb/run_tests.py acc_vectors
```

The Conv2 weights in these vectors use `[output channel][kernel row][kernel
column][input channel]` order. The FC weights use height-width-channel flattened
inputs; Pool2 activations are stored channel-first internally. The accelerator
translates between those layouts when reading an FC activation.

## Known limitations

- These tests exercise the six supplied reference vectors and other directed
  scenarios; they do not prove correctness for all inputs or final course tests.
- The actual backend, memory subsystem, and accelerator have not been tested
  together. The final test interface and compatibility with the course's
  two-port image-memory description remain to be confirmed.
- Results are stored locally; the top-level interface has no processor-facing
  result-read port or separate busy output. The result-store error output is not
  connected to the controller.
- Simulation results do not establish FPGA resource use, frequency, or timing.
