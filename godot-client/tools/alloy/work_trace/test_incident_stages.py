"""Synthetic Alloy frame-drop records. No live renderer or capture required."""
import io
import json
import unittest

from incident_stages import analyze


class Log(str):
    def __new__(cls, name, *rows):
        path = super().__new__(cls, name)
        path.lines = "\n".join(json.dumps(r) for r in rows)
        return path

    def read_text(self, **kwargs):
        return self.lines

    def open(self, **kwargs):
        return io.StringIO(self.lines)


def record(kind, frame, detail=None, generation=1):
    return dict(Kind=kind, Frame=frame, Generation=generation, Detail=detail, QueueLosses=0)


def coverage(end, n=500, **changes):
    data = dict(intervals=n, slowFrames=3, elapsedMs=10000, worstMs=40,
                textureRetries=0, multipleUpdates=0, engineUpdates=n,
                meanStagesMs={"Protocol": 1}, meanUiQueueMs=.5,
                meanWorldRequestMs=2, meanPresentMs=1, meanUiAndRequestMs=2.5)
    data.update(changes)
    return record("coverage", end, dict(all=data, focused=data.copy()))


def drop(frame, ms=20, **stages):
    gap = dict(stagesMs=stages, engineUpdates=1, focused=True, previousFocused=True)
    return record("drop", frame, dict(intervalMs=ms, betweenDraws=gap, textureRetries=0,
                                      worldRequestMs=3, uiQueueMs=1, uiAndRequestMs=4, presentMs=1))


def visit(*rows):
    return [record("start", 0), coverage(500), *rows]


class IncidentTests(unittest.TestCase):
    def test_late_peak_boundaries_sparse_stage_and_reused_generation(self):
        first = visit(drop(500, Protocol=9), coverage(1000), drop(1000, Protocol=2))
        second = visit(drop(501, 31, Actors=8), coverage(1000), drop(1001, Actors=9))
        other = Log("b", *visit(coverage(750, 250, meanStagesMs={"Protocol": 3}, slowFrames=0)))
        report = analyze([Log("a", *first, *second), other])
        self.assertEqual([w["peaks"] for w in report["windows"]], [1, 1, 0])
        self.assertEqual(report["intervals"], 1250)
        self.assertEqual(report["slow"], 6)
        self.assertEqual(report["worstPeak"]["segment"], 2)
        self.assertEqual(report["worstPeak"]["frame"], 501)
        self.assertEqual(report["stages"][0]["stage"], "Actors")
        by_stage = {s["stage"]: s for s in report["stages"]}
        self.assertNotIn("uiAndRequestMs", by_stage)
        self.assertEqual(by_stage["worldRequestMs"]["excessMs"], 1)
        protocol = by_stage["Protocol"]
        self.assertEqual(protocol["allMs"], 1.4)
        self.assertEqual(protocol["peakMs"], 1)
        self.assertEqual(protocol["atLeast2Ms"], 1)
        self.assertEqual(protocol["maxMs"], 2)

    def test_walk_boundaries_shadow_budget_and_reused_first_generation(self):
        def stamp(frame):
            return dict(frame=float(frame), width=3440, height=1369, shadows=4,
                        atBudget=frame - 2, sun=frame - 3)

        front = [stamp(500), stamp(1000)]
        back = [stamp(1200), stamp(2010)]
        visit_data = dict(generation=1, crowdWindow=front, mapWindow=back)
        trial = Log("trial", dict(success=True, visits=[visit_data]))
        data = Log("a", *visit(drop(1000, Protocol=5), coverage(1000),
                               drop(1100, 39, Actors=14), coverage(1500),
                               coverage(2000), drop(2000, Protocol=2)),
                   *visit(coverage(1000), drop(850, Protocol=8)))
        report = analyze([data], [trial])
        self.assertEqual([w["walk"] for w in report["windows"]], ["crowd", "map"])
        self.assertEqual(report["peaks"], 2)
        self.assertEqual(report["worstPeak"]["frame"], 1000)
        self.assertEqual(analyze([data], [trial], "map")["worstPeak"]["frame"], 2000)
        self.assertEqual(analyze([data], [trial], "crowd")["intervals"], 500)
        for key in ("width", "shadows", "atBudget", "sun"):
            bad = dict(visit_data, mapWindow=[back[0], dict(back[1], **{key: 0})])
            with self.subTest(field=key), self.assertRaises(ValueError):
                analyze([data], [Log("bad", dict(success=True, visits=[bad]))])
        with self.assertRaises(ValueError):
            analyze([data, data], [trial])

    def test_native_totals_use_full_endpoints_and_require_unbroken_counters(self):
        def stamp(frame):
            q = dict(generation=1, thread=2, row=0, hz=1e7, segment=0, frames=frame-10,
                     request_ms=2*frame, zones_ms={"Anim": frame, "Alloy": 1.5*frame})
            timing = dict(world_request=q, gpu_frames=frame, gpu_intervals=frame//2,
                          gpu_graphics_ms=5*frame, vk_draws=300*frame)
            return dict(frame=frame, width=3440, height=1369, shadows=4, atBudget=frame,
                        sun=frame, timing=timing, gpuPassMs={"water": 2*frame})

        def measure(a, b):
            visit_data = dict(generation=1, crowdWindow=[a, b])
            trials = [Log("t", dict(success=True, visits=[visit_data]))]
            return analyze([Log("a", *visit(coverage(1000)))], trials, "crowd", native=True)

        start, end = stamp(400), stamp(1100)
        report = measure(start, end)
        self.assertEqual(report["intervals"], 500)
        n = report["native"]
        self.assertEqual((n["frames"], n["graphicsIntervals"]), (700, 350))
        self.assertEqual(n["requestMsPerFrame"], 2)
        self.assertEqual(n["graphicsMsPerInterval"], 10)
        self.assertEqual(n["drawsPerFrame"], 300)
        self.assertEqual(n["zonesMsPerFrame"]["Anim"], 1)
        self.assertEqual(n["passesMsPerFrame"]["water"], 2)
        for key, value in (("frames", 1091), ("hz", 1), ("row", 1), ("thread", 4),
                           ("segment", 1), ("zones_ms", {"Anim": 4, "Alloy": 1100})):
            bad = stamp(1100)
            bad["timing"]["world_request"][key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                measure(start, bad)
        end["gpuPassMs"]["water"] = 0
        with self.assertRaises(ValueError):
            measure(start, end)

    def test_window_filters_and_deferred_loss(self):
        unfocused = coverage(1000)
        unfocused["Detail"]["focused"]["intervals"] -= 1
        ignored = [unfocused, coverage(1000, elapsedMs=9999), coverage(1000, textureRetries=1),
                   coverage(1000, multipleUpdates=1), coverage(999), coverage(1000, engineUpdates=498),
                   coverage(1000, meanStagesMs={"Actors": float("nan")})]
        for window in ignored:
            with self.subTest(window=window):
                report = analyze([Log("a", *visit(drop(666, Protocol=3), window))])
                self.assertEqual(report["windows"], [])
                self.assertEqual(report["peaks"], 0)
        lost = dict(drop(800, Protocol=3), QueueLosses=1)
        report = analyze([Log("a", *visit(coverage(1000), lost), *visit(coverage(1000, slowFrames=0)))])
        self.assertEqual(report["intervals"], 500)
        self.assertIsNone(report["worstPeak"])
        self.assertIsNone(report["stages"][0]["peakMs"])

    def test_reject_corrupt_duplicate_or_wrong_generation_peaks(self):
        wrong = dict(drop(650, Actors=9), Generation=2)
        missing = drop(730, Protocol=1)
        del missing["Detail"]["uiQueueMs"]
        rows = visit(wrong, missing, drop(800, Actors=4), drop(800, Actors=4),
                     drop(830, Actors=-1), drop(850, Actors=30), coverage(1000),
                     drop(650, Protocol=4))
        report = analyze([Log("a", *rows)])
        self.assertEqual(report["peaks"], 1)
        self.assertEqual(report["excludedPeaks"], 6)
        self.assertEqual(report["worstPeak"]["stagesMs"]["Protocol"], 4)


if __name__ == "__main__":
    unittest.main()
