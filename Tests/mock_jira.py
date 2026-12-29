"""A pretend Jira for the tests. It answers from memory and remembers what it was sent."""
import base64, json, re, socketserver, struct, sys, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

ME = {"accountId": "me-1", "displayName": "Sam Lee"}
MAYA = {"accountId": "maya-1", "displayName": "Maya R."}
CAT = {"To do": "new", "In progress": "indeterminate", "In review": "indeterminate", "Completed": "indeterminate", "Done": "done"}
TYPES = [("Task", 0), ("Bug", 0), ("Story", 0), ("Product Epic", 1), ("Product Feature", 2)]
log = []

class Server(ThreadingHTTPServer):
    def server_bind(self):   # without looking up this computer's name, which makes macOS ask about the local network
        socketserver.TCPServer.server_bind(self); self.server_name, self.server_port = self.server_address[:2]

def doc(*blocks): return {"type": "doc", "version": 1, "content": list(blocks)}
def p(*parts): return {"type": "paragraph", "content": [x if isinstance(x, dict) else {"type": "text", "text": x} for x in parts]}

def issue(key, summary, status, kind="Task", priority="Medium", assignee=ME, reporter=MAYA, due=None, parent=None, labels=(), text=None):
    return {"id": key.split("-")[1], "key": key, "summary": summary, "status": status, "kind": kind, "priority": priority, "assignee": assignee,
            "reporter": reporter, "due": due, "parent": parent, "labels": list(labels), "description": text, "points": None, "comments": [], "links": []}

def picture(w, h, bars, color):
    """A small bar chart as a PNG."""
    rows = []
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            n = x * len(bars) // w; inside = 0.18 < (x * len(bars) / w) % 1 < 0.82 and h - y < 24 + bars[n] * (h - 60) and h - y > 24
            row += bytes(color if inside else (226, 229, 235) if (h - y) % 60 == 24 else (250, 250, 252))
        rows.append(bytes(row))
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(rows))) + part(b"IEND", b"")

# id: issue, name, type, content, size to report, id at the file service
FILES = {
    "501": ("OPS-412", "errors-during-rotation.png", "image/png", picture(760, 300, [.2, .25, .2, .9, 1, .7, .3, .2, .22, .2], (214, 84, 60)), None, "aaaa1111-0000-4000-8000-000000000501"),
    "502": ("OPS-412", "after-the-fix.png", "image/png", picture(760, 300, [.2, .25, .2, .22, .25, .2, .24, .2, .22, .2], (52, 120, 246)), None, "aaaa1111-0000-4000-8000-000000000502"),
    "503": ("OPS-412", "restart.log", "text/plain", b"10:02 pool drained\n10:03 password reloaded\n", None, "aaaa1111-0000-4000-8000-000000000503"),
    "504": ("OPS-412", "database-dump.zip", "application/zip", b"PK", 48_200_000, "aaaa1111-0000-4000-8000-000000000504"),
    "601": ("OPS-398", "image.png", "image/png", picture(200, 100, [.5, 1], (200, 60, 60)), None, "bbbb2222-0000-4000-8000-000000000601"),
    "602": ("OPS-398", "image.png", "image/png", picture(200, 100, [1, .5], (60, 60, 200)), None, "bbbb2222-0000-4000-8000-000000000602"),
}
def media(n, **more): return {"type": "media", "attrs": {"type": "file", "id": FILES[n][5], "collection": "", "alt": FILES[n][1], **more}}
def shown(n, w, h): return {"type": "mediaSingle", "attrs": {"layout": "center"}, "content": [media(n, width=w, height=h)]}

ISSUES = {i["key"]: i for i in [
    issue("OPS-412", "Rotate database credentials without a restart", "In progress", priority="High", due="2026-12-28", parent="OPS-380", labels=["secrets", "database"],
          text=doc(p("Services read their password once at startup, so every rotation needs a rolling restart."),
                   {"type": "bulletList", "content": [{"type": "listItem", "content": [p("Reload the secret when it changes")]},
                                                      {"type": "listItem", "content": [p("Keep old connections open until they ", {"type": "text", "text": "drain", "marks": [{"type": "strong"}]})]}]})),
    issue("OPS-398", "Canary analysis passes when metrics are missing", "In progress", "Bug", "Highest", due="2026-12-24", parent="OPS-366", text=doc(p("The dashboard says all is well:"), shown("602", 200, 100), {"type": "mediaGroup", "content": [media("601")]})),
    issue("OPS-405", "Create a service from the developer portal", "In review", "Story", parent="OPS-352", reporter=ME),
    issue("OPS-420", "Move build cache to object storage", "To do", due="2027-01-06", parent="OPS-419"),
    issue("OPS-431", "Alert when a secret is close to expiry", "To do", parent="OPS-380"),
    issue("OPS-417", "Alert links open the wrong dashboard", "To do", "Bug", "Low", reporter=ME),
    issue("OPS-360", "Add a cost label to every service", "Completed", priority="High", parent="OPS-380"),
    issue("OPS-388", "Raise the build minutes limit", "In progress", assignee={"accountId": "dana-1", "displayName": "Dana K."}, reporter=ME, parent="OPS-419"),
    issue("OPS-402", "Open the firewall for the new registry", "To do", priority="High", assignee=None, reporter=ME),
    issue("OPS-380", "Zero-downtime secrets", "In progress", "Product Feature", assignee=MAYA),
    issue("OPS-366", "Safer rollouts", "In progress", "Product Feature", assignee=MAYA),
    issue("OPS-352", "Self-service onboarding", "In progress", "Product Feature", assignee=MAYA),
    issue("OPS-419", "Faster builds", "To do", "Product Feature", assignee=MAYA)]}
def comment(n, who, when, *parts, more=()): return {"id": str(n), "author": who, "created": when, "body": doc(p(*parts), *more)}
at = lambda who: {"type": "mention", "attrs": {"id": who["accountId"], "text": "@" + who["displayName"]}}
RECENT = "2099-01-0%dT10:00:00.000+0000"   # always after "since"
ISSUES["OPS-412"]["comments"] = [comment(1, {"accountId": "tom-1", "displayName": "Tom B."}, "2026-12-24T09:00:00.000+0200", "The canary fix in OPS-398 touches the same template. The log is here:", more=[{"type": "mediaGroup", "content": [media("503")]}]),
                                 comment(2, MAYA, "2026-12-24T11:40:00.000+0200", "Can staging go first? This is what the last rotation did:", more=[shown("501", 760, 300)])]
ISSUES["OPS-388"]["comments"] = [comment(3, {"accountId": "dana-1", "displayName": "Dana K."}, RECENT % 2, at(ME), " which team pays for the extra minutes?")]
ISSUES["OPS-420"]["comments"] = [comment(4, MAYA, RECENT % 1, at(ME), " any news?"), {**comment(5, ME, RECENT % 2, "Next week, says ", at(MAYA)), "visibility": {"type": "role", "value": "Administrators", "identifier": "10002"}}]
DANA = {"accountId": "dana-1", "displayName": "Dana K."}; TOM = {"accountId": "tom-1", "displayName": "Tom B."}
bullets = lambda *items: {"type": "bulletList", "content": [{"type": "listItem", "content": [p(x)]} for x in items]}
ISSUES["OPS-388"]["comments"] += [
    comment(31, DANA, "2026-12-14T10:12:00.000+0200", "The nightly build stops at 2,000 minutes, so the last services are never built.", more=[p("What we measured in the last two weeks:")] + [bullets(*["Service %d takes %d minutes and waits %d more for a free runner" % (n, 40 + 7 * n, 5 * n) for n in range(1, 10)])] + [p("Raising the limit is the quick fix. Splitting the build is the better one, and it needs about a week.")] * 3),
    comment(32, TOM, "2026-12-14T15:40:00.000+0200", "I'll look at it this week."), comment(33, DANA, "2026-12-17T09:05:00.000+0200", "Hi Tom, any news? The release waits for this."),
    comment(34, TOM, "2026-12-25T11:20:00.000+0200", "Checking."),
    comment(35, ME, "2026-12-25T14:32:00.000+0200", "I took this over from Tom. Before I raise it, I need to know:", more=[bullets("Which builds need more than 2,000 minutes?", "Is 3,000 enough until March?")])]
ISSUES["OPS-431"]["comments"] = [comment(1000 + n, [MAYA, TOM, DANA][n % 3], "2026-11-%02dT%02d:00:00.000+0200" % (1 + n // 10, 8 + n % 10), "Note %d" % n) for n in range(120)]
ISSUES["OPS-412"]["links"] = [{"id": "77", "type": {"name": "Relates", "inward": "relates to", "outward": "relates to"}, "outwardIssue": "OPS-398"}]

for k in ("OPS-412", "OPS-405", "OPS-388"): ISSUES[k]["area"] = {"id": "Kubernetes", "name": "Kubernetes"}
STRICT = {"OPS-405"}   # here the workflow wants every field again, even one that has a value

def status(name): return {"name": name, "statusCategory": {"key": CAT[name]}}
def fields(i):
    par = ISSUES.get(i["parent"] or "")
    f = {"summary": i["summary"], "status": status(i["status"]), "issuetype": {"name": i["kind"], "hierarchyLevel": dict(TYPES)[i["kind"]]},
         "priority": {"id": i["priority"], "name": i["priority"]}, "assignee": i["assignee"], "reporter": i["reporter"], "duedate": i["due"],
         "created": "2026-12-20T08:00:00.000+0200", "updated": "2026-12-24T11:40:00.000+0200", "labels": i["labels"], "description": i["description"], "customfield_1": i["points"],
         "customfield_2": None, "customfield_3": {"id": "t1", "name": "Platform"}, "customfield_4": i.get("area"),
         "issuelinks": [{**l, "outwardIssue": {"key": l["outwardIssue"], "fields": {"summary": ISSUES[l["outwardIssue"]]["summary"], "status": status(ISSUES[l["outwardIssue"]]["status"])}}} for l in i["links"]],
         "attachment": [{"id": n, "filename": f[1], "mimeType": f[2], "size": f[4] or len(f[3]), "author": MAYA, "created": "2026-12-23T10:00:00.000+0200", "content": "https://acme.atlassian.net/secure/attachment/" + n} for n, f in FILES.items() if f[0] == i["key"]], "subtasks": []}
    if par: f["parent"] = {"key": par["key"], "fields": {"summary": par["summary"]}}
    return f
def meta(name, kind, ops=("set",), required=False, allowed=None, items=None, custom=None, system=None):
    s = {"type": kind}
    if items: s["items"] = items
    if custom: s["custom"] = custom
    if system: s["system"] = system
    m = {"name": name, "required": required, "schema": s, "operations": list(ops)}
    if allowed is not None: m["allowedValues"] = [{"id": a, "name": a} for a in allowed]
    return m
PRIOS = ["Highest", "High", "Medium", "Low"]
EDIT = {"summary": meta("Summary", "string", required=True, system="summary"), "description": meta("Description", "string", system="description"),
        "priority": meta("Priority", "priority", allowed=PRIOS, system="priority"), "assignee": meta("Assignee", "user", system="assignee"),
        "duedate": meta("Due date", "date", system="duedate"), "labels": meta("Labels", "array", ("add", "set", "remove"), items="string", system="labels"),
        "parent": meta("Parent", "issuelink", system="parent"), "customfield_1": meta("Story points", "number"),
        "customfield_2": meta("Sprint", "array", items="json", custom="com.pyxis.greenhopper.jira:gh-sprint"),
        "customfield_3": meta("Team", "team", custom="com.atlassian.jira.plugin.system.customfieldtypes:atlassian-team"),
        "comment": meta("Comment", "comments-page", ("add",), system="comment")}
NEXT = {"To do": ["In progress"], "In progress": ["In review", "To do", "Completed"], "In review": ["Done", "In progress"], "Completed": ["In progress"], "Done": ["In progress"]}

def matches(i, jql):
    q = jql.split(" ORDER BY")[0]
    if m := re.search(r'parent IN \(([^)]*)\)', q): return i["parent"] in re.findall(r'"([^"]+)"', m[1])
    ok = True
    if "assignee = currentUser()" in q: ok &= (i["assignee"] or {}).get("accountId") == ME["accountId"]
    if "assignee != currentUser()" in q: ok &= (i["assignee"] or {}).get("accountId") != ME["accountId"]
    if "reporter = currentUser()" in q: ok &= i["reporter"]["accountId"] == ME["accountId"]
    if "statusCategory != Done" in q: ok &= CAT[i["status"]] != "done"
    if m := re.search(r'status (?:!=|NOT IN) \(?((?:"[^"]+"(?:, )?)+)', q): ok &= i["status"] not in re.findall(r'"([^"]+)"', m[1])
    if m := re.search(r'issuetype (?:=|IN) \(?((?:"[^"]+"(?:, )?)+)', q): ok &= i["kind"] in re.findall(r'"([^"]+)"', m[1])
    if "comment ~ currentUser()" in q: ok &= any("mention" in json.dumps(c["body"]) for c in i["comments"])
    return ok

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def reply(self, code, body=None, headers=()):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(code)
        for k, v in headers: self.send_header(k, v)
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def handle_any(self):
        url = urlparse(self.path); path = url.path; query = {k: v[0] for k, v in parse_qs(url.query).items()}
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)); method = self.command
        body = json.loads(raw) if raw and "json" in (self.headers.get("Content-Type") or "") else {}
        if path == "/_log": return self.reply(200, log)
        if path == "/_edge/tenant_info": return self.reply(200, {"cloudId": "cloud-1"})
        if path.startswith("/file/"):   # the file service: a short-lived address, and it refuses a request that brings a Jira token
            f = next((f for f in FILES.values() if f[5] == path.split("/")[2]), None)
            if self.headers.get("Authorization") or query.get("token") != "short" or not f: return self.reply(400, {})
            self.send_response(200); self.send_header("Content-Type", f[2]); self.send_header("Content-Length", str(len(f[3]))); self.end_headers(); return self.wfile.write(f[3])
        token = base64.b64decode((self.headers.get("Authorization") or "Basic Og==").split()[1]).decode().split(":", 1)[1]
        gateway = path.startswith("/ex/jira/cloud-1")
        if gateway: path = path[len("/ex/jira/cloud-1"):]
        if token == "busy": return self.reply(429, {}, [("Retry-After", "7")])
        if token == "away": self.send_response(302); self.send_header("Location", "http://localhost:1/steal"); self.send_header("Content-Length", "0"); return self.end_headers()
        scopes = {"scoped": "read write user", "noread": "write user", "nowrite": "read user", "nouser": "read write"}.get(token)
        if not (token == "good" or (scopes and gateway)): return self.reply(401, {})
        need = "user" if path.endswith("/myself") or "/user/" in path else "read" if method == "GET" or "/search" in path else "write"
        if scopes and need not in scopes: return self.reply(401, {"code": 401, "message": "Unauthorized; scope does not match"})
        if method != "GET" and "/search" not in path: log.append([method, path, body or raw.decode("latin1")])
        path = path.replace("/rest/api/3", "")
        if path == "/myself": return self.reply(200, ME)
        if path == "/search/jql":
            if "nonsense" in body["jql"]: return self.reply(400, {"errorMessages": ["Field 'nonsense' does not exist or you do not have permission to view it."]})
            found = [i for i in ISSUES.values() if matches(i, body["jql"])]
            start = int(body.get("nextPageToken") or 0); size = min(body["maxResults"], 4)   # small pages, to test paging
            out = {"issues": [{"key": i["key"], "fields": fields(i)} for i in found[start:start + size]], "isLast": start + size >= len(found)}
            if not out["isLast"]: out["nextPageToken"] = str(start + size)
            return self.reply(200, out)
        if m := re.match(r"/attachment/content/(\d+)$", path):
            if m[1] not in FILES: return self.reply(404, {})
            other = "localhost" if self.headers.get("Host", "").startswith("127.") else "127.0.0.1"   # another server, like the real one
            return self.reply(303, None, [("Location", f"http://{other}:{self.server.server_port}/file/{FILES[m[1]][5]}/binary?token=short&name=x")])
        if path == "/project/search": return self.reply(200, {"values": [{"key": "OPS"}, {"key": "WEB"}]})
        if path == "/issuetype": return self.reply(200, [{"name": n, "hierarchyLevel": l} for n, l in TYPES])
        if path == "/status": return self.reply(200, [status(s) for s in CAT])
        if path == "/priority": return self.reply(200, [{"name": x} for x in PRIOS])
        if path == "/issueLinkType": return self.reply(200, {"issueLinkTypes": [{"name": "Blocks", "inward": "is blocked by", "outward": "blocks"}, {"name": "Relates", "inward": "relates to", "outward": "relates to"}]})
        if path.startswith("/user/"): return self.reply(200, [u for u in (ME, MAYA) if query["query"].lower() in u["displayName"].lower()])
        if path == "/jql/autocompletedata/suggestions": return self.reply(200, {"results": [{"value": "27", "displayName": "<b>Sprint</b> 27"}]})
        if path.startswith("/issueLink"): return self.reply(201 if method == "POST" else 204)
        m = re.match(r"/issue/([A-Z]+-\d+)(/\w+(?:/\d+)?)?$", path); i = m and ISSUES.get(m[1])
        if not i: return self.reply(404, {"errorMessages": ["Issue does not exist or you do not have permission to see it."]})
        part = m[2]
        if (part or "").startswith("/comment/") and method == "PUT":
            c = next((c for c in i["comments"] if c["id"] == part.split("/")[2]), None)
            if not c: return self.reply(404, {"errorMessages": ["Can not find a comment for the id."]})
            if c["author"] != ME: return self.reply(400, {"errorMessages": ["You do not have the permission to edit this comment."]})
            c["body"] = body["body"]; c["updated"] = "2099-01-10T10:00:00.000+0000"; c.pop("visibility", None)
            if "visibility" in body: c["visibility"] = {**body["visibility"], "value": "Administrators"}
            return self.reply(200, c)
        if part == "/comment":
            if method == "POST": i["comments"].append({"id": str(100 + len(log)), "author": ME, "created": RECENT % 9, "body": body["body"]}); return self.reply(201, {})
            start = int(query.get("startAt") or 0); size = min(int(query.get("maxResults") or 50), 50); every = sorted(i["comments"], key=lambda c: c["created"], reverse=True)
            return self.reply(200, {"comments": every[start:start + size], "startAt": start, "maxResults": size, "total": len(every)})
        if part == "/transitions":
            area = {"customfield_4": meta("Support Area", "option", required=True, allowed=["Databases", "Kubernetes"])}
            asks = {"Completed": area, "Done": {**area, "resolution": meta("Resolution", "resolution", required=True, allowed=["Fixed", "Won't do"])}}
            if method == "GET": return self.reply(200, {"transitions": [{"id": s, "name": s, "to": status(s), "fields": asks.get(s, {})} for s in NEXT[i["status"]]]})
            to = body["transition"]["id"]; sent = body.get("fields", {})
            if to not in NEXT[i["status"]]: return self.reply(400, {"errorMessages": ["It seems that you have tried to perform a workflow operation that is not valid."]})
            empty = {k: m["name"] + " is required." for k, m in asks.get(to, {}).items() if not sent.get(k) and (i["key"] in STRICT or not (k == "customfield_4" and i.get("area")))}
            if empty: return self.reply(400, {"errorMessages": [], "errors": empty})
            if "customfield_4" in sent: i["area"] = {**sent["customfield_4"], "name": sent["customfield_4"]["id"]}
            i["status"] = to; return self.reply(204)
        if part == "/attachments": return self.reply(200, [])
        if method == "PUT":
            for k, v in body["fields"].items():
                if k == "customfield_1" and v == 99: return self.reply(400, {"errorMessages": [], "errors": {"customfield_1": "Story points can't be more than 20."}})
                name = {"summary": "summary", "description": "description", "duedate": "due", "labels": "labels", "customfield_1": "points"}.get(k)
                if name: i[name] = v
                elif k == "priority": i["priority"] = v["id"]
                elif k == "assignee": i["assignee"] = next((u for u in (ME, MAYA) if v and u["accountId"] == v["accountId"]), None)
            return self.reply(204)
        return self.reply(200, {"key": i["key"], "fields": fields(i), "editmeta": {"fields": EDIT}, "changelog": {"histories": [
            {"id": "9", "author": MAYA, "created": "2026-12-23T10:00:00.000+0200", "items": [{"field": "priority", "fromString": "Medium", "toString": "High"}]}]}})
    do_GET = do_POST = do_PUT = do_DELETE = handle_any

Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
