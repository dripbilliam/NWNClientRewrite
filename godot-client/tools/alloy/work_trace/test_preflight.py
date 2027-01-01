"""Synthetic #57 run declarations. All referenced evidence paths are fictitious."""

import unittest

from preflight import preflight


def manifest(kind):
    runs = []
    for i in range(2 if kind == "stock" else 4):
        retail = kind == "stock" and i == 1
        commit = ("d5083fdb8aa0116b9e72f11ae6988de428d88d2f" if retail
                  else "86a020f8c7c822f5876a8599828edd24bb0abf2a")
        smaller = kind == "window" and i in (1, 2)
        scaled = kind == "internal" and i in (1, 2)
        output = "1720x685" if smaller else "3440x1369"
        settings = dict(
            hardware="pc1", scene="dense_a", serverContent="mod-A", camera="orbit-A",
            route="walk-A", quality="profile-A", sun="continuous", aa="fsr", hud="map closed",
            pointShadows=4, warmupFrames=60, measurement="steady", viewport=output,
            renderSize="1720x684" if scaled else output, scalePercent=50 if scaled else 100,
            counts=dict(actors=48, garments=2, effects=128, effectModels=96,
                        emitters=32, particles=150, hudElements=12))
        runs.append(dict(session=f"session-{i}", path=f"run-{i}.json", evidence=f"receipt-{i}",
                         role="stock" if retail else "analog", build="retail" if retail else "main",
                         cxVersion="v0.18.6", cxCommit=commit,
                         live=True, verified=True, lost=0, frames=300, shadowFrames=300,
                         focusedFrames=300, conditions=settings))
    return dict(kind=kind, runs=runs)


class PreflightTest(unittest.TestCase):
    def test_plans_need_no_evidence_files(self):
        for kind in ("window", "internal", "stock"):
            preflight(manifest(kind))
        pair = manifest("stock")
        pair["runs"].reverse()
        preflight(pair)

    def test_controls_cannot_be_substituted_or_reordered(self):
        for kind, other in (("window", "internal"), ("internal", "window")):
            data = manifest(kind)
            data["kind"] = other
            with self.assertRaisesRegex(ValueError, "run 2: expected output"):
                preflight(data)
            data = manifest(kind)
            data["runs"].append(data["runs"].pop(0))
            with self.assertRaisesRegex(ValueError, "run 1: expected output"):
                preflight(data)
        data = manifest("internal")
        for run in data["runs"]:
            run["conditions"]["aa"] = "smaa"
        with self.assertRaisesRegex(ValueError, "aa=fsr"):
            preflight(data)

    def test_effective_sizes_and_active_lights(self):
        for key, wrong in (("renderSize", "1720x685"), ("viewport", "1720x684"),
                           ("scalePercent", 100), ("pointShadows", 8)):
            data = manifest("internal")
            data["runs"][2]["conditions"][key] = wrong
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "run 3"):
                preflight(data)

    def test_pin_identity_and_coverage(self):
        for key, wrong in (("cxCommit", "86a020f8"), ("cxVersion", "v0.18.5"),
                           ("build", "older"), ("session", "session-0"), ("path", "./run-0.json"),
                           ("verified", False), ("synthetic", True), ("live", False),
                           ("lost", 1), ("shadowFrames", 299), ("focusedFrames", 299)):
            data = manifest("window")
            data["runs"][-1][key] = wrong
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "run 4"):
                preflight(data)
        data = manifest("stock")
        data["runs"][1]["cxCommit"] = data["runs"][0]["cxCommit"]
        with self.assertRaisesRegex(ValueError, "stock cxCommit"):
            preflight(data)
        data["runs"][1]["role"] = "analog"
        with self.assertRaisesRegex(ValueError, "both clients"):
            preflight(data)

    def test_incomplete_or_unknown_evidence(self):
        data = manifest("window")
        data["runs"].pop()
        with self.assertRaisesRegex(ValueError, "4 ordered runs"):
            preflight(data)
        data = manifest("stock")
        data["runs"][1].update(frames=299, focusedFrames=299, shadowFrames=299)
        with self.assertRaisesRegex(ValueError, "frames differs"):
            preflight(data)
        for key in ("serverContent", "route", "sun", "aa", "hud", "camera", "quality"):
            data = manifest("stock")
            for run in data["runs"]:
                run["conditions"][key] = "unknown"
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, key):
                preflight(data)

    def test_extra_quality_settings_are_compared(self):
        data = manifest("stock")
        data["runs"][0]["conditions"]["post"] = {"bloom": True}
        with self.assertRaisesRegex(ValueError, "missing post"):
            preflight(data)
        data["runs"][1]["conditions"]["post"] = {"bloom": False}
        with self.assertRaisesRegex(ValueError, "post.bloom"):
            preflight(data)

    def test_workload_must_match(self):
        settings = manifest("stock")["runs"][1]["conditions"]
        for key in settings.keys() - {"counts"}:
            data = manifest("stock")
            data["runs"][1]["conditions"][key] = "other"
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "run 2"):
                preflight(data)
        for key in settings["counts"]:
            data = manifest("stock")
            data["runs"][1]["conditions"]["counts"][key] += 1
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "counts." + key):
                preflight(data)
            for run in data["runs"]:
                del run["conditions"]["counts"][key]
            with self.subTest(missing=key), self.assertRaisesRegex(ValueError, key):
                preflight(data)


if __name__ == "__main__":
    unittest.main()
