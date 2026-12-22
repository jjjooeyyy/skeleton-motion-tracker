import unittest

from visibility219 import episode, score


def frames(states):
    return {i: [s, "10", "20", "30", "40"] + (["20", "30"] if s == "C" else [])
            for i, s in enumerate(states)}


def trace():
    return [f"A 4 C tap {i} 1 true false 1 1 {'inf' if i < 0 else '0.1'} true".split()
            for i in range(-4, 4)]


class Visibility(unittest.TestCase):
    def test_separate_onsets(self):
        self.assertEqual(episode(frames("CHHPCCCC")), (0, 3, 4, "partialClear"))
        self.assertEqual(episode(frames("PHHCPHC")), (0, None, 3, "directClear"))
        self.assertEqual(episode(frames("CHHPP")), (0, 3, None, "partialOnly"))
        self.assertEqual(episode(frames("PHHUU")), (0, None, None, "uncertain"))

    def test_no_imputed_wrist(self):
        for i in (1, 3):
            points = frames("CHHPCCCC")
            points[i] += ["0", "0"]
            with self.assertRaises(ValueError):
                episode(points)
        for value in ("-", "nan", "inf"):
            points = frames("CHHPCCCC")
            points[4][-1] = value
            with self.assertRaises(ValueError):
                episode(points)

    def test_incomplete(self):
        for states in ("CHPCCCC", "CHHPCC", "CHHCCCCC"):
            with self.assertRaises(ValueError):
                episode(frames(states))

    def test_continuous_identity(self):
        for field, value in ((5, "2"), (8, "-1"), (9, "0")):
            rows = trace()
            rows[1][field] = value
            self.assertIsNone(score(rows)[0])

    def test_measurement_and_window(self):
        rows = trace()
        self.assertEqual(score(rows)[0], 0)
        rows[4][-1] = "false"
        rows[5][-2] = "inf"
        rows[6][-2] = "0.1001"
        self.assertEqual(score(rows)[0], 3)
        rows[7][-1] = "false"
        self.assertIsNone(score(rows)[0])


if __name__ == "__main__":
    unittest.main()
