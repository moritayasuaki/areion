import unittest
from pathlib import Path
from tune_wide import PROFILES, assemble, choices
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

    def test_wide(self):
        for profile in PROFILES:
            pick = choices({profile: {k: [1.2] * 10 for k in NAMES}})
            self.assertEqual(assemble(pick), Path(f"asm/{profile}.S").read_text())
        a, b, c = PROFILES
        scores = {p: {k: [1.] * 10 for k in NAMES} for p in PROFILES}
        scores[b]["256"] = [1.4] * 10
        scores[c]["256"] = [1.41] * 10
        scores[c]["512"] = [1.5] * 10
        pick = choices(scores)
        self.assertEqual(pick, {"256": b, "512": c, "256-inverse": a, "512-inverse": a})
        sep = "\n.p2align 6\n"
        parts = assemble(pick).split(sep)
        for i, k in enumerate(NAMES, 1):
            self.assertEqual(parts[i], Path(f"asm/{pick[k]}.S").read_text().split(sep)[i])
        with self.assertRaises(ValueError):
            choices({})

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
