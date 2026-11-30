## Running the simulation:

### Prerequisites
* **Python 3.10+** with `stim`, `pymatching`, and `numpy`
* **Xilinx Vivado 2024.1** (targeting Zynq UltraScale+ `xczu7ev-ffvc1156-2-e`)

---

### 1. Generate Syndromes, PyMatching Baseline & BRAM LUT

Run the quantum circuit simulation (`d = 3` rotated surface code, `p = 0.005`, `100,000` shots), compute the MWPM software baseline, and precompute the 16-bit BRAM lookup table (`data/lut_corrections.coe`):

```bash
python python/stim_circuit.py
python python/reference_decoder.py
python python/lut_precomputation.py
```

---

### 2. Build the Vivado Project

Recreate FPGA-QEC-Decoding.xpr and the Zynq UltraScale+ Block Design

```powershell
cd vivado/build
vivado -mode batch -source vivado/build_project.tcl
```

---

### 3. Run RTL Behavioral Simulation (XSim)

Stage `data/syndromes.txt` into XSim, simulate `tb_decoder_top` across all `100,000` shots, and export `data/fpga_sim_preds.txt`:

```bash
vivado -mode batch -source vivado/run_sim.tcl
```

---

### 4. Validate FPGA Predictions & Latency

Compare the Vivado RTL simulation output against ground-truth logical flips and PyMatching CPU timings (writes `data/validation_report.json`):

```bash
cd ../..
python pynq/validate_predictions.py
```