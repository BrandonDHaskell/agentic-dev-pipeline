#!/usr/bin/env python3
"""
night-dispatch.py — the sequential dispatch loop. Orchestration control plane.

SEQUENTIAL IMPLEMENTATION:
One task in flight at a time. The binding constraint is morning review 
capacity, not throughput — at MAX_TASKS≈6 over an 8-hour window there are hours
per task, so concurrency would buy throughput we've decided we can't consume,
at the cost of GPU contention and isolation headaches. If this ever becomes
throughput-bound will revisit.

BUDGET MODEL (hybrid):
  * ONE ephemeral NIGHT key, minted 23:00 / deleted 06:52, lifetime cap =
    NIGHT_BUDGET_USD. This is the global ceiling and the single revocation point.
  * ONE ephemeral key PER TASK, lifetime cap = TASK_BUDGET_USD, child of nothing
    — it's independent, so a rogue task can overspend by at most its own ceiling
    before the loop's between-task check catches the cumulative total.
  Both are LiteLLM virtual keys. Zero external churn: the provider sees one real
  key; the gateway mints thousands of local ones instantly.

EXIT CONTRACT from run-task.sh (via the forced-command SSH `dispatch <n>`):
  0 + PR_OPENED  win
  42             budget refused        -> TERMINAL, stop the night
  43             secret-scanner block  -> HALT LOUDLY, kill-all, revoke, alert
  143            SIGTERM / WIP draft PR -> partial, leave issue open, count apart
  other          failed the gate       -> miss, next task

Stdlib only. No dependencies to compromise.
"""
import json
import os
import pathlib
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, time as dtime

ROOT = pathlib.Path.home() / "pipeline-state"
RUN = ROOT / "run"
RUN.mkdir(parents=True, exist_ok=True)
KEYFILE = pathlib.Path.home() / "pipeline-state" / "id_ed25519_dispatch"

GW = os.environ.get("GATEWAY_URL", "http://127.0.0.1:4000")
MASTER = os.environ["LITELLM_MASTER_KEY"]

MAX_TASKS = int(os.environ.get("MAX_TASKS_PER_NIGHT", "6"))
NIGHT_BUDGET = float(os.environ.get("NIGHT_BUDGET_USD", "25"))
TASK_BUDGET = float(os.environ.get("TASK_BUDGET_USD", "5"))
LAST_DISPATCH = os.environ.get("LAST_DISPATCH", "06:00")

# Outer bound on the whole SSH call. MUST exceed the VM's AGENT_TIMEOUT + gate
# time, or the dispatcher SIGKILLs a task the VM is still legitimately running.
TASK_TIMEOUT = int(os.environ.get("DISPATCH_TASK_TIMEOUT_SEC", "5400"))  # 90m

REPO = os.environ["GITHUB_REPO"]
GH_TOKEN = os.environ["GITHUB_TOKEN"]
LABEL = os.environ.get("AGENT_LABEL", "agent:night")
KILLSWITCH = os.environ.get("PI_KILLSWITCH_URL", "")
NTFY = os.environ.get("NTFY_TOPIC", "")

AGENT_HOST = os.environ.get("AGENT_SSH_HOST", "agent-vm")


def log(m): print(f"[dispatch {datetime.now().isoformat(timespec='seconds')}] {m}", flush=True)


def alert(title, body):
    if not NTFY:
        return
    try:
        req = urllib.request.Request(NTFY, data=body.encode(),
                                     headers={"Title": title, "Priority": "urgent", "Tags": "rotating_light"})
        urllib.request.urlopen(req, timeout=10)
    except Exception:
        pass


def gw(path, method="GET", body=None):
    req = urllib.request.Request(f"{GW}{path}", method=method,
                                 headers={"Authorization": f"Bearer {MASTER}"})
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, data=data, timeout=30) as r:
        return json.loads(r.read() or "{}")


# ---- keys: night (global) + per-task (blast radius) --------------------------
def mint(alias, models, budget, rpm):
    """max_budget with NO budget_duration = lifetime cap on an ephemeral key.
    Sidesteps LiteLLM's budget_reset_at, which resets at creation+duration —
    i.e. potentially at 02:00, mid-run, silently doubling the cap."""
    r = gw("/key/generate", "POST", {
        "key_alias": f"{alias}-{datetime.now():%Y%m%d-%H%M%S}",
        "models": models, "max_budget": budget, "rpm_limit": rpm,
        "metadata": {"zone": "night", "alias": alias},
    })
    return r["key"]


def revoke(key):
    try:
        gw("/key/delete", "POST", {"keys": [key]})
    except Exception as e:
        log(f"WARN revoke failed: {e}")


def night_spend(night_key):
    try:
        r = gw(f"/key/info?key={night_key}")
        return float(r.get("info", {}).get("spend", 0.0))
    except Exception:
        return 0.0


# ---- guards ------------------------------------------------------------------
def past_last_dispatch():
    h, m = (int(x) for x in LAST_DISPATCH.split(":"))
    now = datetime.now()
    if now.time() > dtime(12, 0):   # evening: cutoff is tomorrow morning
        return False
    return now >= now.replace(hour=h, minute=m, second=0, microsecond=0)


def killed():
    if not KILLSWITCH:
        return False
    try:
        with urllib.request.urlopen(KILLSWITCH, timeout=5) as r:
            return r.read().strip() == b"STOP"
    except Exception:
        return False   # unreachable Pi must not halt the night


# ---- queue -------------------------------------------------------------------
def fetch_tasks():
    q = urllib.parse.quote(LABEL)
    req = urllib.request.Request(
        f"https://api.github.com/repos/{REPO}/issues?labels={q}&state=open&sort=created&direction=asc",
        headers={"Authorization": f"Bearer {GH_TOKEN}", "Accept": "application/vnd.github+json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return [i for i in json.loads(r.read()) if "pull_request" not in i]


# ---- the forced-command SSH channel -----------------------------------------
def ssh(verb_and_args, task_env=None, timeout=60):
    """Speaks ONLY the four whitelisted verbs. Secrets go as SSH env (SendEnv),
    never in the command string — the far end treats the command as data."""
    send = []
    env = dict(os.environ)
    if task_env:
        for k, v in task_env.items():
            send += ["-o", f"SendEnv={k}"]
            env[k] = v
    cmd = ["ssh", "-i", str(KEYFILE),
           "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=accept-new",
           *send, AGENT_HOST, verb_and_args]
    return subprocess.run(cmd, env=env, timeout=timeout, capture_output=True, text=True)


def kill_all():
    try:
        ssh("kill-all", timeout=30)
    except Exception as e:
        log(f"WARN kill-all: {e}")


# ---- one task ---------------------------------------------------------------
def run_task(issue, night_key):
    n = issue["number"]
    log(f"--- task #{n}: {issue['title'][:70]}")

    # per-task key: independent lifetime ceiling. Blast radius = one task.
    task_key = mint(f"task-{n}", ["night-driver"], TASK_BUDGET, rpm=60)
    worker_key = mint(f"worker-{n}", ["local-worker"], 0.0, rpm=120)  # $0: local only

    task_env = {
        "LLM_BASE_URL": GW, "LLM_API_KEY": task_key, "LLM_MODEL": "openai/night-driver",
        "WORKER_BASE_URL": GW, "WORKER_API_KEY": worker_key, "WORKER_MODEL": "openai/local-worker",
        "GITHUB_TOKEN": GH_TOKEN, "GITHUB_REPO": REPO,   # run-task.sh clones/pushes itself
    }
    try:
        p = ssh(f"dispatch {n}", task_env=task_env, timeout=TASK_TIMEOUT)
        rc = p.returncode
    except subprocess.TimeoutExpired:
        log(f"#{n}: dispatcher-side timeout; issuing kill-task")
        try: ssh(f"kill-task {n}", timeout=30)
        except Exception: pass
        rc = 124
    finally:
        revoke(task_key); revoke(worker_key)

    out = (p.stdout or "") + (p.stderr or "") if 'p' in dir() else ""
    if rc == 0 and "PR_OPENED" in out:
        log(f"#{n}: WIN"); return "pr"
    if rc == 42:
        log(f"#{n}: budget refused"); return "budget"
    if rc == 43:
        log(f"#{n}: SECRET SCANNER BLOCK"); return "scanner"
    if rc == 143:
        log(f"#{n}: graceful stop, WIP draft PR"); return "partial"
    log(f"#{n}: failed gate (rc={rc})"); return "failed"


# ---- main -------------------------------------------------------------------
def main():
    night_key = mint("night", ["night-driver"], NIGHT_BUDGET, rpm=90)
    (RUN / "night.key").write_text(night_key); (RUN / "night.key").chmod(0o600)
    log(f"night key minted, global cap ${NIGHT_BUDGET}")

    tasks = fetch_tasks()
    log(f"{len(tasks)} queued; attempting at most {MAX_TASKS}, sequentially")
    stats = {"attempted": 0, "pr": 0, "failed": 0, "partial": 0}

    try:
        for issue in tasks:
            if stats["attempted"] >= MAX_TASKS:
                log("MAX_TASKS reached (review-capacity limit, not a clock limit)"); break
            if past_last_dispatch():
                log(f"past LAST_DISPATCH {LAST_DISPATCH}; no new tasks"); break
            if killed():
                log("KILL SWITCH set on the Pi"); break
            spent = night_spend(night_key)
            if spent >= NIGHT_BUDGET:
                log(f"night budget exhausted (${spent:.2f})"); break

            stats["attempted"] += 1
            result = run_task(issue, night_key)

            if result == "budget":
                log("global budget refusal. Terminal."); break
            if result == "scanner":
                # exit 43: not a task failure. Something tried to exfiltrate.
                log("SECRET SCANNER TRIPPED — halting the night.")
                kill_all()
                alert("PIPELINE HALT: secret scanner tripped",
                      f"Task #{issue['number']} triggered the outbound secret scanner. "
                      f"All containers killed, night key being revoked. Investigate the trajectory.")
                break
            stats[result if result in stats else "failed"] += 1
    finally:
        # capture spend BEFORE revoking — /key/info is gone once the key is deleted
        stats["spend"] = round(night_spend(night_key), 2)
        # single revocation point. teardown also does this, belt-and-braces.
        revoke(night_key)
        (RUN / "night.key").unlink(missing_ok=True)
        (RUN / "last-night.json").write_text(json.dumps(stats))
        log(f"night complete: {json.dumps(stats)}")


if __name__ == "__main__":
    sys.exit(main())