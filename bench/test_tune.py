import unittest
from pathlib import Path
from tune import NAMES, select, winners, SEPARATOR


def measurements(ratios):
    return [dict(name=name, order=("ab", "ba")[i % 2], sample=i + 1,
                 calls=1, asm_ns=100, baseline_ns=b)
            for name in NAMES for i, b in enumerate(ratios)]


class TestTune(unittest.TestCase):
    def test_thresholds(self):
        self.assertFalse(winners(measurements([101] * 10)))
        self.assertFalse(winners(measurements([110] * 7 + [95] * 3)))
        self.assertEqual(winners(measurements([102] * 8 + [95] * 2)), set(NAMES))

    def test_bad_pair(self):
        for field, value in (("order", "ba"), ("sample", 2), ("asm_ns", 0)):
            rows = measurements([105] * 10)
            rows[0][field] = value
            with self.assertRaises(ValueError):
                winners(rows)
        with self.assertRaises(ValueError):
            winners(measurements([105] * 9))

    def test_complete_routines(self):
        for base, candidate in (("arm64_base", "arm64"), ("x86_64", "x86_vex")):
            a, b = (Path(f"asm/{name}.S").read_text() for name in (base, candidate))
            self.assertEqual(select(a, b, set()), a)
            self.assertEqual(select(a, b, set(NAMES)), b)
            for i, name in enumerate(NAMES, 1):
                expected = a.split(SEPARATOR)
                expected[i] = b.split(SEPARATOR)[i]
                self.assertEqual(select(a, b, {name}), SEPARATOR.join(expected))
            with self.assertRaises(ValueError):
                select(a, b.replace("Lareion_rc0:", "bad:"), set())
            with self.assertRaises(ValueError):
                select(a, b.replace("SYM(areion256)", "bad"), set())


if __name__ == "__main__":
    unittest.main()
