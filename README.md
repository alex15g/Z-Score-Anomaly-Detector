# Z-Score Anomaly Detector on FPGA

**An online, fixed-point anomaly detector implemented in VHDL for a Basys 3 FPGA, with a streaming AXI4-Stream core and a UART link to a Python host.**

![VHDL](https://img.shields.io/badge/HDL-VHDL-6f42c1)
![Vivado](https://img.shields.io/badge/Vivado-2022.2-orange)
![Python](https://img.shields.io/badge/Python-3.12-blue)
![FPGA](https://img.shields.io/badge/FPGA-Artix--7-00599C)
![Interface](https://img.shields.io/badge/Interface-UART%20%7C%20AXI4--Stream-008080)

> All measurements below are historical results from the project report and saved test artifacts. They were not rerun while preparing this README.

## 1. Project Overview

This project detects outliers in a stream of signed samples by comparing each sample with statistics maintained over a configurable sliding window. The hardware calculates a Z-score using fixed-point arithmetic, classifies the sample against a configurable threshold, and reports the result to a PC over UART.

The documented target is a Digilent Basys 3 with an Artix-7 XC7A35T FPGA. The Vivado project targets part xc7a35tcpg236-1, uses a 100 MHz clock, and configures UART for 115200 baud. The synthesis top in the project is sliding_zscore_uart_top.

## 2. Key Features

- Streaming Z-score classification using the strict rule |z| > T.
- Configurable sliding window with a circular sample buffer.
- Incremental Welford statistics with transactional candidate updates.
- Signed Q15.16 samples/results and a 64-bit Q31.32 M2 accumulator.
- Iterative variance, square-root, and signed restoring-division engines.
- AXI4-Stream handshaking with backpressure handling.
- UART RX/TX, synchronous FIFOs, command parser, and 9-byte result serializer.
- Python reference model, unit tests, serial utilities, and saved FPGA comparison results.

## 3. Project Gallery

These are individual figures and report captures extracted from the project PDF. Captions identify the source PDF page. The supplied PDF contains no embedded Basys 3 board photograph, so no substitute image is used.

| System and RTL | Verification |
|---|---|
| ![System block diagram](assets/system_architecture.png)<br><sub><em>System block diagram showing the PC, UART/FIFO path, detector core, and response path. PDF page 13 (printed page 12).</em></sub> | ![Automated hardware test report, first page](assets/hardware_test_report_1.png)<br><sub><em>First portion of the automated Basys 3 test report. PDF page 42 (printed page 41).</em></sub> |
| ![Vivado module hierarchy](assets/vivado_hierarchy.png)<br><sub><em>Vivado hierarchy for the UART top and selected Radix-4 variance wrapper. PDF page 22 (printed page 21).</em></sub> | ![Automated hardware test report, continuation](assets/hardware_test_report_2.png)<br><sub><em>Continuation of the hardware report with scenario outcomes. PDF page 43 (printed page 42).</em></sub> |
| ![RTL schematic](assets/rtl_schematic.png)<br><sub><em>RTL schematic of the integrated sliding_zscore_uart_top. PDF page 22 (printed page 21).</em></sub> | ![Automated hardware results plot](assets/automated_hardware_results.png)<br><sub><em>Sample and Z-score plots for the saved FPGA/reference comparisons. PDF page 46 (printed page 45).</em></sub> |
| ![Single sample sequence results](assets/sample_sequence_results.png)<br><sub><em>Ten-sample sequence showing warm-up, normal samples, and an anomaly. PDF page 45 (printed page 44).</em></sub> | ![Throughput and latency evidence](assets/throughput_latency_report.png)<br><sub><em>Vivado testbench output used for core throughput and latency measurements. PDF page 47 (printed page 46).</em></sub> |
| ![FPGA resource utilization](assets/fpga_resource_utilization.png)<br><sub><em>Vivado Artix-7 utilization report. PDF page 48 (printed page 47).</em></sub> | ![Vivado timing analysis](assets/timing_analysis.png)<br><sub><em>Vivado Timing Summary after implementation. PDF page 50 (printed page 49).</em></sub> |

## 4. System Architecture

The host configures the window and threshold, then sends samples. The parser converts UART command bytes into a sample and transfers it to the detector core. The response travels through the serializer and TX path.

```mermaid
flowchart LR
    PC["PC / Python host"] -->|UART 8N1| RX["UART RX"]
    RX --> RXF["RX FIFO"]
    RXF --> P["Command Parser FSM"]
    P -->|sample + config| AXIS["AXI4-Stream input"]
    AXIS --> CORE["Z-Score detector core"]
    CORE -->|72-bit result| SER["Result Serializer FSM"]
    SER --> TXF["TX FIFO"]
    TXF --> TX["UART TX"]
    TX -->|UART 8N1| PC
```

The internal stream uses TVALID/TREADY handshakes. When downstream logic applies backpressure, the wrapper holds its output data and valid signal until transfer acceptance.

## 5. Z-Score Detection Algorithm

For sample x, window mean μ, and standard deviation σ, the detector computes:

<p align="center"><code>z = (x - μ) / σ</code></p>

A sample is anomalous only when |z| > T; equality with the threshold is not an anomaly. During initialization, the first N samples fill the window and are marked as warm-up. Classification starts with the next sample and uses the committed statistics for the current window.

If standard deviation is zero, the score is marked invalid and handled as a special case. Overflow and invalid configuration are also reported through status bits.

## 6. Sliding Window and Welford Algorithm

Welford updates the mean and sum of squared deviations M2 incrementally, without rescanning the full window. A circular buffer retains the samples needed to remove the oldest value when the window is full.

Each update is transactional:

1. The engine calculates candidate statistics and a candidate buffer update while preserving committed state.
2. The detector evaluates the sample against the current committed statistics.
3. For warm-up or a normal sample, the wrapper asserts commit; the candidate mean, M2, count, and buffer update become current.
4. For an anomaly, the wrapper asserts abort_update; the candidate and buffer write are discarded, so the anomaly does not affect future statistics.

Changing the window size starts a fresh window and warm-up sequence.

```mermaid
flowchart TD
    A["Accept sample"] --> B["Snapshot committed statistics"]
    B --> C["Prepare candidate sliding-window update"]
    B --> D["Calculate variance and Z-score from current statistics"]
    C --> E{"Classification"}
    D --> E
    E -->|Warm-up or normal| F["Commit candidate state"]
    E -->|Anomaly| G["Abort candidate state"]
    F --> H["Emit 72-bit result"]
    G --> H
```

## 7. Hardware Architecture

| Block | Responsibility |
|---|---|
| sliding_zscore_uart_top | Synthesis top; UART command parsing, stream connection, response serialization, and reset integration. |
| uart_rx / uart_tx | 8N1 serial byte reception and transmission. |
| sync_fifo | Synchronous RX and TX buffering; the UART path uses 64-entry byte FIFOs. |
| sliding_zscore_axi_wrapper_parallel_radix4 | Coordinates window statistics, variance, Z-score calculation, status, and AXI4-Stream handshakes. |
| sliding_welford_engine_txn | Sliding-window mean and M2 update with explicit commit/abort controls. |
| variance_engine_radix4 | Population variance M2 / count; unsigned restoring division consumes two dividend bits per iteration, then converts Q31.32 to Q15.16 with truncation/saturation. |
| stddev_engine | Iterative digit-by-digit square root; the implementation processes bit pairs over 24 iterations and returns Q15.16. |
| z_score_engine + restoring_division_32bit | Calculates the signed fixed-point Z-score and compares its magnitude with the threshold. |

The selected source archive places the `sliding_welford_engine_txn` entity and architecture inside `sliding_zscore_axi_wrapper_parallel_radix4_zdiv.vhd`. Keep this file intact: the top-level wrapper instantiates that entity. The filename/entity naming difference is intentional in the supplied project; this repository does not split or rename it.

## 8. FPGA Implementation

| Item | Documented configuration |
|---|---|
| FPGA board | Digilent Basys 3 |
| FPGA device | Artix-7 XC7A35T, part xc7a35tcpg236-1 |
| Vivado | 2022.2 |
| System clock | 100 MHz |
| UART | 115200 baud, 8 data bits, no parity, 1 stop bit |
| Window range | N = 2..64 in the integrated wrapper |
| Reset defaults | N = 16, T = 3.0 |

Open [vivado/Z-Score.xpr](vivado/Z-Score.xpr) in Vivado. `basys3_constraints.xdc` is the active constraint file for the documented Basys 3 target. `nexys_a7_uart_constraints.xdc` is retained in the original project tree but is disabled in the XPR (`UserDisabled=1`); it is not an active constraint for this Basys 3 configuration. Historical utilization and timing results are for the Basys 3 design.

## 9. Fixed-Point Representation

| Quantity | Representation | Use |
|---|---|---|
| Input sample, mean, threshold, standard deviation, Z-score | Signed 32-bit Q15.16 | External values and principal datapath results. |
| Welford M2 accumulator | Signed 64-bit Q31.32 | Accumulates products of Q15.16 deviations with additional fractional precision. |
| Variance output | Non-negative Q15.16 in a 32-bit vector | Population variance supplied to the square-root engine. |

The variance engine truncates fractional bits when converting its Q31.32 quotient to Q15.16 and saturates values that do not fit. Fixed-point arithmetic has finite range and quantization error.

## 10. UART Communication Protocol

All multi-byte values are little-endian. UART uses 115200 baud, 8N1.

| Direction | Packet | Fields |
|---|---|---|
| PC → FPGA | Configure, 7 bytes | C + unsigned N (2 bytes) + signed Q15.16 threshold T (4 bytes). |
| PC → FPGA | Sample, 5 bytes | S + signed Q15.16 sample (4 bytes). |
| FPGA → PC | Response, 9 bytes | Status (1 byte) + signed Q15.16 Z-score (4 bytes) + echoed sample (4 bytes). |

Status bits in the first response byte:

| Bit | Meaning |
|---:|---|
| 0 | Anomaly |
| 1 | Z-score valid |
| 2 | Standard deviation is zero |
| 3 | Overflow |
| 4 | Invalid window/threshold configuration |
| 5 | Warm-up sample |
| 7:6 | Reserved, zero |

## 11. Verification and Testing

The report documents XSim functional simulations and physical Basys 3 testing. The following testbench counts and coverage are stated in the project report.

| Testbench | Reported cases | Coverage |
|---|---:|---|
| variance_engine_radix4_tb | 7 | Variance, Radix-4 division, overflow saturation. |
| stddev_engine_tb | 6 | Square-root result and precision. |
| z_score_engine_tb | 8 | Positive/negative anomalies, threshold equality, fractional values, zero standard deviation, overflow. |
| tb_restoring_division_32bit | 25 | Signed division, remainder, overflow, division by zero. |
| sliding_zscore_axi_wrapper_parallel_radix4_tb | 16 | Warm-up, classification, commit/abort, reconfiguration, backpressure. |
| sliding_zscore_uart_top_tb | 7 | UART-to-core-to-UART end-to-end integration. |
| sliding_zscore_parallel_radix4_throughput_tb | — | Core acceptance interval, throughput, and latency simulation. |

### Recorded physical hardware results

The saved report describes a Basys 3 UART run dated 2026-11-16. It records 45/45 directed scenarios passed, 100 pseudo-random probes with seed 20261112, 553 FPGA/reference comparison rows passed, and zero mismatches. The CSV includes setup transactions.

Seven saved manual-session CSVs contain 114 rows marked PASS. A separate saved comparison CSV contains 10 passing rows. These are historical results; no FPGA test was run while updating this README.

### Python software verification

test_reference.py contains unit tests for the fixed-point reference model and packet encoding/decoding. No saved unit-test execution log was present, so this repository does not claim a recorded unittest pass count. Stored FPGA comparison CSVs are reported separately above.

## 12. Performance Results

The AXI4-Stream throughput test is a **Vivado simulation**, not a measurement of the UART-connected end-to-end system.

| Measurement | Recorded value |
|---|---:|
| Accepted samples / received results | 20 / 20 |
| Mean interval between accepted samples | 101.6842 clock cycles |
| Maximum interval between accepted samples | 120 clock cycles |
| Mean latency | 101.6 clock cycles |
| Maximum latency | 119 clock cycles |
| Estimated core throughput at 100 MHz | ~983,400 samples/s |
| Initiation interval | Greater than 1 cycle |

At 100 MHz, the mean acceptance interval corresponds to about 1.016842 μs per sample. This is core simulation throughput; UART baud rate and host interaction limit practical PC-to-FPGA throughput.

## 13. FPGA Resource Utilization

Historical Vivado implementation results for the Artix-7 XC7A35T:

| Resource | Used | Available | Utilization |
|---|---:|---:|---:|
| LUT | 2,916 | 20,800 | 14.0% |
| Flip-flops | 4,056 | 41,600 | 9.8% |
| Slice | 1,769 | 8,150 | 21.7% |
| DSP | 4 | 90 | 4.4% |
| LUTRAM | 24 | 9,600 | 0.25% |
| IOB | 4 | 106 | 3.8% |

These values are copied from the project report; no synthesis or implementation run was performed for this README update.

## 14. Timing Analysis

The report records this post-implementation Timing Summary:

| Metric | Value | Interpretation |
|---|---:|---|
| WNS | +0.564 ns | Setup slack for constrained paths. |
| TNS | 0 ns | No cumulative setup violations reported. |
| WHS | +0.041 ns | Hold slack for constrained paths. |
| THS | 0 ns | No cumulative hold violations reported. |
| WPWS | +3.750 ns | Pulse-width slack. |

**Constraint caveat:** the report also identifies unconstrained timing paths associated with reset and UART output. Those paths are not included in the slack values above, so positive slack applies only to analyzed constrained paths. The report notes remaining DPOP recommendations; these are not, by themselves, timing violations.

## 15. Repository Structure

The Vivado tree preserves the paths used by the supplied XPR. It contains the 10 design VHDL files, all 7 project testbenches, both XDC files, and the single referenced synthesis checkpoint. The checkpoint is retained because the XPR marks it `AutoDcp=1` and uses it in synthesis and implementation. Other generated runs, caches, and temporary Vivado files are excluded. The project targets `sliding_zscore_uart_top`; the Basys 3 XDC is active, and the Nexys A7 XDC remains disabled as recorded in the XPR.

```text
.
├── README.md
├── .gitignore
├── assets/                         # Figures extracted from the project PDF
├── docs/
│   └── Proiect Detectie Hardware Anomalii.pdf
├── vivado/
│   ├── Z-Score.xpr
│   ├── archive_project_summary.txt
│   └── Z-Score.srcs/
│       ├── constrs_1/
│       │   ├── imports/sliding_uart_package/nexys_a7_uart_constraints.xdc
│       │   └── new/basys3_constraints.xdc
│       ├── sim_1/                  # All 7 supplied testbenches
│       ├── sources_1/              # All 10 supplied design VHDL files
│       └── utils_1/imports/synth_1/shift_and_add_mult_32bit.dcp
└── python_verification/
    ├── reference_model.py
    ├── protocol.py
    ├── test_reference.py
    ├── run_hardware_tests.py
    └── results/                    # Preserved CSV, TXT, and PNG evidence
```
## 16. Requirements and Setup

- Xilinx Vivado 2022.2 for the documented project and XSim simulations.
- Python 3.12 for the documented setup commands.
- pyserial from python_verification/requirements.txt for serial tools and hardware communication.
- A Basys 3 programmed with a Vivado-generated bitstream for physical UART tests.
- matplotlib is an optional extra required only by plot_results.py; it is not listed in the current requirements.txt.

Create and activate a Python environment from the repository root:

```powershell
cd python_verification
py -3.12 -m venv .venv
./.venv/Scripts/Activate.ps1
python -m pip install -r requirements.txt
```

Install the optional plotting dependency only if regenerating graphs:

```powershell
python -m pip install matplotlib
```

## 17. Running the Python Verification

Run the software-only unit tests and demonstration:

```powershell
python -m unittest -v
python offline_demo.py
```

List serial ports:

```powershell
python list_ports.py
```

Compare the fixed sample sequence using only the software model (MODEL_ONLY), or against a connected board:

```powershell
python compare_results.py --dry-run
python compare_results.py --port COM5 --window 4 --threshold 3.0
```

Run the directed and pseudo-random suite in software-only mode, or on a board. The hardware run prompts for a Basys 3 reset before starting:

```powershell
python run_hardware_tests.py --dry-run
python run_hardware_tests.py --port COM11 --random-count 100 --seed 20261112
```

For interactive samples and configuration changes:

```powershell
python manual_hardware_test.py --port COM11 --window 4 --threshold 3.0
```

Generate a graph from a saved CSV (requires optional matplotlib):

```powershell
python plot_results.py --csv results/hardware_test_results.csv --output results/hardware_test_results_reproduced.png --tests-only --no-show
```

The simple host demo sends its built-in sample sequence to the selected COM port:

```powershell
python uart_host_demo.py COM5
```

The automation and comparison scripts write to fixed files in results/; a new run can replace saved historical CSV/TXT reports. Back up those files first if you want to preserve both the archived evidence and a new run. Manual-test CSVs use timestamped filenames.

### Script map

| Script | Purpose |
|---|---|
| reference_model.py | Integer/fixed-point software reference for the sliding-window detector. |
| protocol.py | UART configuration/sample packet encoding and response decoding. |
| uart_communication.py | Reusable serial client used by the comparison script. |
| test_reference.py | Unit tests for the reference behavior and protocol handling. |
| offline_demo.py | Runs a short fixed sequence through the software model. |
| list_ports.py | Lists serial ports detected by pyserial. |
| compare_results.py | Compares a fixed 10-sample sequence with the Python model or FPGA and saves a CSV. |
| run_hardware_tests.py | Runs 45 directed scenarios and a configurable pseudo-random sequence; saves CSV/TXT reports. |
| manual_hardware_test.py | Interactive Basys 3 sample/configuration session; saves a timestamped CSV. |
| plot_results.py | Produces sample-classification and Z-score plots from a results CSV. |
| uart_host_demo.py | Minimal UART host demo with a built-in sample sequence. |

## 18. Limitations and Future Improvements

- The measured AXI core does not achieve II = 1; sequential Welford dependencies and iterative arithmetic determine the measured acceptance interval.
- UART is much slower than the internal AXI datapath and limits end-to-end PC-to-FPGA throughput.
- Q15.16 has finite range and quantization; saturation/overflow handling is present, but fixed-point rounding remains a precision trade-off.
- The reported timing summary excludes unconstrained reset and UART-output paths. Add and review appropriate interface constraints for a complete timing characterization.
- Hardware validation covers the recorded directed and pseudo-random scenarios, not every possible input or configuration.
- Both board constraint sets and a separate Radix-4 Z-score divider experiment are included; confirm the board and active design variant before rebuilding.

The original project report is preserved at [docs/Proiect Detectie Hardware Anomalii.pdf](docs/Proiect%20Detectie%20Hardware%20Anomalii.pdf).
