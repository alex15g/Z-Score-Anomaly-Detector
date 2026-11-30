from reference_model import ZScoreReference, int_to_q15_16


model = ZScoreReference(max_window=64)
window_size = 4
threshold_raw = int_to_q15_16(3)
test_samples = [10, 20, 30, 40, 30, 100, -100]

print("Testare referinta software Z-Score")
print("N = 4, T = 3.0")
print("-" * 65)

for value in test_samples:
    sample_raw = int_to_q15_16(value)
    result = model.process_sample(sample_raw, window_size, threshold_raw)

    if result.warmup:
        decision = "WARMUP"
    elif result.invalid_config:
        decision = "CONFIG INVALIDA"
    elif result.is_anomaly:
        decision = "ANOMALIE"
    else:
        decision = "NORMAL"

    if result.score_valid:
        z_text = f"{result.z_score:.5f}"
    else:
        z_text = "nedefinit"

    print(
        f"x={value:>6} | z={z_text:>12} | "
        f"decizie={decision:<15} | status=0x{result.status:02X}"
    )

print("-" * 65)
print("Esantioane pastrate in fereastra:", [v // 65536 for v in model.samples])
