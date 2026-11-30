from dataclasses import dataclass
from math import isqrt


FRAC_BITS = 16
SCALE = 1 << FRAC_BITS
MIN_INT32 = -(1 << 31)
MAX_INT32 = (1 << 31) - 1
MAX_INT64 = (1 << 63) - 1


@dataclass
class DetectionResult:
    sample_raw: int
    z_score_raw: int
    status: int

    @property
    def is_anomaly(self) -> bool:
        return bool(self.status & (1 << 0))

    @property
    def score_valid(self) -> bool:
        return bool(self.status & (1 << 1))

    @property
    def stddev_zero(self) -> bool:
        return bool(self.status & (1 << 2))

    @property
    def overflow(self) -> bool:
        return bool(self.status & (1 << 3))

    @property
    def invalid_config(self) -> bool:
        return bool(self.status & (1 << 4))

    @property
    def warmup(self) -> bool:
        return bool(self.status & (1 << 5))

    @property
    def z_score(self) -> float:
        return self.z_score_raw / SCALE

    @property
    def sample(self) -> float:
        return self.sample_raw / SCALE


def trunc_div(numerator: int, denominator: int) -> int:
    """Impartire intreaga cu trunchiere spre zero, ca in VHDL."""
    if denominator == 0:
        raise ZeroDivisionError("impartire la zero")

    quotient = abs(numerator) // abs(denominator)
    if (numerator < 0) != (denominator < 0):
        return -quotient
    return quotient


def clamp_signed32(value: int) -> int:
    if value > MAX_INT32:
        return MAX_INT32
    if value < MIN_INT32:
        return MIN_INT32
    return value


def clamp_m2(value: int) -> int:
    #M2 trebuie sa fie nenegativ si sa incapa pe 64 de biti
    if value < 0:
        return 0
    if value > MAX_INT64:
        return MAX_INT64
    return value


def int_to_q15_16(value: int) -> int:
    raw = value * SCALE
    if raw < MIN_INT32 or raw > MAX_INT32:
        raise ValueError("valoarea nu incape in Q15.16")
    return raw


def q15_16_to_float(raw: int) -> float:
    return raw / SCALE


class ZScoreReference:
    """Model software cu aceleasi reguli fixed-point ca implementarea VHDL."""

    def __init__(self, max_window: int = 64):
        if max_window < 2 or max_window > 65535:
            raise ValueError("max_window trebuie sa fie intre 2 si 65535")

        self.max_window = max_window
        self.active_window = 0
        self.samples: list[int] = []
        self.mean_raw = 0
        self.m2_raw = 0

    def reset(self) -> None:
        self.active_window = 0
        self.samples.clear()
        self.mean_raw = 0
        self.m2_raw = 0

    def _update_warmup(self, sample_raw: int) -> None:
        #actualizez media si M2 cat timp fereastra se umple
        old_count = len(self.samples)
        if old_count == 0:
            self.samples = [sample_raw]
            self.mean_raw = sample_raw
            self.m2_raw = 0
            return

        delta = sample_raw - self.mean_raw
        mean_step = trunc_div(delta, old_count + 1)
        new_mean = clamp_signed32(self.mean_raw + mean_step)
        delta2 = sample_raw - new_mean
        new_m2 = clamp_m2(self.m2_raw + delta * delta2)

        self.samples.append(sample_raw)
        self.mean_raw = new_mean
        self.m2_raw = new_m2

    def _make_candidate(self, sample_raw: int) -> tuple[int, int, list[int]]:
        #calculez separat statisticile candidate pentru fereastra plina
        old_count = len(self.samples)
        old_sample = self.samples[0]

        remove_delta = old_sample - self.mean_raw
        remove_step = trunc_div(remove_delta, old_count - 1)
        mean_removed = clamp_signed32(self.mean_raw - remove_step)

        remove_delta2 = old_sample - mean_removed
        m2_removed = clamp_m2(self.m2_raw - remove_delta * remove_delta2)

        add_delta = sample_raw - mean_removed
        add_step = trunc_div(add_delta, old_count)
        new_mean = clamp_signed32(mean_removed + add_step)

        add_delta2 = sample_raw - new_mean
        new_m2 = clamp_m2(m2_removed + add_delta * add_delta2)

        new_samples = self.samples[1:] + [sample_raw]
        return new_mean, new_m2, new_samples

    @staticmethod
    def _calculate_variance(m2_raw: int, count: int) -> int:
        #impart M2 la numarul de esantioane si convertesc Q31.32 in Q15.16
        if count <= 0:
            return 0

        quotient = m2_raw // count
        if (quotient >> 47) != 0:
            return MAX_INT32

        return (quotient >> 16) & 0xFFFFFFFF

    @staticmethod
    def _calculate_stddev(variance_raw: int) -> int:
        #calculez radacina patrata intreaga, fara rotunjire
        return isqrt(variance_raw << 16)

    @staticmethod
    def _calculate_z_score(delta_raw: int, stddev_raw: int) -> tuple[int, bool]:
        #impart delta la abaterea standard si trunchiez spre zero
        if stddev_raw == 0:
            return 0, False

        negative = delta_raw < 0
        magnitude = (abs(delta_raw) << 16) // stddev_raw
        limit = 1 << 31 if negative else MAX_INT32

        if magnitude > limit:
            if negative:
                return MIN_INT32, True
            return MAX_INT32, True

        if negative:
            return -magnitude, False
        return magnitude, False

    def process_sample(self, sample_raw: int, window_size: int, threshold_raw: int) -> DetectionResult:
        if sample_raw < MIN_INT32 or sample_raw > MAX_INT32:
            raise ValueError("sample_raw trebuie sa fie un int32 semnat")

        if threshold_raw < MIN_INT32 or threshold_raw > MAX_INT32:
            raise ValueError("threshold_raw trebuie sa fie un int32 semnat")

        #verific configuratia inainte sa procesez esantionul
        if window_size < 2 or window_size > self.max_window or threshold_raw < 0:
            return DetectionResult(sample_raw, 0, 1 << 4)

        #la schimbarea lui N pornesc o fereastra noua
        if window_size != self.active_window:
            self.active_window = window_size
            self.samples = [sample_raw]
            self.mean_raw = sample_raw
            self.m2_raw = 0
            return DetectionResult(sample_raw, 0, 1 << 5)

        #primele N esantioane sunt folosite doar pentru initializare
        if len(self.samples) < window_size:
            self._update_warmup(sample_raw)
            return DetectionResult(sample_raw, 0, 1 << 5)

        #folosesc statisticile de dinaintea esantionului curent
        delta_raw = sample_raw - self.mean_raw

        #verific daca diferenta incape in 32 de biti signed
        if delta_raw < MIN_INT32 or delta_raw > MAX_INT32:
            return DetectionResult(sample_raw, 0, (1 << 0) | (1 << 3))

        variance_raw = self._calculate_variance(self.m2_raw, len(self.samples))
        stddev_raw = self._calculate_stddev(variance_raw)

        if stddev_raw == 0:
            is_anomaly = sample_raw != self.mean_raw
            status = (1 << 2) | (1 << 0 if is_anomaly else 0)
            result = DetectionResult(sample_raw, 0, status)
        else:
            z_raw, z_overflow = self._calculate_z_score(delta_raw, stddev_raw)
            if z_overflow:
                result = DetectionResult(sample_raw, z_raw, (1 << 0) | (1 << 3))
            else:
                is_anomaly = abs(z_raw) > threshold_raw
                status = (1 << 1) | (1 << 0 if is_anomaly else 0)
                result = DetectionResult(sample_raw, z_raw, status)

        #adaug esantionul doar daca nu a fost detectata o anomalie
        if not result.is_anomaly:
            new_mean, new_m2, new_samples = self._make_candidate(sample_raw)
            self.mean_raw = new_mean
            self.m2_raw = new_m2
            self.samples = new_samples

        return result
