#!/usr/bin/env python3
"""Counts the same session files independently of the app and compares whole-history figures.

Shares no code with the app: Python's json, the zstd command and Python's sqlite3 stand in for the
app's own readers. Usage: verify.py REPORT.json PRICES.json CUTOFF [source ...]
  REPORT  output of `Dieshan --report --prices PRICES`; may still be being written
  PRICES  a download of https://models.dev/api.json
  CUTOFF  unix time just before the report was started: live sessions grow between the two counts, so
          a source with files changed later may differ slightly.
Checks daily totals, the findings of a past week, tokens, requests, one-hour cache writes, cost, cache savings, sessions, active time, tool calls.
"""
import collections, concurrent.futures as cf, datetime, json, multiprocessing as mp, os, sqlite3, subprocess, sys, time

H = os.path.expanduser("~")
def walk(d, *ext):
    return sorted(os.path.join(r, f) for r, _, n in os.walk(H + d) for f in n if f.endswith(ext))
def lines(f):
    if f.endswith((".zst", ".zstd")):
        p = subprocess.Popen(["zstd", "-dcq", f], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=1 << 20)
        yield from p.stdout
        p.wait()
    else:
        with open(f, "rb") as h: yield from h
def stamp(s): return int(datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp())
def bare(m): return (m or "").split("/")[-1]
def openro(f):
    live = os.path.exists(f + "-wal") and os.path.getsize(f + "-wal") > 0
    return sqlite3.connect(f"file:{f.replace('?', '%3f')}?" + ("mode=ro&readonly_shm=1" if live else "immutable=1"), uri=True)

# Each reader returns ({request: [(input, output, read, write, write1h), time, model, session]}, {tool call ids})

def claude(f):
    out, tools = {}, set()
    for l in lines(f):
        if b'"usage"' not in l or b'"assistant"' not in l: continue
        try: o = json.loads(l)
        except ValueError: continue
        m = o.get("message") or {}
        if o.get("type") != "assistant" or m.get("model") == "<synthetic>" or not m.get("id") or not m.get("usage"): continue
        u = m["usage"]
        t = tuple(u.get(k) or 0 for k in ("input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"))
        t += ((u.get("cache_creation") or {}).get("ephemeral_1h_input_tokens") or 0,)
        if isinstance(m.get("content"), list): tools |= {c["id"] for c in m["content"] if isinstance(c, dict) and c.get("type") == "tool_use"}
        if m["id"] in out: out[m["id"]][0] = tuple(map(max, out[m["id"]][0], t))
        else: out[m["id"]] = [t, stamp(o["timestamp"]), m.get("model") or "", o.get("sessionId")]
    return out, tools

def codex(f):
    recs, counts, last, tools, sess, model = {}, {}, None, set(), None, ""
    def split(u):
        c, w = u.get("cached_input_tokens", 0), u.get("cache_write_input_tokens", 0) or 0
        return (max(0, u["input_tokens"] - c - w), u["output_tokens"], c, w, 0)
    for l in lines(f):
        h = l[:256]
        if sess is None and b'"session_meta"' in h:
            p = json.loads(l)["payload"]; sess = p.get("session_id") or p.get("id")
        elif b'"turn_context"' in h and not recs: model = json.loads(l)["payload"].get("model") or model
        elif b'"token_usage_record"' in h:
            o = json.loads(l); p = o["payload"]
            if p.get("model"): model = p["model"]
            recs[p["response_id"]] = [split(p["usage"]), stamp(o["timestamp"]), model, sess]
        elif not recs and b'"token_count"' in h:
            o = json.loads(l); i = o["payload"].get("info")
            if not i: continue
            t = i["total_token_usage"]; k = (t["input_tokens"], t["output_tokens"], t["total_tokens"])
            if k != last: counts[(o["timestamp"],) + k] = [split(i["last_token_usage"]), stamp(o["timestamp"]), model, sess]
            last = k
        elif b'"response_item"' in h and b'_call"' in h and b'_call_output"' not in h:
            p = json.loads(l)["payload"]
            if p.get("type", "").endswith("_call") and (p.get("call_id") or p.get("id")): tools.add(p.get("call_id") or p["id"])
    return {k: v for k, v in {**recs, **counts}.items() if sum(v[0][:4])}, tools

def dsh(f):
    out, tools, sess = {}, set(), None
    for l in lines(f):
        h = l[:80]
        if sess is None and b'"type":"session"' in h:
            o = json.loads(l); sess = o.get("parentSession") if o.get("delegationDepth") else o.get("id")
        elif b'"tool/call"' in h:
            o = json.loads(l); tools.add((o["data"]["callId"], o["time"]))
        elif b'"assistant/message"' in h:
            try: o = json.loads(l); d = o["data"]
            except ValueError: continue
            u = d.get("usage")
            if u: out[d["message"]["id"]] = [tuple(u.get(k, 0) for k in ("inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens")) + (0,),
                                             o["time"] // 1000, bare((d["message"].get("source") or {}).get("model")), sess]
    return out, tools

def fields(b):
    i, out = 0, {}
    def vi():
        nonlocal i
        r = s = 0
        while True:
            x = b[i]; i += 1; r |= (x & 127) << s; s += 7
            if x < 128: return r
    while i < len(b):
        k = vi()
        if k & 7 == 0: v = vi()
        elif k & 7 == 2: n = vi(); v = b[i:i + n]; i += n
        elif k & 7 == 1: v = b[i:i + 8]; i += 8
        else: v = b[i:i + 4]; i += 4
        out.setdefault(k >> 3, v)
    return out

def antigravity(f):
    db, out, tools, own = openro(f), {}, set(), os.path.basename(f)[:-3]
    root = own
    for (d,) in db.execute("select data from trajectory_metadata_blob limit 1"): root = (fields(d).get(6) or b"").decode() or own
    for (d,) in db.execute("select metadata from steps"):
        s = fields(d or b"")
        if isinstance(s.get(4), bytes):
            c = fields(s[4])
            if c.get(1) and c.get(2) and isinstance(s.get(1), bytes): tools.add((own, bytes(c[1])))
    for (d,) in db.execute("select data from gen_metadata"):
        u = fields(fields(d).get(1, b"")).get(4)
        if not u: continue
        u = fields(u)
        # Time is left to the app here; everything else is recounted.
        g = fields(fields(d)[1]); shown = (g.get(21) or b"").decode().split(" (")[0]; model = (g.get(19) or b"").decode()
        if shown:
            w = shown.lower().split()
            v = (model.split("-") + [""])[1]
            if w[0] == "gemini" and not any(c.isdigit() for c in shown) and v[:1].isdigit(): w.insert(1, v)
            model = "-".join(w).replace(".", "-" if w[0] == "claude" else ".")
        if u.get(11) or u.get(7): out[bytes(u.get(11) or u.get(7))] = [tuple(u.get(k, 0) for k in (2, 3, 5, 4)) + (0,), None, model, root]
    return out, tools

def opencode(f):
    db, out, tools = openro(f), {}, set()
    for i, d, t, s, p in db.execute("select m.id,m.data,m.time_created,s.id,s.parent_id from message m join session s on s.id=m.session_id union "
                                    "select m.id,m.data,m.time_created,s.id,s.parent_id from session_message m join session_v2 s on s.id=m.session_id where m.type='assistant'"):
        o = json.loads(d); k = o.get("tokens")
        for c in o.get("content") or []:
            if isinstance(c, dict) and c.get("type") == "tool" and c.get("id") and c.get("name"): tools.add(c["id"])
        if not k: continue
        c = k.get("cache") or {}
        v = (k["input"], k["output"] + k.get("reasoning", 0), c.get("read", 0), c.get("write", 0), 0)
        if not sum(v): continue
        if i in out: out[i][0] = tuple(map(max, out[i][0], v))
        else: out[i] = [v, t // 1000, bare(o.get("modelID") or (o.get("model") or {}).get("id")), p or s]
    for (d,) in db.execute("select data from part"):
        o = json.loads(d)
        if o.get("type") == "tool" and o.get("callID"): tools.add(o["callID"])
    return out, tools

SOURCES = {
    "Claude Code": (claude, lambda: walk("/.claude/projects", ".jsonl")),
    "Codex": (codex, lambda: walk("/.codex/sessions", ".jsonl", ".zst") + walk("/.codex/archived_sessions", ".jsonl", ".zst")),
    "dsh": (dsh, lambda: walk("/.dsh/sessions", ".jsonl.zstd")),
    "Antigravity": (antigravity, lambda: walk("/.gemini/antigravity/conversations", ".db") + walk("/.gemini/antigravity-cli/conversations", ".db")),
    "opencode": (opencode, lambda: [H + "/.local/share/opencode/opencode.db"]),
}

def price(api, model, claude):
    """Rates for a maker's own model: list of (over, input, output, read, write, write1h)."""
    for maker in ("anthropic", "openai", "google", "deepseek"):
        c = api[maker]["models"].get(model, {}).get("cost")
        if c:
            tiers = [(0, c)] + [(t["tier"]["size"], t) for t in c.get("tiers", []) if t["tier"]["type"] == "context"]
            return [(o, t["input"], t["output"], t.get("cache_read", t["input"]), t.get("cache_write", t["input"]), 2 * t["input"]) for o, t in tiers]

def findings(seen, week, theirs):
    """What the window calls findings, recounted for a week that is over. Returns the names of those that differ."""
    a, b = week
    inside = sorted((v[1], sum(v[0][:4]), v[3]) for v in seen.values() if a <= v[1] < b)
    if not inside: return [] if not theirs["total"] else ["findings"]
    total, sessions = sum(n for _, n, _ in inside), collections.Counter()
    for _, n, s in inside: sessions[s] += n
    best, start, last = (0, 0, 0), inside[0][0], inside[0][0]
    for t, _, _ in inside:
        if t - last > 900: start = t
        last = t
        if t - start > best[0]: best = (t - start, start, t)
    mine = {"total": total, "before": sum(sum(v[0][:4]) for v in seen.values() if a - (b - a) <= v[1] < a),
            "night": sum(n for t, n, _ in inside if time.localtime(t).tm_hour < 6) / total, "topSession": max(sessions.values()), "stretch": list(best[1:])}
    # Conversations are ranked by cost where there are prices, so tokens only settle it without them.
    bad = [k for k in mine if k in theirs and (abs(mine[k] - theirs[k]) > 1e-9 if k == "night" else mine[k] != theirs[k])
           and not (k == "before" and theirs[k] == -1)]
    for k in mine: print(f"    {'!' if k in bad else ' '} week {k:10} app {theirs.get(k)} verify {mine[k]}")
    return ["week " + k for k in bad]

if __name__ == "__main__":
    api, cutoff, ok = json.load(open(sys.argv[2])), float(sys.argv[3]), True
    with cf.ProcessPoolExecutor(5 if len(sys.argv) > 4 else 10, mp_context=mp.get_context("fork")) as ex:
        for name in sys.argv[4:] or SOURCES:
            fn, find = SOURCES[name]
            files, seen, tools, conflicts = find(), {}, set(), 0
            for part, t in ex.map(fn, files, chunksize=16):
                tools |= t
                for k, v in part.items():
                    if k in seen:
                        conflicts += seen[k][3] != v[3]
                        seen[k][0] = tuple(map(max, seen[k][0], v[0]))
                    else: seen[k] = v
            while not os.path.exists(sys.argv[1]): time.sleep(0.5)
            app = json.load(open(sys.argv[1]))
            a = app["clients"][name]
            mine = {k: sum(v[0][i] for v in seen.values()) for i, k in enumerate(("input", "output", "cacheRead", "cacheWrite", "cacheWrite1h"))}
            theirs = dict(a["files"])
            mine["requests"], theirs["requests"] = len(seen), a["requests"]
            mine["sessions"], theirs["sessions"] = len({v[3] for v in seen.values()}), a["sessions"]
            mine["toolCalls"], theirs["toolCalls"] = len(tools), a["toolCalls"]
            if name != "Antigravity":
                mine["activeMinutes"], theirs["activeMinutes"] = 5 * len({v[1] // 300 for v in seen.values()}), a["activeMinutes"]
            bad = []
            if name != "Antigravity":
                days = collections.Counter()
                for v in seen.values(): days[time.strftime("%Y-%m-%d", time.localtime(v[1]))] += sum(v[0][:4])
                # Files still being written only touch the last days.
                late = time.strftime("%Y-%m-%d", time.localtime(cutoff - 86400))
                off = [d for d in days.keys() | a["days"].keys() if d < late and days[d] != a["days"].get(d, 0)]
                if off: bad.append("days"); print("    ! days that differ:", sorted(off)[:5])
                mine["daysCompared"] = theirs["daysCompared"] = sum(d < late for d in days)
                bad += findings(seen, app["week"], a["findings"])
            costs, saved, other = collections.Counter(), 0, collections.Counter()
            for (i, o, r, w, w1), _, m, _ in seen.values():
                p = price(api, m, name == "Claude Code")
                if not p: other[m] += 1; continue
                _, pi, po, pr, pw, ph = [x for x in p if x[0] == 0 or i + r + w > x[0]][-1]
                n = i * pi + r * pr + (w - w1) * pw + w1 * ph
                costs[m] += (n + o * po) / 1e6; saved += (i + r + w) * pi / 1e6 - n / 1e6
            mine["cost"], theirs["cost"] = sum(costs.values()), sum(a["costs"].get(m, 0) for m in costs)
            if not other: mine["saved"], theirs["saved"] = saved, a["saved"]
            live = sum(os.path.getmtime(f) > cutoff for f in files)
            bad += [k for k in mine if abs(mine[k] - theirs[k]) > (abs(theirs[k]) * 0.002 if live else 1e-6 * abs(theirs[k]))]
            ok &= not bad
            print(f"{'OK ' if not bad else 'BAD'} {name}: files {len(files)}, changed since {live}, copied requests under another session {conflicts}")
            for k in mine: print(f"    {'!' if k in bad else ' '} {k:13} app {theirs[k]:>18,.6g} verify {mine[k]:>18,.6g}" if isinstance(mine[k], float) else f"    {'!' if k in bad else ' '} {k:13} app {theirs[k]:>18,} verify {mine[k]:>18,}")
            if other: print("      cost left out, not in a maker's list (requests):", dict(other.most_common(6)))
    sys.exit(not ok)
