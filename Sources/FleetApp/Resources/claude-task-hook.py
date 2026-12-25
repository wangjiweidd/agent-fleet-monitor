#!/usr/bin/python3
"""Observer only: whitelisted metadata, no stdout, decisions, messages or credentials."""
import fcntl, hashlib, json, os, pathlib, signal, subprocess, sys, tempfile, time

def runner_pid():
    pid = os.getppid()
    for _ in range(8):
        if pid <= 1: break
        try:
            line = subprocess.check_output(["/bin/ps", "-p", str(pid), "-o", "ppid=,comm="], timeout=0.1, text=True).strip()
            parent, command = line.split(None, 1)
            if pathlib.Path(command).name.lower() in ("claude", "claude-code"): return pid
            pid = int(parent)
        except Exception: break
    return 0

def observe(payload, root, pid, now):
    session = payload.get("session_id")
    cwd = payload.get("cwd")
    event = payload.get("hook_event_name")
    if not isinstance(session,str) or not isinstance(cwd,str) or not session or len(session)>256 or len(cwd)>4096: return
    states = {"SessionStart":"idle", "UserPromptSubmit":"running", "PreToolUse":"running",
              "PostToolUse":"running", "PermissionRequest":"waitingApproval", "Stop":"completed",
              "StopFailure":"failed", "SessionEnd":"idle"}
    state = states.get(event)
    if event == "Notification":
        state = {"permission_prompt":"waitingApproval", "idle_prompt":"waitingInput", "elicitation_dialog":"waitingInput"}.get(payload.get("notification_type"))
    if event == "PreToolUse" and payload.get("tool_name") == "AskUserQuestion": state = "waitingInput"
    if state is None: return
    root.mkdir(parents=True, exist_ok=True, mode=0o700)
    key = hashlib.sha256(session.encode()).hexdigest()
    target = root / (key + ".json")
    with (root/(key+".lock")).open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        old = {}
        try: old=json.loads(target.read_text())
        except Exception: pass
        if old.get("updated_at",0)>now: return
        data = {"session_id":session, "cwd":cwd, "state":state, "event":event,
                "updated_at":now, "runner_pid":pid, "source_app":"claude"}
        title=payload.get("session_title")
        if isinstance(title,str) and title: data["title"]=title[:200]
        elif "title" in old: data["title"]=old["title"]
        fd, temporary=tempfile.mkstemp(dir=root,prefix=key+".")
        try:
            with os.fdopen(fd,"w") as stream: json.dump(data,stream,ensure_ascii=False)
            os.replace(temporary,target)
        finally:
            if os.path.exists(temporary):os.unlink(temporary)

if __name__ == "__main__":
    # Hard local bound in addition to Claude's configured one-second timeout.
    signal.signal(signal.SIGALRM,lambda *_: sys.exit(0));signal.setitimer(signal.ITIMER_REAL,0.8)
    try:
        payload=json.loads(sys.stdin.buffer.read(1024*1024))
        root=pathlib.Path.home()/"Library/Application Support/AgentFleetMonitor/task-events/claude"
        pid=runner_pid()
        if pid > 1: observe(payload,root,pid,time.time())
    except BaseException: pass
    sys.exit(0)
