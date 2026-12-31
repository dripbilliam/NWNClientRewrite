"""Read v1 work traces one frame at a time. SQLite holds the cross-frame index."""

import json
import math
import sqlite3
from contextlib import contextmanager
from pathlib import Path


def require(ok, message):
    if not ok:
        raise ValueError(message)


def integer(obj, key, minimum=0):
    n = obj.get(key)
    require(type(n) is int and minimum <= n < 2**63, f"bad {key}: {n!r}")
    return n


def number(obj, key):
    n = obj.get(key)
    require(type(n) in (int, float) and math.isfinite(n), f"bad {key}: {n!r}")
    return n


def label(obj, key, required=False):
    s = obj.get(key)
    if s is None and not required:
        return ""
    require(isinstance(s, str) and (not required or s.strip()), f"bad {key}: {s!r}")
    return s


def event_values(e, seq, generation, frame):
    require(isinstance(e, dict), "expected event object")
    id_ = integer(e, "id", 1)
    parent = integer(e, "parent")
    require(parent != id_, f"event {id_} is its own parent")
    return (
        id_, parent, integer(e, "root"), seq, generation, frame,
        integer(e, "thread"), integer(e, "start"), integer(e, "ticks"),
        integer(e, "allocated", -1), label(e, "op", True),
        integer(e, "entity", -1), integer(e, "life", -1),
        integer(e, "source", -1), integer(e, "sourceLife", -1),
        label(e, "resource"), label(e, "site"), label(e, "result"),
        integer(e, "bytes"), integer(e, "count"), number(e, "value"),
    )


SCHEMA = """
PRAGMA journal_mode=OFF;
PRAGMA temp_store=FILE;
CREATE TABLE events (
  id INTEGER PRIMARY KEY, parent INTEGER, root INTEGER, seq INTEGER, generation INTEGER,
  frame INTEGER, thread INTEGER, start INTEGER, ticks INTEGER, allocated INTEGER,
  op TEXT, entity INTEGER, life INTEGER, source INTEGER, sourceLife INTEGER,
  resource TEXT, site TEXT, result TEXT, bytes INTEGER, count INTEGER, value REAL
);
CREATE TABLE frames (
  seq INTEGER PRIMARY KEY, generation INTEGER, frame INTEGER, ms REAL, tick INTEGER,
  tickEnd INTEGER, thread INTEGER, cpuMs REAL, allocated INTEGER, gcMs REAL, lost INTEGER,
  reason TEXT, UNIQUE(generation,frame)
);
"""


def ingest(db, path):
    db.executescript(SCHEMA)
    header, end, triggers = None, None, []
    truncated = False
    seq = 0
    gaps = lost = 0
    previous = None
    # Bound a live read at its starting size. Only a complete JSON line
    # can enter a report. Closed comparisons still require the footer.
    with Path(path).open("rb") as stream:
        remaining = stream.seek(0, 2)
        stream.seek(0)
        line_no = 0
        while remaining:
            line_no += 1
            line = stream.readline(remaining)
            remaining -= len(line)
            if not line or not line.endswith(b"\n"):
                truncated = True
                break
            try:
                row = json.loads(line)
                require(isinstance(row, dict), "expected object")
                kind = row.get("kind")
                require(end is None, "data after end")
                if not header:
                    require(kind == "header" and integer(row, "version") == 1,
                            "expected v1 trace header")
                    integer(row, "frequency", 1)
                    integer(row, "pid")
                    label(row, "mode", True)
                    label(row, "session", True)
                    header = row
                elif kind == "trigger":
                    triggers.append(dict(frame=integer(row, "frame"), reason=label(row, "reason")))
                elif kind == "end":
                    end = integer(row, "lost")
                    truncated = row.get("truncated", False)
                    require(type(truncated) is bool, "invalid end.truncated")
                elif kind == "frame":
                    seq += 1
                    gen = integer(row, "generation")
                    frame = integer(row, "frame")
                    if previous and (gen == previous[0] and frame != previous[1] + 1):
                        gaps += 1
                    previous = (gen, frame)
                    losses = integer(row, "lost")
                    lost += losses
                    start = integer(row, "tick")
                    finish = integer(row, "tickEnd", start)
                    reason = label(row, "reason")
                    if reason and reason not in ("partial", "warmup"):
                        triggers.append(dict(frame=frame, reason=reason))
                    db.execute("INSERT INTO frames VALUES(?,?,?,?,?,?,?,?,?,?,?,?)", (
                        seq, gen, frame, number(row, "ms"), start, finish, integer(row, "thread"),
                        number(row, "cpuMs"), integer(row, "allocated", -1), number(row, "gcMs"),
                        losses, reason))
                    require(isinstance(row.get("events"), list), "expected events array")
                    db.executemany("INSERT INTO events VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                                   (event_values(e, seq, gen, frame) for e in row["events"]))
                else:
                    raise ValueError(f"unknown record {kind!r}")
            except (ValueError, sqlite3.IntegrityError, OverflowError) as ex:
                raise ValueError(f"{path}:{line_no}: {ex}") from ex
    require(seq or (header and header["mode"] == "hitch" and end is not None), f"{path}: no frames")
    return dict(header=header, frames=seq, triggers=triggers, frameLosses=lost, endLosses=end,
                discontinuities=gaps, closed=end is not None, truncated=truncated)


# The parent records may arrive after their children. Causal edges can cross threads,
# frames and generations. Only contained same-thread children contribute to self cost.
# Use the running maximum end rather than LAG(end) to handle overlapping siblings.
INDEX = """
CREATE INDEX by_parent ON events(parent);
CREATE TABLE lineage (id INTEGER PRIMARY KEY, rootId INTEGER, depth INTEGER);
INSERT INTO lineage
WITH RECURSIVE tree(id,rootId,depth) AS (
  SELECT e.id, coalesce(nullif(e.root,0),nullif(e.parent,0),e.id), 0
  FROM events e LEFT JOIN events p ON p.id=e.parent WHERE p.id IS NULL
  UNION ALL
  SELECT c.id, tree.rootId, tree.depth+1 FROM tree JOIN events c ON c.parent=tree.id
)
SELECT * FROM tree;

CREATE TABLE enclosed (id INTEGER PRIMARY KEY, childTicks INTEGER, childAlloc INTEGER);
INSERT INTO enclosed
WITH spans AS (
  SELECT c.parent, c.start, c.start+c.ticks AS finish, c.allocated,
         max(c.start+c.ticks) OVER (
            PARTITION BY c.parent ORDER BY c.start,c.id
            ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS previousEnd
  FROM events c JOIN events p ON p.id=c.parent
  WHERE c.thread=p.thread AND c.ticks>0
        AND c.start>=p.start AND c.start+c.ticks<=p.start+p.ticks
)
SELECT parent, sum(max(0,finish-max(start,ifnull(previousEnd,start)))),
       CASE WHEN min(allocated)>=0 AND max(ifnull(previousEnd,0)>start)=0
            THEN sum(allocated) END
FROM spans GROUP BY parent;

CREATE VIEW facts AS
SELECT e.*, l.rootId, l.depth,
       CASE WHEN e.ticks>0 THEN e.ticks END AS inclusive,
       CASE WHEN e.ticks>0 THEN e.ticks-ifnull(n.childTicks,0) END AS selfTicks,
       CASE WHEN e.allocated<0 THEN NULL
            WHEN n.id IS NULL THEN e.allocated
            WHEN n.childAlloc<=e.allocated THEN e.allocated-n.childAlloc END AS selfAllocated
FROM events e JOIN lineage l ON e.id=l.id LEFT JOIN enclosed n ON n.id=e.id;
"""


@contextmanager
def capture(path):
    # An empty filename creates a private temporary database deleted on close.
    db = sqlite3.connect("")
    db.row_factory = sqlite3.Row
    try:
        info = ingest(db, path)
        db.executescript(INDEX)
        require(db.execute("SELECT (SELECT count(*) FROM lineage)=(SELECT count(*) FROM events)")
                .fetchone()[0], "cycle in trace parents")
        info.update(dict(db.execute("""
          SELECT count(*) AS events, (SELECT count(DISTINCT generation) FROM frames) AS generations,
                 count(*) FILTER (WHERE e.parent>0 AND p.id IS NULL) AS missingParents,
                 count(*) FILTER (WHERE e.root>0 AND r.id IS NULL) AS missingRoots,
                 count(*) FILTER (WHERE e.root>0 AND e.root<>l.rootId) AS conflictingRoots
          FROM events e JOIN lineage l ON e.id=l.id LEFT JOIN events p ON e.parent=p.id
          LEFT JOIN events r ON r.id=e.root
        """).fetchone()))
        yield db, info
    finally:
        db.close()


def frame_summary(rows):
    valid = [r for r in rows if r["reason"] not in ("warmup", "partial") and r["ms"] > 0]
    times = sorted(r["ms"] for r in valid)
    n = len(times)
    def percentile(p):
        return times[math.ceil(p*n/100)-1] if n else None
    def mean(key):
        values = [r[key] for r in valid if r[key] >= 0]
        return sum(values)/len(values) if values else None
    return dict(frames=len(rows), measured=n, meanMs=sum(times)/n if n else None,
                p50Ms=percentile(50), p95Ms=percentile(95), p99Ms=percentile(99),
                maxMs=max(times, default=None), atLeast18Ms=sum(t >= 18 for t in times),
                meanCpuMs=mean("cpuMs"), meanGcMs=mean("gcMs"), meanAllocated=mean("allocated"))
