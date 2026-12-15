"""Failure modes must not produce publishable results."""
import unittest
from unittest.mock import patch

import run


class Protocol(unittest.TestCase):
    def test_format_and_counts(self):
        valid = b"18 340 " + b"af" * (32 * 9)
        self.assertEqual(run.parse(valid + b"\n", "256", 9, 2)[0], 340)
        for bad in [valid[:-2], valid + b"00", valid.upper(), valid + b"\nmore",
                    valid.replace(b"340", b"0"), valid.replace(b"18", b"9")]:
            with self.subTest(bad=bad[:10]), self.assertRaises(ValueError):
                run.parse(bad, "256", 9, 2)

    def test_no_duplicate_names(self):
        with self.assertRaises(ValueError):
            run.named(["c=a", "c=b"])

    def test_compares_last_byte_with_c_even_when_c_runs_last(self):
        good = b"1 500 " + b"00" * 64
        bad = good[:-1] + b"1"
        probes = {"c": "reference", "other": "probe"}
        with patch("subprocess.check_output", side_effect=[bad, good]):
            with self.assertRaisesRegex(ValueError, "other disagrees with C"):
                run.compare(probes, ["other", "c"], "512-inverse", 1, 1)


if __name__ == "__main__":
    unittest.main()
