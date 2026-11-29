from pathlib import Path
import stim
import numpy as np

DATA_DIR = Path(__file__).resolve().parent.parent / "data"
DATA_DIR.mkdir(parents=True, exist_ok=True)

distance = 3 # Distance of the surface code
noise = 0.005 # 0.5% physical error rate
shots = 100000 # Number of independent trials
extractions = 3 # Number of syndrome extractions per shot
seed = 1 # Seed value used for random numbers

# Circuit used for memory experiment
circuit = stim.Circuit.generated(
    "surface_code:rotated_memory_z",
    rounds=extractions,
    distance=distance,
    after_clifford_depolarization=noise,
    after_reset_flip_probability=noise,
    before_measure_flip_probability=noise,
    before_round_data_depolarization=noise,
)

# Pre-compile the circuit before the simulation
sampler = circuit.compile_detector_sampler(seed=seed)

# Run the simulation, extract detection events and ground-truth logical flips.
# dets[i, j] records whether detector j fired (True = unexpected parity, False = expected parity) during shot i.
# obs[i, 0] records whether a logical flip occurred during shot i.
dets, obs = sampler.sample(shots=shots, separate_observables=True)

# Ensure each element in dets is 1 byte.
dets = dets.astype(np.uint8)
# Drop the shot numbers from obs, converting it into a 1D NumPy array containing just the logical flips.
ground_truth = obs[:, 0].astype(np.uint8)

# Get the indices for just the Z-basis detection events
num_z_ancillas = ((distance ** 2) - 1) // 2
coords = circuit.get_detector_coordinates()
z_det_locations = []
z_det_indices = []
for det, (x, y, t) in coords.items():
    if t == 0:
        z_det_locations.append((x, y))
    if (x, y) in z_det_locations:
        z_det_indices.append(det)

# Extract only the Z-basis detection events from dets.
z_det = dets[:, z_det_indices].reshape(shots, extractions + 1, num_z_ancillas)

# Reconstruct syndromes from detection events
syndromes = np.bitwise_xor.accumulate(z_det, axis=1)

# Package each 4-bit syndrome round into one byte
synd_rounds = (
    (syndromes[:, :, 3] << 3) |
    (syndromes[:, :, 2] << 2) |
    (syndromes[:, :, 1] << 1) |
    (syndromes[:, :, 0])
).astype(np.uint8).ravel()

# Export syndromes as a text file for Vivado simulation
with open(DATA_DIR / "syndromes.txt", "w") as f:
    f.writelines(f"{b:08b}\n" for b in synd_rounds)

# Export syndromes as a binary file to store in the Processing System RAM
synd_rounds.tofile(DATA_DIR / "syndromes.bin")

# Export simulation data to be used by the reference decoder and automatic validator
circuit_str = str(circuit)
np.savez(
    DATA_DIR / "sim_data.npz",
    dets=dets,
    z_det=z_det,
    syndromes=syndromes,
    ground_truth=ground_truth,
    circuit_str=circuit_str,
    distance=distance,
    shots=shots,
    extractions=extractions,
    noise=noise,
)