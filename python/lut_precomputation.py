from pathlib import Path
import stim
import pymatching
import numpy as np

DATA_DIR = Path(__file__).resolve().parent.parent / "data"
DATA_DIR.mkdir(parents=True, exist_ok=True)

window_rounds = 4  # Full shot depth (3 syndrome extractions + 1 final readout)

# Load data from the quantum circuit simulation
sim_data = np.load(DATA_DIR / "sim_data.npz")
distance = int(sim_data["distance"]) if "distance" in sim_data else 3
noise = float(sim_data["noise"])

circuit_lut = stim.Circuit(str(sim_data["circuit_str"]))
num_z_ancillas = ((distance ** 2) - 1) // 2  # 4 Z ancillas

# Match stim_circuit.py's exact Z-detector selection and ancilla ordering
coords = circuit_lut.get_detector_coordinates()
z_det_locations = []
z_det_indices = []
for det, (x, y, t) in coords.items():
    if t == 0:
        z_det_locations.append((x, y))
    if (x, y) in z_det_locations:
        z_det_indices.append(det)

window_bits = window_rounds * num_z_ancillas  # 16 bits
lut_addr_max = 2 ** window_bits               # 65,536 entries
assert len(z_det_indices) == window_bits, f"Expected {window_bits} Z detectors, got {len(z_det_indices)}"

lut_addr = np.arange(lut_addr_max, dtype=np.uint32)

# Map each (round, ancilla) pair to its 16-bit LUT address:
# [3:0] = Round 0, [7:4] = Round 1, [11:8] = Round 2, [15:12] = Round 3
z_patterns = np.zeros((lut_addr_max, window_rounds, num_z_ancillas), dtype=np.uint8)
for rnd in range(window_rounds):
    for ancilla in range(num_z_ancillas):
        z_patterns[:, rnd, ancilla] = (lut_addr >> (num_z_ancillas * rnd + ancilla)) & 1

dets = np.zeros((lut_addr_max, circuit_lut.num_detectors), dtype=np.uint8)
dets[:, z_det_indices] = z_patterns.reshape(lut_addr_max, window_bits)

dem = circuit_lut.detector_error_model(decompose_errors=True)
matcher = pymatching.Matching.from_detector_error_model(dem)
lut_table = matcher.decode_batch(dets)[:, 0].astype(np.uint8)

# Verify expected hardware LER on sim_data.npz before exporting .coe
z_det_sim = sim_data["z_det"]
shot_addrs = np.zeros(len(z_det_sim), dtype=np.uint32)
for rnd in range(window_rounds):
    for ancilla in range(num_z_ancillas):
        shot_addrs |= z_det_sim[:, rnd, ancilla].astype(np.uint32) << (num_z_ancillas * rnd + ancilla)
expected_ler = float(np.mean(lut_table[shot_addrs] != sim_data["ground_truth"]))

with open(DATA_DIR / "lut_corrections.coe", "w") as f:
    f.write("memory_initialization_radix=2;\n")
    f.write("memory_initialization_vector=\n")
    for i, bit in enumerate(lut_table):
        sep = ";" if i == (lut_addr_max - 1) else ","
        f.write(f"{bit}{sep}\n")

np.savetxt(DATA_DIR / "lut_corrections.mem", lut_table, fmt="%d")
np.save(DATA_DIR / "lut_table.npy", lut_table)
print(f"Exported {lut_addr_max}-entry LUT | Expected FPGA LER: {expected_ler:.4%}")