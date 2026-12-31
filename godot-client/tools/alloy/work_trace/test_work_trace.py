"""Synthetic v1 records exercise the offline reader. No client or timing run needed."""

import copy
import csv
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import compare
import report
from capture import capture


def event(id_, **changes):
    e = dict(id=id_, parent=0, root=0, thread=3, start=100, ticks=20, allocated=500,
             op="actor.visit", entity=42, life=11, source=9, sourceLife=8, resource="skin:armor",
             site="Actor.cs:77", result="changed", bytes=10, count=1, value=0)
    return dict(e, **changes)


def frame(n, *events, **changes):
    start = 100 + (n-1)*20
    return dict(dict(kind="frame", frame=n, generation=5, tick=start, tickEnd=start+20, ms=20,
                     thread=3, cpuMs=11, allocated=900, gcMs=0, lost=0, events=events), **changes)


def records(session, *frames, mode="trace"):
    return [dict(kind="header", session=session, mode=mode, version=1, pid=99,
                 frequency=1000, build="sample"), *frames, dict(kind="end", lost=0)]


def options(**changes):
    args = dict(generation=None, entity=None, life=None, frame=None, source=None,
                sourceLife=None, resource=None, op=None, event=None, top=25, include_boundaries=False)
    return SimpleNamespace(**dict(args, **changes))


def first(rows, name):
    return next(r for r in rows if r["op"] == name)


class TraceTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.base = Path(self.directory.name)

    def write(self, rows):
        path = self.base/(rows[0]["session"]+".jsonl")
        path.write_text("".join(json.dumps(r)+"\n" for r in rows), encoding="utf-8")
        return path

    def read(self, rows, **filters):
        with capture(self.write(rows)) as (db, info):
            return report.analyze(db, info, options(**filters))

    def test_nested_worker_overlap_and_counters(self):
        rows = records("nested", frame(1,
            event(3, op="actor.child", parent=2, root=1, start=103, ticks=3, allocated=100),
            event(2, op="actor.parent", parent=1, start=102, ticks=10, allocated=210),
            event(4, op="actor.sibling", parent=1, start=108, ticks=6, allocated=80),
            event(5, op="actor.worker", parent=1, start=111, ticks=8, thread=8),
            event(6, op="render.draws", start=0, ticks=0, count=42, bytes=123, allocated=-1),
            event(1)), frame(2))
        data = self.read(rows)
        actor = first(data["operations"], "actor.visit")
        self.assertEqual((20, 8, None), (actor["inclusiveMs"],actor["selfMs"],actor["selfAllocated"]))
        parent = first(data["operations"], "actor.parent")
        self.assertEqual((7,110), (parent["selfMs"],parent["selfAllocated"]))
        draws = first(data["operations"], "render.draws")
        self.assertEqual((None,21,123), (draws["selfMs"],draws["perFrame"],draws["bytes"]))
        self.assertEqual(0, data["frames"][1]["work"]["units"])
        self.assertEqual(8, data["deferred"][0]["thread"])
        self.assertEqual(1, first(data["dependencies"], "actor.worker")["threadHops"])
        self.assertEqual(2, data["roots"][0]["maxDepth"])
        self.assertEqual(8, self.read(rows, op="actor.visit")["operations"][0]["selfMs"])

    def test_operation_costs_by_current_frame_owner(self):
        rows = records("costs",
            frame(1, event(1, ticks=4), ms=14),
            frame(2, event(2, start=120, ticks=17, allocated=600),
                  event(3, start=121, ticks=5, allocated=200, parent=2, op="pose"),
                  event(4, start=125, ticks=10, thread=8, parent=2, allocated=450), ms=18),
            frame(3, event(5, start=140, ticks=9, thread=3, op="pose"),
                  event(6, start=141, ticks=3, thread=8, op="pose"), thread=8, ms=21),
            frame(4, ms=16))
        data = self.read(rows)
        costs = data["frameCosts"]
        self.assertEqual((2,2,0), (costs["slowFrames"],costs["fastFrames"],costs["ambiguousThreadFrames"]))
        owner, pose = costs["owner"]
        self.assertEqual("actor.visit", owner["op"])
        self.assertEqual((6,2,4), (owner["slowSelfMs"],owner["fastSelfMs"],owner["excessSelfMs"]))
        self.assertEqual((12,500), (owner["peakSelfMs"], owner["peakSelfAllocated"]))
        self.assertEqual((2,0.5,1), (owner["activeFrames"],owner["meanUnits"],owner["p95Units"]))
        self.assertEqual((2,2), (pose["activeFrames"],pose["timePeak"]["frame"]))
        self.assertEqual(10, first(costs["other"], "actor.visit")["peakSelfMs"])
        self.assertEqual(9, first(costs["other"], "pose")["peakSelfMs"])
        self.assertEqual(17, data["frames"][1]["ownerWork"]["measuredSelfMs"])
        self.assertEqual(10, data["frames"][1]["otherWork"]["measuredSelfMs"])
        self.assertEqual(0, data["frames"][3]["ownerWork"]["units"])
        self.assertEqual(12, self.read(rows, op="actor.visit")["frameCosts"]["owner"][0]["peakSelfMs"])
        self.assertIn("excessSelfMs", report.markdown(data))

    def test_peak_actor_and_source_with_sparse_nearest_ranks(self):
        rows = records("sparse",
            frame(1, event(1,start=100,ticks=2,count=3,entity=7,life=5,source=8),
                  event(2,start=102,ticks=4,count=3,entity=7,life=5,source=3,sourceLife=12),
                  event(3,start=106,ticks=5,count=5,entity=7,life=6)),
            frame(2, event(4,start=120,ticks=2,count=13,entity=18,life=9,source=7,sourceLife=6)),
            *(frame(i, ms=10) for i in range(3,21)))
        row = self.read(rows)["frameCosts"]["owner"][0]
        self.assertEqual((11,13,2,11),(row["p95Units"],row["peakUnits"],row["p95SelfMs"],row["peakSelfMs"]))
        self.assertEqual((2,18,7,6), tuple(row["unitPeak"][k] for k in ("frame","entity","source","sourceLife")))
        self.assertEqual((1,5,7,5,3,12,6,4),
            tuple(row["timePeak"][k] for k in ("frame","generation","entity","life","source","sourceLife",
                                                "entityShare","sourceShare")))
        filtered = self.read(rows, entity=7,life=6)["frameCosts"]["owner"][0]
        self.assertEqual((0,0,0.25),(filtered["p95Units"],filtered["p95SelfMs"],filtered["meanUnits"]))

    def test_frame_cost_boundaries_and_unavailable_metrics(self):
        rows = records("mixed",
            frame(1, event(1,count=999),reason="warmup"),
            frame(2, event(2,start=120,ticks=2,allocated=-1), ms=8),
            frame(3, event(3,start=140,count=777),lost=1),
            frame(4, event(4,start=160,count=888),ms=0),
            frame(5, event(5,start=180),reason="partial"))
        costs = self.read(rows, include_boundaries=True)["frameCosts"]
        self.assertEqual((1,4), (costs["cleanFrames"],costs["excludedFrames"]))
        row = costs["owner"][0]
        self.assertEqual(1, row["peakUnits"])
        self.assertIsNone(row["excessSelfMs"])
        self.assertIsNone(row["peakSelfAllocated"])
        self.assertEqual([], self.read(rows, frame=3)["frameCosts"]["owner"])
        partial = self.read(records("partial",frame(1,reason="partial")),include_boundaries=True)
        self.assertIn("No complete", report.markdown(partial))

    def test_coalesced_units_do_not_prove_repeated_calls(self):
        rows = records("coalesced", frame(1, event(1,start=0,ticks=0,count=7,allocated=-1),
                                               event(2,start=0,ticks=0,count=7,allocated=-1,thread=4)),
                       frame(2,ms=14), mode="counters")
        data = self.read(rows)
        self.assertEqual([], data["candidates"]["repeated"])
        for role in ("owner", "other"):
            row = data["frameCosts"][role][0]
            self.assertEqual(7, row["excessUnits"])
            for field in ("peakSelfMs","p95SelfMs","excessSelfMs","timePeak"):
                self.assertIsNone(row[field])
        self.assertIn("Duplicate detection is unavailable",report.markdown(data))

    def test_ambiguous_owner_spans_do_not_charge_time_twice(self):
        rows = records("overlap", frame(1,event(1),event(2,op="overlap",start=105,ticks=3),
                                        event(3,op="outside",thread=5,start=109,ticks=13)))
        data = self.read(rows)
        self.assertEqual(2, data["frameCosts"]["ambiguousThreadFrames"])
        self.assertIsNone(data["frameCosts"]["other"][0]["peakSelfMs"])
        self.assertIn("Overlapping",report.markdown(data))
        subset = self.read(rows,op="overlap")["frameCosts"]["owner"][0]
        self.assertIsNone(subset["peakSelfMs"])
        self.assertEqual(1,subset["peakUnits"])

    def test_causal_chain_survives_filter_across_frames(self):
        rows = records("worker", frame(1, event(1, entity=9, result="queued"),
                                       event(2, result="submitted")),
                       frame(2, event(3, op="bridge.import", parent=1, root=1, thread=8,
                                      start=122, ticks=8, entity=49),
                             event(4, op="effect.start", parent=3, root=1, thread=8,
                                   start=123, ticks=2, result="consumed")))
        data = self.read(rows)
        self.assertEqual(2, data["deferred"][0]["gapMs"])
        self.assertEqual(2, data["candidates"]["noObservedReceipt"][0]["example"])
        self.assertEqual(9, first(data["crossEntity"], "effect.start")["fromEntity"])
        subset = self.read(rows, event=4, entity=42, resource="skin:armor", frame=2, source=9)
        self.assertEqual([1,3,4], [e["id"] for e in subset["ancestry"]])
        self.assertEqual([4], [e["id"] for e in subset["events"]])
        self.assertEqual(1, subset["summary"]["frames"])
        self.assertEqual([], self.read(rows, entity=9)["candidates"]["noObservedReceipt"])

    def test_entity_reuse_resource_lifecycle_and_repeats(self):
        rows = records("reused", frame(1, event(1,result="created"), event(2,result="unchanged"),
                                       event(3,result="unchanged"), event(4,result="invalidated")),
                       frame(2, event(5,result="released"), event(6,life=12,sourceLife=18)),
                       frame(1, event(7), generation=6))
        data = self.read(rows)
        self.assertEqual(3, len(data["entities"]))
        self.assertEqual(3, len(data["sourceWork"]))
        self.assertEqual((1,1), (data["resources"][0]["created"], data["resources"][0]["released"]))
        self.assertEqual([2], [r["samples"] for r in data["candidates"]["repeated"]])
        self.assertEqual(2, data["candidates"]["unchanged"][0]["samples"])
        self.assertEqual(4, data["candidates"]["invalidations"][0]["example"])
        self.assertEqual(1, self.read(rows, life=12)["entities"][0]["units"])

    def test_partial_read_and_exports(self):
        rows = records("sample", frame(1,event(1,result="queued")),
                       frame(3,event(2,thread=9,start=143,parent=1),
                             event(3,start=0,ticks=0,allocated=-1),lost=3))
        rows[-1] = dict(kind="trigger", frame=3, reason="hitch")
        path = self.write(rows)
        md, data, chrome = [self.base/name for name in ("a.md","a.json","a.chrome")]
        csv_file = self.base/"events.csv"
        report.main([str(path),"--markdown",str(md),"--json",str(data),"--chrome",str(chrome),
                     "--per-frame",str(csv_file),"--top","1"])
        info = json.loads(data.read_text(encoding="utf-8"))["capture"]
        self.assertEqual((False,1,3), (info["closed"], info["discontinuities"], info["frameLosses"]))
        self.assertIn("hitch", md.read_text(encoding="utf-8"))
        trace = json.loads(chrome.read_text(encoding="utf-8"))["traceEvents"]
        self.assertEqual({"X","s","f","i"}, {e["ph"] for e in trace})
        self.assertEqual(20000,trace[0]["dur"])
        with csv_file.open(encoding="utf-8", newline="") as csv_stream:
            rows = list(csv.DictReader(csv_stream))
            self.assertEqual(3, len(rows))
            self.assertEqual("skin:armor", rows[0]["resource"])

    def test_fixture_expectations(self):
        path = self.write(records("count", frame(1,event(1,count=5),event(2,entity=6))))
        rules = self.base/"rules.json"
        rules.write_text(json.dumps([{"match":{"op":"actor.visit", "entity":42}, "units":4},
                                     {"match":{"op":"never"}, "units":0}]), encoding="utf-8")
        output = self.base/"counts.json"
        with self.assertRaises(SystemExit) as failed:
            report.main([str(path),"--expect",str(rules),"--json",str(output)])
        self.assertEqual(1, failed.exception.code)
        checks = json.loads(output.read_text(encoding="utf-8"))["expectations"]
        self.assertEqual([1,0], [r["delta"] for r in checks])

    def test_live_tail_and_boundaries(self):
        rows = records("live", frame(1, event(1), reason="warmup", ms=1000), frame(2, event(2)),
                       frame(3, event(3), reason="partial", ms=900))
        path = self.write(rows[:-1])
        with path.open("ab") as stream:
            stream.write(b'{"kind":"frame","events":[')
        with capture(path) as (db, info):
            self.assertFalse(info["closed"])
            self.assertTrue(info["truncated"])
            data = report.analyze(db, info, options(include_boundaries=True))
        self.assertEqual((3, 1, 20), tuple(data["summary"][k] for k in ("frames", "measured", "maxMs")))
        self.assertEqual(3, data["operations"][0]["units"])

    def test_invalid_capture(self):
        v2 = records("v2", frame(1))
        v2[0]["version"] = 2
        for rows in (v2, records("duplicates",frame(1,event(1),event(1))),
                     records("cycle",frame(1,event(1,parent=2),event(2,parent=1))),
                     records("negative",frame(1,event(1,count=-1))),
                     records("invalid",frame(1,event(1, ticks=float("nan"))))):
            with self.subTest(rows[0]["session"]), self.assertRaises(ValueError):
                self.read(rows)

    def test_quiet_hitch_capture(self):
        data = self.read(records("quiet",mode="hitch"))
        self.assertEqual(0,data["summary"]["frames"])
        self.assertEqual([],data["operations"])

    def manifest(self):
        conditions = dict(hardware="fixed", viewport="1280x800", renderSize="1280x800",
                          scene="room 1", camera="route A", pointShadows=4, quality="high",
                          counts=dict(actors=2, effects=0), warmupFrames=30, measurement="walk")
        runs = []
        for role in ("analog","stock"):
            path = self.write(records(role, frame(1,event(1,count=3 if role=="analog" else 2),
                event(2,op="render.view.cubeLights",ticks=0,value=4))))
            runs.append(dict(role=role,path=path.name,session=role,build="sample",verified=True,
                             live=True,evidence="trial-receipt",frames=1,focusedFrames=1,shadowFrames=1,lost=0,
                             conditions=copy.deepcopy(conditions)))
        return dict(kind="stock", zones={"actor.visit":"actor.visit","absent":"absent"}, runs=runs)

    def test_comparison_match_and_unknowns(self):
        manifest = self.manifest()
        result = compare.compare(manifest, self.base)
        self.assertEqual(1,result["rows"][0]["deltaUnits"])
        self.assertIsNone(result["rows"][1]["deltaUnits"])
        self.assertIn("Deltas", compare.markdown(result))

    def test_boundaries_gauges_and_window_selection(self):
        manifest = self.manifest()
        rows = records("analog", frame(1,event(1),reason="warmup"),
                       frame(2,event(2),event(3,op="render.view.cubeLights",ticks=0,value=4)),
                       frame(3,event(4),reason="partial"), mode="trace")
        data = self.read(rows)
        self.assertEqual(1, data["summary"]["frames"])
        self.assertEqual(4, data["gauges"][0]["mean"])
        self.assertIsNone(first(data["operations"],"render.view.cubeLights")["inclusiveMs"])
        self.assertEqual(3, self.read(rows,include_boundaries=True)["summary"]["frames"])
        self.assertEqual(-1, compare.compare(manifest,self.base)["rows"][0]["deltaUnits"])
        manifest["runs"][0].update(generation=5,firstFrame=1)
        with self.assertRaises(ValueError):
            compare.compare(manifest,self.base)
        manifest["runs"][0].update(firstFrame=2)
        self.assertEqual(1, compare.compare(manifest,self.base)["runs"][0]["summary"]["frames"])
        rows[2]["events"][1]["value"] = 0
        self.write(rows)
        with self.assertRaisesRegex(ValueError,"point shadows"):
            compare.compare(manifest,self.base)

    def test_reject_incomplete_modes_and_truncation(self):
        manifest = self.manifest()
        for mode in ("entity", "hitch", "off"):
            self.write(records("analog",frame(1,event(1)),mode=mode))
            with self.assertRaisesRegex(ValueError,"coverage"):
                compare.compare(manifest,self.base)
        rows = records("analog",frame(1,event(1)))
        rows[-1]["truncated"] = True
        self.write(rows)
        with self.assertRaisesRegex(ValueError,"incomplete"):
            compare.compare(manifest,self.base)

    def test_comparison_rejects_mismatch_and_partial(self):
        for field, value in [("frames",2), ("focusedFrames",0), ("shadowFrames",0),
                             ("live",False), ("synthetic",True),
                             ("lost",1), ("verified",False), ("build","old")]:
            manifest = self.manifest()
            manifest["runs"][1][field] = value
            with self.subTest(field), self.assertRaises(ValueError):
                compare.compare(manifest, self.base)
        for key in ("camera","scene","quality","viewport","counts","warmupFrames","pointShadows"):
            manifest = self.manifest()
            manifest["runs"][1]["conditions"][key] = "other"
            with self.subTest(key), self.assertRaises(ValueError):
                compare.compare(manifest, self.base)
        for row in (frame(1,event(1)),frame(1,event(1),lost=3),frame(1,event(1,parent=55)),frame(1,event(1),ms=0)):
            manifest = self.manifest()
            self.write(records("analog",row))
            with self.assertRaises(ValueError):
                compare.compare(manifest,self.base)
        manifest = self.manifest()
        self.write(records("stock",frame(1,event(1)))[:-1])
        with self.assertRaises(ValueError):
            compare.compare(manifest,self.base)

    def test_tracy_summary_and_malformed_row(self):
        manifest = self.manifest()
        manifest["runs"][1].update(path="stock.tsv", format="tracy")
        path = self.base/"stock.tsv"
        content = "\t".join(compare.TRACY)+"\nactor.visit\tsrc.cpp\t8\t1000000\t2\t5\t200000\t0\t400000\t1\n"
        path.write_text(content,encoding="utf-8")
        row = compare.compare(manifest,self.base)["rows"][0]
        self.assertEqual(19,row["deltaInclusiveMs"])
        self.assertIsNone(row["deltaSelfMs"])
        path.write_text(content+"broken\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            compare.compare(manifest,self.base)

    def test_stock_pipe_summary_repeated_zone_names(self):
        manifest = self.manifest()
        manifest["runs"][1].update(path="zones.csv", format="tracy")
        content = "|".join(compare.TRACY)+"\n"
        content += "GUI|a.cpp|8|1000000|1.0|5|200000|0|400000|1.0\n"
        content += "GUI|b.cpp|7|2000000|2.0|4|500000|0|600000|1.0\n"
        content += "Thing<A,B>|c.cpp|2|1000|0.1|1|1000|1000|1000|0\n"
        (self.base/"zones.csv").write_text(content, encoding="utf-8-sig")
        manifest["zones"] = {"actor.visit":"GUI"}
        with self.assertRaisesRegex(ValueError, "ambiguous Tracy zone"):
            compare.compare(manifest,self.base)
        manifest["zones"] = {"actor.visit":"GUI [b.cpp:7]"}
        result = compare.compare(manifest,self.base)
        self.assertEqual(4, result["rows"][0]["stockUnits"])
        self.assertEqual(2, result["rows"][0]["stockInclusiveMs"])
        self.assertIn("Thing<A,B>", result["runs"][1]["operations"])

    def test_scaling(self):
        manifest = self.manifest()
        manifest.update(kind="scaling",axis="actors")
        manifest["runs"][1].update(role="analog")
        manifest["runs"][1]["conditions"]["counts"]["actors"] = 0
        result = compare.compare(manifest,self.base)
        self.assertEqual(0.5,result["rows"][1]["unitsPerAddedEntity"])
        self.assertEqual([1,4,8,16,32,64,128],result["missingLevels"])
        manifest["runs"][1]["conditions"]["counts"]["effects"] = 1
        with self.assertRaises(ValueError):
            compare.compare(manifest,self.base)


if __name__ == "__main__":
    unittest.main()
