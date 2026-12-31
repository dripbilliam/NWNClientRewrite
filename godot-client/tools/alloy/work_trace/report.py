"""Offline work, attribution, causality and timeline reports for a v1 JSONL capture."""

import argparse
import csv
import json
import sqlite3
from collections import Counter
from itertools import groupby
from pathlib import Path

from capture import capture, frame_summary, require


def select(db, args):
    fields = ("generation", "frame", "entity", "life", "source", "sourceLife", "resource", "op")
    filters = {k: getattr(args, k) for k in fields if getattr(args, k) is not None}
    if args.event is not None:
        root = db.execute("SELECT rootId FROM lineage WHERE id=?", (args.event,)).fetchone()
        require(root, f"no event {args.event} in capture")
        filters["rootId"] = root[0]
    # Keep links and self cost computed before any filtering, even for a single actor.
    where = " AND ".join(f"x.{k}=:{k}" for k in filters) or "1"
    frame_where = " AND ".join(f"{k}=:{k}" for k in ("generation", "frame") if k in filters) or "1"
    if not args.include_boundaries:
        frame_where += " AND reason NOT IN ('warmup','partial')"
        where += " AND x.seq NOT IN (SELECT seq FROM frames WHERE reason IN ('warmup','partial'))"
    frames = [dict(r) for r in db.execute(f"SELECT * FROM frames WHERE {frame_where} ORDER BY seq", filters)]
    require(frames or (not filters and not db.execute("SELECT 1 FROM frames LIMIT 1").fetchone()),
            "no frames in selection (use --include-boundaries for warmup or partial frames)")
    return filters, where, frames


# Samples are event records. Counts are reported units, which can be >1 for
# collapsed counters or 0 for a measured zero. Never multiply cost by count.
METRICS = """
    count(*) AS samples, sum(x.count) AS units, count(DISTINCT x.seq) AS activeFrames,
    sum(x.count)*1.0/:frames AS perFrame, count(x.inclusive) AS timed,
    sum(x.inclusive)*:scale AS inclusiveMs, sum(x.selfTicks)*:scale AS selfMs,
    sum(x.selfTicks)*:scale/:frames AS selfMsPerFrame,
    sum(x.bytes) AS bytes, sum(x.selfAllocated) AS selfAllocated,
    count(x.selfAllocated) AS allocationSamples,
    min(x.value) AS minValue, max(x.value) AS maxValue
"""
ENTITY = "x.generation,x.entity,x.life"
RELATION = ENTITY + ",x.source,x.sourceLife"
DETAIL = RELATION + ",x.op,x.site,x.resource"
EVENT = """x.id,x.rootId,x.parent,x.depth,x.generation,x.frame,x.thread,x.start,x.ticks,
           x.op,x.site,x.entity,x.life,x.source,x.sourceLife,x.resource,x.result,x.count,
           x.value,x.bytes,x.allocated,x.selfAllocated,x.selfTicks*:scale AS selfMs"""


def gauges(db, where, params):
    # These fields are snapshots, including CX's periodically reset totals.
    # Keep each Vulkan pass distinct. Values on other operations can be IDs.
    return [dict(r) for r in db.execute(f"""
        SELECT x.op,x.result,count(*) AS samples,count(DISTINCT x.seq) AS activeFrames,
               min(x.value) AS minimum,avg(x.value) AS mean,max(x.value) AS maximum
        FROM facts x WHERE {where} AND x.result<>'unavailable'
        AND (x.op GLOB 'render.device.*' OR x.op GLOB 'render.scene.*'
             OR x.op GLOB 'render.view.*' OR x.op GLOB 'render.period.*'
             OR x.op GLOB 'render.vulkan.*' OR x.op GLOB 'resource.models.*'
             OR x.op GLOB 'resource.textures.*')
        GROUP BY x.op,x.result ORDER BY x.op,x.result""", params)]


def ambiguous_spans(db, clean):
    # A causal parent can differ from the execution stack. Check the whole
    # thread before filtering. An unexplained overlap would charge two owners.
    rows = db.execute("""
        WITH spans AS (
            SELECT x.seq,x.thread,x.start,x.start+x.ticks AS finish,x.selfTicks,
                   max(x.start+x.ticks) OVER (
                       PARTITION BY x.seq,x.thread ORDER BY x.start,x.id
                       ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prior
            FROM facts x WHERE x.ticks>0 AND x.seq BETWEEN ? AND ?
        )
        SELECT s.seq,s.thread FROM spans s JOIN frames f ON s.seq=f.seq
        GROUP BY s.seq,s.thread
        HAVING min(start)<f.tick OR max(finish)>f.tickEnd
            OR sum(selfTicks)<>sum(max(0,finish-max(start,ifnull(prior,start))))
    """, (min(clean), max(clean)))
    return {(seq, thread) for seq, thread in rows if seq in clean}


def frame_operation(rows, frame, ambiguous, scale):
    """One operation on one side of the frame, with separate unit and time leaders."""
    totals = dict(slow=frame["ms"] >= 18, samples=0, timed=0, units=0, selfTicks=0, selfAllocated=0)
    units, ticks = Counter(), Counter()
    for row in rows:
        identity = (row["entity"], row["life"], row["source"], row["sourceLife"])
        for field in ("samples", "timed", "units"):
            totals[field] += row[field]
        units[identity] += row["units"]
        ticks[identity] += row["selfTicks"] or 0
        for field in ("selfTicks", "selfAllocated"):
            if (row["seq"], row["thread"]) in ambiguous or row[field] is None:
                totals[field] = None
            elif totals[field] is not None:
                totals[field] += row[field]

    def leader(contributions, factor):
        owners = Counter()
        for key, amount in contributions.items():
            owners[key[:2]] += amount
        owner = max(owners, key=owners.get)
        source = max((k for k in contributions if k[:2] == owner), key=contributions.get)
        return dict(frame=frame["frame"], generation=frame["generation"],
                    entity=owner[0], life=owner[1], source=source[2], sourceLife=source[3],
                    entityShare=owners[owner]*factor, sourceShare=contributions[source]*factor)

    totals["unitPeak"] = leader(units, 1)
    totals["selfMs"] = None if totals["selfTicks"] is None else totals["selfTicks"]*scale
    if totals["selfMs"] is not None:
        totals["timePeak"] = leader(ticks, scale)
    return totals


def operation_distribution(op, active, n, slow):
    # Sparse nearest ranks: each clean frame with no matching record adds
    # one zero. A recorded but unmeasured call is never converted to zero.
    result = dict(op=op, activeFrames=len(active), samples=sum(r["samples"] for r in active),
                  timed=sum(r["timed"] for r in active))
    for key, suffix in (("units", "Units"), ("selfMs", "SelfMs"), ("selfAllocated", "SelfAllocated")):
        known = all(r[key] is not None for r in active)
        values = sorted(r[key] for r in active) if known else []
        index = (95*n+99)//100 - 1 - (n-len(active))
        result["p95"+suffix] = (values[index] if index >= 0 else 0) if known else None
        result["peak"+suffix] = values[-1] if known else None
        result["mean"+suffix] = sum(values)/n if known else None
        for label, is_slow, count in (("slow", True, slow), ("fast", False, n-slow)):
            result[label+suffix] = (sum(r[key] for r in active if r["slow"] == is_slow)/count
                                    if known and count else None)
        result["excess"+suffix] = (result["slow"+suffix]-result["fast"+suffix]
                                   if known and 0 < slow < n else None)
    result["unitPeak"] = max(active, key=lambda r: r["units"])["unitPeak"]
    result["timePeak"] = (max(active, key=lambda r: r["selfMs"])["timePeak"]
                          if result["peakSelfMs"] is not None else None)
    return result


def frame_costs(db, where, params, frames):
    clean = {f["seq"]: f for f in frames if f["ms"] > 0 and f["tickEnd"] > f["tick"]
             and f["thread"] > 0 and not f["lost"] and f["reason"] not in ("warmup", "partial")}
    slow = sum(f["ms"] >= 18 for f in clean.values())
    ambiguous = ambiguous_spans(db, clean) if clean else set()
    result = dict(cleanFrames=len(clean), excludedFrames=len(frames)-len(clean),
                  slowFrames=slow, fastFrames=len(clean)-slow,
                  ambiguousThreadFrames=len(ambiguous), owner=[], other=[])
    if not clean:
        return result
    for f in clean.values():
        for role in ("ownerWork", "otherWork"):
            f[role] = dict(samples=0, timed=0, units=0, measuredSelfMs=None, measuredAllocated=None)
    # Keep a single operation's active frames in memory. Group by physical
    # thread first so complementary worker work cannot hide an overlap.
    rows = db.execute(f"""
        SELECT x.thread=f.thread AS owner,x.op,x.seq,x.thread,{RELATION},
               count(*) AS samples,count(x.selfTicks) AS timed,sum(x.count) AS units,
               CASE WHEN count(x.selfTicks)=count(*) THEN sum(x.selfTicks) END AS selfTicks,
               CASE WHEN count(x.selfAllocated)=count(*) THEN sum(x.selfAllocated) END AS selfAllocated
        FROM facts x JOIN frames f ON x.seq=f.seq WHERE {where}
        GROUP BY owner,x.op,x.seq,x.thread,{RELATION}
        ORDER BY owner,x.op,x.seq,x.thread,{RELATION}
    """, params)
    for (owner, op), group in groupby(rows, lambda r: (r["owner"], r["op"])):
        role = "owner" if owner else "other"
        active = []
        for seq, records in groupby(group, lambda r: r["seq"]):
            if seq not in clean:
                continue
            item = frame_operation(records, clean[seq], ambiguous, params["scale"])
            active.append(item)
            work = clean[seq][role+"Work"]
            for name in ("samples", "timed", "units"):
                work[name] += item[name]
            for key, label in (("selfMs", "measuredSelfMs"), ("selfAllocated", "measuredAllocated")):
                if item[key] is not None:
                    work[label] = (work[label] or 0) + item[key]
        if active:
            result[role].append(operation_distribution(op, active, len(clean), slow))
    def rank(row):
        excess = row["excessSelfMs"]
        if excess is not None:
            return 2, excess, row["peakSelfMs"]
        if row["peakSelfMs"] is not None:
            return 1, row["peakSelfMs"], row["peakUnits"]
        return 0, row["excessUnits"] or 0, row["peakUnits"]

    for role in ("owner", "other"):
        result[role].sort(key=rank, reverse=True)
    return result


def analyze(db, info, args):
    filters, where, frames = select(db, args)
    params = dict(filters, frames=len(frames), scale=1000/info["header"]["frequency"], limit=args.top)
    def query(sql):
        return [dict(r) for r in db.execute(sql, params)]

    def groups(columns, test="1", *, join="", extra="", full=False, group_by=None):
        return query(f"""
            SELECT {columns}, {METRICS} {extra} FROM facts x {join}
            WHERE {where} AND ({test}) GROUP BY {group_by or columns}
            ORDER BY selfMs DESC, units DESC, samples DESC, 1
            {'' if full else 'LIMIT :limit'}
        """)

    by_seq = {row["seq"]: row for row in groups("x.seq", full=True)}
    for f in frames:
        f["work"] = by_seq.get(f["seq"], dict(samples=0, units=0, timed=0))
    result = dict(capture=info, filters=filters, summary=frame_summary(frames), frames=frames,
                  top=args.top, operations=groups("x.op", full=True))
    result["frameCosts"] = frame_costs(db, where, params, frames)
    result["gauges"] = gauges(db, where, params)
    result["sites"] = groups("x.op,x.site")
    result["threads"] = groups("x.thread,x.op")
    result["entities"] = groups(ENTITY, "x.entity>=0", full=True)
    result["entityWork"] = groups(ENTITY + ",x.op,x.site", "x.entity>=0")
    result["sourceWork"] = groups(DETAIL, "x.source>=0")
    result["outcomes"] = groups("x.op,x.result")
    result["resources"] = groups(ENTITY + ",x.resource", "x.resource<>''", extra=""",
        min(x.frame) AS firstFrame, max(x.frame) AS lastFrame,
        sum(x.count) FILTER(WHERE x.result='created') AS created,
        sum(x.count) FILTER(WHERE x.result='released') AS released,
        sum(x.count) FILTER(WHERE x.result='hit') AS hits,
        sum(x.count) FILTER(WHERE x.result='miss') AS misses,
        sum(x.count) FILTER(WHERE x.result='failed') AS failed""")
    result["resourceWork"] = groups(DETAIL + ",x.result", "x.resource<>''")
    result["roots"] = groups("x.rootId,r.op,r.frame", "x.parent>0 OR x.id IN (SELECT parent FROM events)",
        join="LEFT JOIN events r ON r.id=x.rootId",
        extra=", count(DISTINCT x.thread) AS threads, max(x.depth) AS maxDepth")
    result["dependencies"] = groups("p.op AS cause,x.op",
        "x.parent<>0", join="LEFT JOIN events p ON p.id=x.parent",
        group_by="p.op,x.op",
        extra=""", sum(x.thread<>p.thread) AS threadHops, sum(x.seq<>p.seq) AS frameHops,
        sum(x.result='invalidated') AS invalidations""")
    result["crossEntity"] = groups(
        "r.generation AS fromGeneration,r.entity AS fromEntity,r.life AS fromLife,r.op AS origin,"
        + ENTITY + ",x.op",
        "r.entity>=0 AND x.entity>=0 AND (r.generation,r.entity,r.life)<>(x.generation,x.entity,x.life)",
        join="JOIN events r ON r.id=x.rootId",
        group_by="r.generation,r.entity,r.life,r.op," + ENTITY + ",x.op",
        extra=", min(x.id) AS example")
    result["deferred"] = query(f"""
        SELECT {EVENT}, p.frame AS parentFrame, p.thread AS parentThread, p.op AS parentOp,
               CASE WHEN x.start>0 AND p.start>0 AND x.start>=p.start+p.ticks
                    THEN (x.start-p.start-p.ticks)*:scale END AS gapMs
        FROM facts x JOIN events p ON p.id=x.parent
        WHERE {where} AND (x.thread<>p.thread OR x.seq<>p.seq OR p.result='queued')
        ORDER BY x.selfTicks DESC,x.id LIMIT :limit""")
    if args.event is not None:
        # Return every ancestor, including a different source, generation or thread.
        result["ancestry"] = query(f"""
            WITH RECURSIVE chain(id) AS (
              SELECT {int(args.event)} UNION ALL
              SELECT e.parent FROM events e JOIN chain c ON c.id=e.id WHERE e.parent<>0
            )
            SELECT {EVENT} FROM chain c JOIN facts x ON x.id=c.id ORDER BY x.depth""")
    if filters:
        result["events"] = query(f"""
            SELECT {EVENT} FROM facts x WHERE {where} ORDER BY x.seq,x.start,x.id LIMIT :limit""")
    result["candidates"] = candidates(db, where, params, groups, info["header"]["mode"])
    return result


def check_counts(db, path, info):
    """Check explicit fixture expectations across the entire closed capture."""
    require(info["closed"] and not info["truncated"] and not info["frameLosses"] and not info["endLosses"]
            and not info["discontinuities"] and not info["triggers"],
            "count checks require a closed capture without gaps, triggers or loss")
    rules = json.loads(path.read_text(encoding="utf-8-sig"))
    require(isinstance(rules, list) and 0 < len(rules) <= 256, "expected 1 to 256 count checks")
    columns = {"op", "site", "resource", "result", "generation", "frame", "entity", "life", "source", "sourceLife"}
    checks = []
    for rule in rules:
        require(isinstance(rule, dict) and set(rule) == {"match", "units"}, "expected match and units")
        match, expected = rule["match"], rule["units"]
        require(isinstance(match, dict) and "op" in match and match.keys() <= columns, "invalid operation selector")
        require(type(expected) is int and expected >= 0, "expected units must be a nonnegative integer")
        for key, value in match.items():
            require(type(value) is (str if key in ("op", "site", "resource", "result") else int),
                    f"invalid match.{key}")
        clause = " AND ".join(f"{key}=:{key}" for key in match)
        actual, example = db.execute(
            f"SELECT coalesce(sum(count),0), min(id) FROM events WHERE {clause}", match).fetchone()
        checks.append(dict(match=match, expected=expected, actual=actual, delta=actual-expected, example=example))
    return sorted(checks, key=lambda r: abs(r["delta"]), reverse=True)


def candidates(db, where, params, groups, mode):
    # Identical observed fields do not prove identical inputs. Count actual
    # invocations only. A counter of 10 draws isn't 10 duplicate submissions.
    repeats = [] if mode == "counters" else [dict(r) for r in db.execute(f"""
        SELECT {DETAIL}, x.frame,x.result,x.value,count(*) AS samples,
               sum(x.selfTicks)*:scale AS selfMs, min(x.id) AS example
        FROM facts x WHERE {where} AND (x.entity>=0 OR x.resource<>'')
        GROUP BY {DETAIL}, x.seq,x.result,x.value,x.bytes,x.count
        HAVING count(*)>1 ORDER BY selfMs DESC,samples DESC,example LIMIT :limit
    """, params)]
    unchanged = groups(DETAIL + ",x.result", "x.result='unchanged'", extra=", min(x.id) AS example")
    invalidations = groups(DETAIL + ",x.result", "x.result='invalidated'", extra=", min(x.id) AS example")
    # A worker can consume the job several frames later. Look through intermediates
    # and outside the current actor selection before labelling a missing receipt.
    db.executescript("""
        CREATE TEMP TABLE IF NOT EXISTS acknowledged (id INTEGER PRIMARY KEY);
        DELETE FROM acknowledged;
        INSERT INTO acknowledged WITH RECURSIVE chain(id) AS (
          SELECT parent FROM events WHERE parent>0
          AND result IN ('consumed','discarded','failed','rejected','applied')
          UNION
          SELECT e.parent FROM events e JOIN chain c ON c.id=e.id WHERE e.parent>0
        ) SELECT * FROM chain;
    """)
    pending = groups(DETAIL + ",x.result", """
        x.result IN ('queued','submitted') AND x.id NOT IN (SELECT id FROM acknowledged)
        AND (x.parent>0 OR EXISTS(SELECT 1 FROM events WHERE parent>0))""",
        extra=", min(x.id) AS example")
    return dict(repeated=repeats, unchanged=unchanged, invalidations=invalidations,
                noObservedReceipt=pending)


def per_frame(db, info, args, stream):
    """Uncapped per-frame attribution without retaining all the groups in memory."""
    filters, where, frames = select(db, args)
    params = dict(filters, frames=len(frames), scale=1000/info["header"]["frequency"])
    keys = "x.seq,x.frame," + DETAIL + ",x.thread,x.result"
    rows = db.execute(f"""
        SELECT {keys},count(*) AS samples,sum(x.count) AS units,count(x.inclusive) AS timed,
               sum(x.inclusive)*:scale AS inclusiveMs,sum(x.selfTicks)*:scale AS selfMs,
               sum(x.bytes) AS bytes,sum(x.selfAllocated) AS selfAllocated,
               count(x.selfAllocated) AS allocationSamples,min(x.value) AS minValue,max(x.value) AS maxValue,
               min(x.id) AS example
        FROM facts x WHERE {where} GROUP BY {keys} ORDER BY {keys}""", params)
    writer = csv.writer(stream)
    writer.writerow([column[0] for column in rows.description])
    writer.writerows(rows)


def chrome(db, info, args, stream):
    filters, where, frames = select(db, args)
    origin = frames[0]["tick"] if frames else 0
    scale = 1_000_000/info["header"]["frequency"]
    pid = info["header"]["pid"]
    stream.write('{"traceEvents":[')
    comma = ""
    def emit(event):
        nonlocal comma
        stream.write(comma + json.dumps(event, separators=(",", ":"), allow_nan=False))
        comma = ",\n"
    for f in frames:
        emit(dict(name="Frame", cat="frame", ph="X", pid=pid, tid="frames",
                  ts=(f["tick"]-origin)*scale, dur=(f["tickEnd"]-f["tick"])*scale,
                  args={k:f[k] for k in ("frame","generation","ms","cpuMs","gcMs","lost")}))
    sql = f"""SELECT x.*,f.tick AS frameStart,p.start AS parentStart,p.thread AS parentThread,
                     p.seq AS parentSeq
              FROM facts x JOIN frames f ON x.seq=f.seq LEFT JOIN events p ON p.id=x.parent
              WHERE {where} ORDER BY x.seq,x.start,x.id"""
    for e in db.execute(sql, filters):
        timed = e["inclusive"] is not None
        ts = ((e["start"] or e["frameStart"])-origin)*scale
        data = {k:e[k] for k in ("frame","generation","id","parent","rootId","source","sourceLife",
                                  "entity","life","resource","site","result","count","bytes","value",
                                  "allocated","selfAllocated","selfTicks")}
        evt = dict(name=e["op"], cat="work" if timed else "untimed", pid=pid, tid=e["thread"],
                   ts=ts, args=data)
        if timed:
            emit(dict(evt, ph="X", dur=e["ticks"]*scale))
        else:
            emit(dict(evt, ph="i", s="t"))
        if (timed and e["parentStart"] and e["start"] >= e["parentStart"]
                and (e["parentThread"] != e["thread"] or e["parentSeq"] != e["seq"])):
            flow = dict(name="cause", cat="causal", pid=pid, id=str(e["id"]))
            emit(dict(flow, ph="s", tid=e["parentThread"], ts=(e["parentStart"]-origin)*scale))
            emit(dict(flow, ph="f", tid=e["thread"], ts=ts, bp="e"))
    stream.write("]}\n")


def cell(value):
    if value is None or value == "":
        return "—"
    if isinstance(value, float):
        return f"{value:.5g}"
    return str(value).replace("|", "\\|").replace("\n", " ").replace("\r", " ")


def table(title, rows, columns=None):
    if not rows:
        return f"## {title}\n\nNo observations.\n"
    keys = list(rows[0]) if not columns else columns.split()
    out = [f"## {title}\n", "| " + " | ".join(keys) + " |", "| " + " | ".join(["---"]*len(keys)) + " |"]
    out.extend("| " + " | ".join(cell(r.get(k)) for k in keys) + " |" for r in rows)
    return "\n".join(out)+"\n"


def cost_tables(data):
    costs = data["frameCosts"]
    out = ["## Per-frame operation costs\n",
           f"{costs['slowFrames']} slow intervals (≥18 ms), {costs['fastFrames']} faster intervals, "
           f"{costs['excludedFrames']} excluded. Warmup, partial, lost and invalid intervals are excluded.\n"]
    if not costs["cleanFrames"]:
        return out + ["No complete, loss-free intervals for frame attribution.\n"]
    out.append("Excess is the slow mean minus the faster mean. Quiet intervals contribute zero. "
               "Self time measures elapsed work, including waits. Only the frame CPU field measures thread CPU. "
               "Other threads may run in parallel. A missing observation leaves that operation's cost unavailable. "
               "Peak shares are amounts in the stated metric. Differences describe these recorded intervals "
               "and cannot establish causality.\n")
    if costs["ambiguousThreadFrames"]:
        out.append(f"**Overlapping or out-of-frame spans** affected {costs['ambiguousThreadFrames']} "
                   "thread and frame combinations. Their costs are withheld here. Raw totals elsewhere can overlap.\n")
    for role, title in (("owner", "Frame owner"), ("other", "Other threads combined")):
        rows = costs[role][:data["top"]]
        if not rows:
            continue
        out.append(table(title, rows, "op activeFrames meanUnits p95Units peakUnits excessUnits fastSelfMs slowSelfMs "
                         "excessSelfMs p95SelfMs peakSelfMs p95SelfAllocated peakSelfAllocated"))
        peaks = []
        for row in rows:
            for metric, key in (("units", "unitPeak"), ("self ms", "timePeak")):
                if row[key]:
                    peaks.append(dict(op=row["op"], metric=metric, **row[key]))
        out.append(table(title+" · largest entity and its leading source at each peak", peaks))
    return out


def markdown(data):
    info = data["capture"]
    hdr = info["header"]
    out = [f"# Work trace {cell(hdr['session'])}\n",
           f"Mode {cell(hdr['mode'])}, build {cell(hdr.get('build'))}, {info['frames']} frames. "
           f"End marker {info['closed']}, truncated {info['truncated']}, frame losses {info['frameLosses']}, "
           f"end losses {cell(info['endLosses'])}, "
           f"discontinuities {info['discontinuities']}, missing parents {info['missingParents']}, "
           f"missing roots {info['missingRoots']}, conflicting roots {info['conflictingRoots']}.\n",
           f"Filters {cell(data['filters'])}. Top {data['top']} rows by slow-frame excess for frame costs, "
           "otherwise by observed self time then count. "
           "Frame totals cover entire selected frames. Work totals follow the event filters. "
           "Thread times can overlap. A dash means unavailable.\n",
           table("Frame coverage", [data["summary"]])]
    intervals = (r for r in data["frames"] if r["reason"] not in ("partial", "warmup"))
    peaks = sorted(intervals, key=lambda r: r["ms"], reverse=True)[:min(data["top"],10)]
    if hdr["mode"] == "counters":
        out.append("Counters combine equivalent keys. Units count work. The last value in a bucket "
                   "cannot identify every part or resource type. Duplicate detection is unavailable. "
                   "Select Full for individual spans and parents.\n")
    if not info["closed"]:
        out.append("This file has no end marker. Results cover complete records available at read time.\n")
    out.append(table("Longest frame intervals",
                     [dict(f, ownerMs=f.get("ownerWork", {}).get("measuredSelfMs"),
                           otherMs=f.get("otherWork", {}).get("measuredSelfMs")) for f in peaks],
                     "generation frame ms cpuMs gcMs allocated lost ownerMs otherMs reason"))
    out.extend(cost_tables(data))
    if data.get("expectations"):
        out.append(table("Expected work across the whole capture", data["expectations"]))
    if info["triggers"]:
        out.append(table("Triggers", info["triggers"]))
    if data["gauges"]:
        out.append(table("Gauge readings and pass samples", data["gauges"]))
    cost = " samples units perFrame timed inclusiveMs selfMs selfAllocated bytes"
    owner = "generation entity life"
    event = "id rootId parent frame thread source sourceLife entity life op site resource result count selfMs"
    for key, title, cols in [
        ("ancestry", "Causal chain", event), ("events", "Selected events", event),
        ("operations", "Operations", "op"+cost), ("sites", "Call sites", "op site"+cost),
        ("threads", "Threads", "thread op"+cost), ("entities", "Entities", owner+cost),
        ("entityWork", "Entity work", owner+" op site"+cost),
        ("sourceWork", "Source to target", "source sourceLife "+owner+" op resource"+cost),
        ("resources", "Resource lifetime", owner+" resource created released hits misses failed firstFrame lastFrame bytes"),
        ("resourceWork", "Resource operations", owner+" resource op site result"+cost),
        ("outcomes", "Results", "op result"+cost),
        ("roots", "Causal roots", "rootId op frame threads activeFrames maxDepth"+cost),
        ("dependencies", "Dependencies", "cause op threadHops frameHops invalidations"+cost),
        ("crossEntity", "Work linked to a different root entity",
         "example fromGeneration fromEntity fromLife origin "+owner+" op"+cost),
        ("deferred", "Deferred and worker events", "parentOp parentFrame parentThread gapMs "+event),
    ]:
        if data.get(key):
            rows = data[key] if key == "ancestry" else data[key][:data["top"]]
            out.append(table(title, rows, cols))
    out.append("## Investigation candidates\n\nVerify each candidate against the expected work for this scene. "
               "A missing receipt may be outside the capture or uninstrumented. Repetition can be required.\n")
    for key, title in [("repeated","Repeated observed inputs"), ("unchanged","Reported unchanged"),
                       ("invalidations","Reported invalidations"), ("noObservedReceipt","No observed terminal descendant")]:
        rows = data["candidates"][key]
        fields = "example frame " if key == "repeated" else "example "
        out.append(table(title, rows, fields+"source sourceLife "+owner+" op site resource result samples selfMs"))
    return "\n".join(out)


def output(args, data, render):
    if args.json:
        args.json.write_text(json.dumps(data, indent=2, allow_nan=False)+"\n", encoding="utf-8")
    if args.markdown:
        args.markdown.write_text(render(data), encoding="utf-8")
    elif not args.json:
        print(render(data))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path, nargs="?", help="defaults to the latest installed client capture")
    for key in ("entity", "life", "source", "source-life", "generation", "frame", "event"):
        parser.add_argument("--"+key, type=int, dest="sourceLife" if key == "source-life" else key)
    parser.add_argument("--expect", type=Path, help="assert exact units on the whole capture using a fixture JSON")
    parser.add_argument("--resource")
    parser.add_argument("--op")
    parser.add_argument("--include-boundaries", action="store_true",
                        help="include warmup and partial frames for diagnostics")
    parser.add_argument("--per-frame", type=Path, help="unlimited grouped work CSV")
    parser.add_argument("--top", type=int, default=25)
    for key in ("markdown", "json", "chrome"):
        parser.add_argument("--"+key, type=Path)
    args = parser.parse_args(argv)
    try:
        if args.trace is None:
            logs = (Path(__file__).resolve().parents[4] / ".cache/alloy-host/bin/"
                    "NWNAnalog.AlloyHost/release_win-x64/host-data/logs")
            args.trace = max(logs.glob("work-*.jsonl"), key=lambda p: p.stat().st_mtime_ns, default=None)
            require(args.trace is not None, f"No work captures in {logs}. Enable Work capture in General > Performance.")
        require(args.top > 0, "--top must be positive")
        paths = [p.resolve() for p in (args.trace,args.expect,args.markdown,args.json,args.chrome,args.per_frame) if p]
        require(len(paths)==len(set(paths)), "inputs and outputs must be distinct")
        with capture(args.trace) as (db, info):
            data = analyze(db, info, args)
            if args.expect:
                data["expectations"] = check_counts(db, args.expect, info)
            if args.per_frame:
                with args.per_frame.open("w", encoding="utf-8", newline="") as stream:
                    per_frame(db, info, args, stream)
            if args.chrome:
                with args.chrome.open("w", encoding="utf-8") as stream:
                    chrome(db, info, args, stream)
            output(args, data, markdown)
            if any(r["delta"] for r in data.get("expectations", [])):
                parser.exit(1, "Observed work differs from expected counts. See the report.\n")
    except (ValueError, OSError, sqlite3.Error) as ex:
        parser.error(str(ex))


if __name__ == "__main__":
    main()
