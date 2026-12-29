#!/usr/bin/env python3
"""A pretend `orca` command. Writes down what it was asked, and answers like the real one."""
import json, os, sys
args = [a for a in sys.argv[1:] if a != "--json"]
with open(os.environ["ORCA_LOG"], "a") as f: f.write(json.dumps(args) + "\n")
mode = os.environ.get("ORCA_MODE", "")
def out(result): print(json.dumps({"id": "1", "ok": True, "result": result})); sys.exit(0)
def fail(code, message): print(json.dumps({"id": "1", "ok": False, "error": {"code": code, "message": message}})); sys.exit(1)
if mode == "closed": fail("runtime_unavailable", "Could not connect")
verb = " ".join(args[:2])
if verb == "repo list": out({"repos": [{"id": "r2", "displayName": "secrets-operator", "worktreeBaseRef": "origin/main"}, {"id": "r1", "displayName": "build-agents"}, {"id": "f", "displayName": "notes", "kind": "folder"}]})
if verb == "agent installed": out({"agents": [{"id": "claude", "name": "Claude Code", "default": True}, {"id": "copilot", "name": "GitHub Copilot", "default": False}]})
if verb == "agent models":
    if "copilot" in args: fail("model_catalog_unavailable", "copilot: The provider did not return a model listing for this host and workspace.")
    level = lambda *names: [{"value": n, "label": n.capitalize()} for n in names]
    out({"agent": "claude", "origin": "probe", "fetchedAt": 1, "models": [{"id": "opus", "label": "Opus 5.6", "isDefault": True, "efforts": level("low", "medium", "high", "max")}, {"id": "haiku", "label": "Haiku 5.5", "isDefault": False, "efforts": []}, {"id": "new", "label": "New", "isDefault": False, "effortsKnown": False, "efforts": []}]})
if verb == "jira connection": out({"connected": True, "viewer": None, "sites": [{"id": "s", "siteUrl": "https://acme.atlassian.net", "email": "sam@example.com"}]})
if verb == "worktree create":
    if mode == "nojira" and "--reference" in args: fail("invalid_argument", "Connect Jira in Orca to resolve this reference.")
    out({"worktree": {"id": "r1::/w/ops-420", "branch": "refs/heads/" + args[args.index("--branch") + 1]}, "launch": {"worktreeId": "r1::/w/ops-420", "outcome": {"kind": "structured", "handle": "h"}}})
if verb == "worktree ps":
    out({"totalCount": 3, "truncated": False, "worktrees": [
        {"worktreeId": "r2::/w/ops-412", "branch": "refs/heads/ops-412-rotate", "agents": [
            {"agentType": "claude", "state": "done", "lastAssistantMessage": "Old", "updatedAt": 2, "stateStartedAt": 1, "parentPaneKey": None, "address": "term_old"},
            {"agentType": "claude", "state": "done" if mode in ("asleep", "never", "shell") else "working", "lastAssistantMessage": "36 tests passed", "updatedAt": 3, "stateStartedAt": 1798105200000, "parentPaneKey": None, "paneKey": "tab1:leaf1", "orcaSessionId": "s1", **({} if mode in ("asleep", "restored", "never", "shell") else {"address": "term_1"})}]},
        {"worktreeId": "r3::/w/ops-398", "branch": "refs/heads/ops-398", "linkedItems": [{"provider": "jira", "jiraIdentifier": "OPS-398"}], "agents": [
            {"agentType": "copilot", "state": "waiting", "lastAssistantMessage": "I found two ways.\n\nPause the rollout, or roll back?", "updatedAt": 9, "stateStartedAt": 1798109000000, "parentPaneKey": None, "address": "orca_session_id:abc", "orcaSessionId": "abc"}]},
        {"worktreeId": "r9::/w/empty", "branch": "refs/heads/x", "agents": []}]})
if verb == "agent read":
    if mode == "noread" or args[2] != "orca_session_id:s1": fail("agent_no_transcript", "Orca has no transcript location for this agent right now.")
    say = lambda role, text, *tools: {"kind": "message", "role": role, "text": text, **({"tools": [{"name": t, "state": "completed"} for t in tools]} if tools else {})}
    out({"orcaSessionId": "s1", "kind": "terminal", "agent": "claude", "source": "transcript", "state": "working", "limited": False, "entries": [
        say("user", "Work on OPS-412.\n\nPlan first, then make the change on this branch and run the tests.\n\n<<<JIRA ISSUE\nOPS-412 Rotate database credentials without a restart\n" + "Services read their password once at startup.\n" * 12 + "JIRA ISSUE>>>"),
        say("assistant", "I'll read how the pool gets its password first.", "Read", "Grep"), say("assistant", "", "Bash", "Edit"), say("system", "Context compacted"),
        say("assistant", open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "answer.md")).read()),
        say("user", "Good. Run the tests again with two replicas."), say("assistant", "", "Bash"), say("assistant", "36 tests passed")]})
if verb == "agent send" and args[2] == "orca_session_id:s1":
    fail("agent_terminal_unsupported", "Agent s1 is a terminal agent. This Orca host can't send to terminal agents by ID yet; message it with `orca orchestration send` to its terminal handle, which `orca agent show` lists. Nothing was sent.")
if verb == "terminal list":
    # The terminal of a sleeping agent comes back once its workspace is open.
    awake = mode in ("restored", "stale", "shell") or (mode == "asleep" and '"activate"' in open(os.environ["ORCA_LOG"]).read())
    shell = {"handle": "term_shell", "tabId": "tab2", "leafId": "leaf2", "connected": True, "writable": True}
    out({"terminals": [shell] + ([{"handle": "term_9", "tabId": "tab1", "leafId": "leaf1", "connected": True, "writable": True, "agentIdentity": "claude"}] if awake else [])})
if verb == "terminal wait":
    print(json.dumps({"id": "1", "ok": True, "result": {"wait": {"satisfied": mode != "shell"}}})); sys.exit(1 if mode == "shell" else 0)
if verb == "terminal send" and mode == "stale" and "term_1" in args: fail("terminal_handle_stale", "terminal_handle_stale")
if verb == "terminal send" and mode == "asking": fail("agent_prompt_blocked", "blocked")
out({})
