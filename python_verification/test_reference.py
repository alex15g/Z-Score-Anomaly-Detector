import unittest

from reference_model import ZScoreReference, int_to_q15_16
from protocol import decode_response, encode_config, encode_sample


class ReferenceModelTests(unittest.TestCase):
    def test_first_n_samples_are_warmup(self):
        model = ZScoreReference(max_window=64)
        values = [10, 20, 30, 40]

        for value in values:
            result = model.process_sample(int_to_q15_16(value), 4, int_to_q15_16(3))
            self.assertTrue(result.warmup)
            self.assertFalse(result.score_valid)
            self.assertFalse(result.is_anomaly)

        self.assertEqual(model.samples, [int_to_q15_16(v) for v in values])

    def test_normal_sample_is_accepted(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        for value in [10, 20, 30, 40]:
            model.process_sample(int_to_q15_16(value), 4, threshold)

        result = model.process_sample(int_to_q15_16(30), 4, threshold)
        self.assertTrue(result.score_valid)
        self.assertFalse(result.is_anomaly)
        self.assertEqual(model.samples, [int_to_q15_16(v) for v in [20, 30, 40, 30]])

    def test_anomaly_is_not_added_to_window(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        for value in [10, 20, 30, 40]:
            model.process_sample(
                int_to_q15_16(value), 4, threshold
            )

        model.process_sample(
            int_to_q15_16(30), 4, threshold
        )

        old_samples = model.samples.copy()
        old_mean = model.mean_raw
        old_m2 = model.m2_raw

        result = model.process_sample(
            int_to_q15_16(100), 4, threshold
        )

        self.assertTrue(result.is_anomaly)
        self.assertEqual(model.samples, old_samples)
        self.assertEqual(model.mean_raw, old_mean)
        self.assertEqual(model.m2_raw, old_m2)

    def test_negative_anomaly(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        for value in [10, 20, 30, 40]:
            model.process_sample(int_to_q15_16(value), 4, threshold)

        result = model.process_sample(int_to_q15_16(-100), 4, threshold)
        self.assertTrue(result.is_anomaly)

    def test_zero_standard_deviation(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        for value in [5, 5, 5, 5]:
            model.process_sample(int_to_q15_16(value), 4, threshold)

        normal = model.process_sample(int_to_q15_16(5), 4, threshold)
        self.assertTrue(normal.stddev_zero)
        self.assertFalse(normal.score_valid)
        self.assertFalse(normal.is_anomaly)

        anomaly = model.process_sample(int_to_q15_16(6), 4, threshold)
        self.assertTrue(anomaly.stddev_zero)
        self.assertTrue(anomaly.is_anomaly)

    def test_changing_window_restarts_warmup(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        for value in [10, 20, 30, 40]:
            model.process_sample(int_to_q15_16(value), 4, threshold)

        result = model.process_sample(int_to_q15_16(12), 5, threshold)
        self.assertTrue(result.warmup)
        self.assertEqual(model.samples, [int_to_q15_16(12)])

    def test_invalid_configuration(self):
        model = ZScoreReference()
        result = model.process_sample(int_to_q15_16(10), 1, int_to_q15_16(3))
        self.assertTrue(result.invalid_config)

    def test_score_equal_to_threshold_is_not_anomaly(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        for value in [-1, 1]:
            model.process_sample(
                int_to_q15_16(value), 2, threshold
            )

        result = model.process_sample(
            int_to_q15_16(3), 2, threshold
        )

        self.assertTrue(result.score_valid)
        self.assertEqual(result.z_score_raw, threshold)
        self.assertFalse(result.is_anomaly)

    def test_fractional_samples_q15_16(self):
        model = ZScoreReference()
        threshold = int(3 * 65536)

        #initializez fereastra cu valori fractionare
        values = [1.5, 2.25, 0.75, 3.125]

        for value in values:
            result = model.process_sample(
                round(value * 65536), 4, threshold
            )
            self.assertTrue(result.warmup)

        #verific un esantion normal
        normal = model.process_sample(
            round(2.5 * 65536), 4, threshold
        )

        self.assertTrue(normal.score_valid)
        self.assertFalse(normal.is_anomaly)
        self.assertEqual(normal.z_score_raw, 44162)

        #verific o anomalie fractionara
        old_samples = model.samples.copy()

        anomaly = model.process_sample(
            round(8.75 * 65536), 4, threshold
        )

        self.assertTrue(anomaly.is_anomaly)
        self.assertEqual(anomaly.z_score_raw, 495451)
        self.assertEqual(model.samples, old_samples)

    def test_reference_matches_vhdl_uart_results(self):
        model = ZScoreReference()
        threshold = int_to_q15_16(3)

        test_vectors = [
            (10, 0, 0x20),
            (20, 0, 0x20),
            (30, 0, 0x20),
            (40, 0, 0x20),
            (30, 29308, 0x02),
            (100, 648774, 0x03),
            (-100, -1204866, 0x03)
        ]

        for sample, expected_z, expected_status in test_vectors:
            result = model.process_sample(
                int_to_q15_16(sample),
                4,
                threshold
            )

            self.assertEqual(
                result.z_score_raw,
                expected_z,
                f"Scor Z incorect pentru esantionul {sample}"
            )

            self.assertEqual(
                result.status,
                expected_status,
                f"Status incorect pentru esantionul {sample}"
            )


class ProtocolTests(unittest.TestCase):
    def test_config_packet(self):
        packet = encode_config(4, int_to_q15_16(3))
        self.assertEqual(packet, bytes([0x43, 0x04, 0x00, 0x00, 0x00, 0x03, 0x00]))

    def test_sample_packet(self):
        packet = encode_sample(int_to_q15_16(10))
        self.assertEqual(packet, bytes([0x53, 0x00, 0x00, 0x0A, 0x00]))

    def test_response_decode(self):
        packet = bytes([0x02, 0x00, 0x00, 0x0A, 0x00, 0x00, 0x00, 0x0A, 0x00])
        response = decode_response(packet)
        self.assertEqual(response.z_score_raw, int_to_q15_16(10))
        self.assertEqual(response.sample_raw, int_to_q15_16(10))
        self.assertTrue(response.score_valid)
        self.assertFalse(response.warmup)


if __name__ == "__main__":
    unittest.main(verbosity=2)
