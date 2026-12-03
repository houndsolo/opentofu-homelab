#!/usr/bin/env python3
"""Builds the lylat n8n workflows (n8n/workflows/*.json). Run: python3 n8n/build_workflows.py

Conventions shared by every workflow (see n8n/README.md):
- a0-nix work goes through the forced-command runner tooling/n8n-jobs/lylat-job (SSH credential "a0-nix · lylat-job");
  long jobs via the sub-workflow "lib · a0-nix job (start + wait)";
- notifications: ntfy topic lylat-ops (https://ntfy.lylat.space), markdown, click-through to the n8n execution;
- metrics: Prometheus on mon01 (10.54.16.30:9090), mon02 as fallback;
- local LLM: llama-server on the V100 (OpenAI API, model qwen3.8-27b-v100), only for summaries, never decisions.
"""
import json, pathlib, random, uuid

OUT = pathlib.Path(__file__).parent / "workflows"
NTFY = "https://ntfy.lylat.space"
TOPIC = "lylat-ops"
PROM = "http://10.54.16.30:9090"
PROM2 = "http://10.54.16.31:9090"
LLM = "http://10.12.0.10:8080/v1/chat/completions"
LLM_MODEL = "qwen3.8-27b-v100"
FORGEJO = "https://git.lylat.space"
REPO = "houndsolo/opentofu-homelab"
EXEC_URL = "={{ 'https://n8n.lylat.space/workflow/' + $workflow.id + '/executions/' + $execution.id }}"

CRED_SSH = {"sshPrivateKey": {"id": "lylatSshA0nix001", "name": "a0-nix · lylat-job"}}
CRED_AM = {"httpHeaderAuth": {"id": "lylatAmHookAuth1", "name": "Alertmanager → n8n webhook token"}}
CRED_FJ_HOOK = {"httpHeaderAuth": {"id": "lylatFjHookAuth1", "name": "Forgejo → n8n webhook token"}}
CRED_FJ_API = {"httpHeaderAuth": {"id": "lylatFjApiToken1", "name": "Forgejo API token (n8n bot)"}}
LIB_ID = "lylatLibJobWait1"


_rng = random.Random(0)   # deterministic node/condition/webhook ids: re-running the builder gives the same JSON


def nid():
    return str(uuid.UUID(int=_rng.getrandbits(128), version=4))


class WF:
    def __init__(self, wid, name, tags):
        self.wid, self.name, self.tags = wid, name, tags
        self.nodes, self.conn = [], {}

    def node(self, name, type_, version, params, x, y, creds=None, **extra):
        n = {"id": nid(), "name": name, "type": type_, "typeVersion": version, "position": [x, y],
             "parameters": params}
        if creds:
            n["credentials"] = creds
        n.update(extra)
        self.nodes.append(n)
        return name

    def note(self, text, x, y, w=420, h=300, color=7):
        self.nodes.append({"id": nid(), "name": f"Note {len(self.nodes)}", "type": "n8n-nodes-base.stickyNote",
                           "typeVersion": 1, "position": [x, y],
                           "parameters": {"content": text, "width": w, "height": h, "color": color}})

    def link(self, a, b, out=0, inp=0):
        outs = self.conn.setdefault(a, {"main": []})["main"]
        while len(outs) <= out:
            outs.append([])
        outs[out].append({"node": b, "type": "main", "index": inp})

    def chain(self, *names):
        for a, b in zip(names, names[1:]):
            self.link(a, b)

    def dump(self):
        wf = {"id": self.wid, "name": self.name, "active": False, "nodes": self.nodes, "connections": self.conn,
              "settings": {"executionOrder": "v1", "saveManualExecutions": True, "timezone": "America/New_York",
                           "callerPolicy": "workflowsFromSameOwner", "saveDataSuccessExecution": "all"},
              "pinData": {}, "meta": {"templateCredsSetupCompleted": True},
              # No tags: importing several files that share a tag fails on n8n 3.4 (duplicate key on the tag name).
              "tags": []}
        OUT.mkdir(parents=True, exist_ok=True)
        f = OUT / f"{self.wid}.json"
        f.write_text(json.dumps(wf, indent=2, ensure_ascii=False) + "\n")
        return f


# ---------------------------------------------------------------- node helpers
def code(js):
    return {"mode": "runOnceForAllItems", "language": "javaScript", "jsCode": js.strip() + "\n"}


def code_each(js):
    return {"mode": "runOnceForEachItem", "language": "javaScript", "jsCode": js.strip() + "\n"}


def ssh(cmd):
    return {"authentication": "privateKey", "command": cmd, "cwd": "/"}


def cond(left, op, right=None, type_="string"):
    c = {"id": nid(), "leftValue": left, "operator": {"type": type_, "operation": op}}
    if right is None:
        c["operator"]["singleValue"] = True
        c["rightValue"] = ""
    else:
        c["rightValue"] = right
    return c


def if_(conds, combinator="and"):
    return {"conditions": {"options": {"caseSensitive": True, "leftValue": "", "typeValidation": "loose", "version": 2},
                           "conditions": conds, "combinator": combinator}, "looseTypeValidation": True, "options": {}}


def http_json(method, url, body_expr, timeout=30000, headers=None, auth_cred=None):
    p = {"method": method, "url": url, "sendBody": True, "specifyBody": "json", "jsonBody": body_expr,
         "options": {"timeout": timeout}}
    if headers:
        p["sendHeaders"] = True
        p["headerParameters"] = {"parameters": [{"name": k, "value": v} for k, v in headers.items()]}
    if auth_cred:
        p["authentication"] = "genericCredentialType"
        p["genericAuthType"] = "httpHeaderAuth"
    return p


def ntfy(body_expr):
    """ntfy publish as JSON (topic, title, message, priority, tags, markdown, click, actions)."""
    return http_json("POST", NTFY, body_expr, timeout=15000)


def prom_query(expr_js):
    return {"method": "GET", "url": f"{PROM}/api/v1/query", "sendQuery": True,
            "queryParameters": {"parameters": [{"name": "query", "value": expr_js}]},
            "options": {"timeout": 15000}}


def run_lib(wf, name, x, y):
    return wf.node(name, "n8n-nodes-base.executeWorkflow", 1.2,
                   {"source": "database", "workflowId": {"__rl": True, "value": LIB_ID, "mode": "id"},
                    "mode": "once", "options": {"waitForSubWorkflow": True}}, x, y)


# ================================================================ 0. lib: a0-nix job (start + wait)
def lib():
    wf = WF(LIB_ID, "lib · a0-nix job (start + wait)", ["lylat", "lib"])
    wf.note("""## a0-nix job: start, then poll until it finishes
Called by the other workflows (Execute Workflow node, workflow id `lylatLibJobWait1`) with ONE item:

```json
{ "job": "drift", "args": ["miner-vms"], "max_minutes": 90, "poll_seconds": 30 }
```

1. **Start job** runs `start <job> <args>` through the forced-command runner on a0-nix
   (`~/n8n-jobs/lylat-job`, repo `tooling/n8n-jobs/`). It answers at once with a run id; the job itself
   runs detached on a0-nix, so an ssh drop or an n8n restart never kills a half-done plan/apply.
2. **Poll status** every `poll_seconds` until the state isn't `running` or `max_minutes` passed.
3. Returns `{ run, state, result, log_tail, elapsed, timed_out }`.
   state: `ok` (nothing to do) · `changes` (plan has changes) · `failed` · `refused` (guarded job disabled,
   main dirty, ...) · `running` + `timed_out: true`.

`vyos-build` (patched VyOS image on vyos-build-vm, ~1 h) is not guarded: it touches no router and no tofu state.
Guarded jobs (`apply`, `vyos-upgrade`) only run when listed in `~/.config/lylat/n8n-jobs.enable` on a0-nix:
the owner switches them on there, never from n8n.""", -460, -80, w=520, h=520, color=5)
    t = wf.node("Called by another workflow", "n8n-nodes-base.executeWorkflowTrigger", 1, {}, 100, 200)
    v = wf.node("Validate input", "n8n-nodes-base.code", 2, code(r"""
// One job per call. Arguments are plain words (the runner rejects anything a shell could misread).
const i = $input.first().json;
const jobs = ['drift', 'plan', 'apply', 'vyos-build', 'vyos-upgrade'];
if (!jobs.includes(i.job)) throw new Error(`unknown job "${i.job}" (allowed: ${jobs.join(', ')})`);
const args = (i.args || []).map(String);
for (const a of args) if (!/^[A-Za-z0-9._:\/@+=-]{1,300}$/.test(a)) throw new Error(`bad argument ${a}`);
const maxMinutes = Number(i.max_minutes || 60);
return [{ json: {
  job: i.job, args,
  command: ['start', i.job, ...args].join(' '),
  poll_seconds: Number(i.poll_seconds || 30),
  deadline: Date.now() + maxMinutes * 60 * 1000,
  max_minutes: maxMinutes,
}}];
"""), 320, 200)
    s = wf.node("Start job", "n8n-nodes-base.ssh", 1, ssh("={{ $json.command }}"), 540, 200, CRED_SSH)
    ps = wf.node("Parse start", "n8n-nodes-base.code", 2, code(r"""
const ctx = $('Validate input').first().json;
const raw = $input.first().json.stdout || '';
let r;
try { r = JSON.parse(raw); } catch (e) { throw new Error(`runner answered no JSON: ${raw.slice(0, 300)} ${$input.first().json.stderr || ''}`); }
if (!r.ok) return [{ json: { ...ctx, run: null, state: r.state || 'refused', result: { error: r.error }, log_tail: [] } }];
return [{ json: { ...ctx, run: r.run, state: 'running' } }];
"""), 760, 200)
    st = wf.node("Started?", "n8n-nodes-base.if", 2, if_([cond("={{ $json.run }}", "notEmpty", None)]), 980, 200)
    w = wf.node("Wait poll interval", "n8n-nodes-base.wait", 1.1,
                {"amount": "={{ $json.poll_seconds }}", "unit": "seconds"}, 1200, 100, webhookId=nid())
    p = wf.node("Poll status", "n8n-nodes-base.ssh", 1, ssh("={{ 'status ' + $json.run }}"), 1420, 100, CRED_SSH)
    pp = wf.node("Parse status", "n8n-nodes-base.code", 2, code(r"""
const ctx = $('Wait poll interval').first().json;   // run id, deadline, poll interval travel along the loop
const raw = $input.first().json.stdout || '';
let r;
try { r = JSON.parse(raw); } catch (e) { r = { ok: false, state: 'running', error: `bad status answer: ${raw.slice(0, 200)}` }; }
return [{ json: {
  ...ctx,
  state: r.state || 'running',
  elapsed: r.elapsed, result: r.result || null, log_tail: r.log_tail || [],
  timed_out: (r.state === 'running' && Date.now() > ctx.deadline),
}}];
"""), 1640, 100)
    again = wf.node("Still running?", "n8n-nodes-base.if", 2, if_([
        cond("={{ $json.state }}", "equals", "running"),
        cond("={{ $json.timed_out }}", "false", None, "boolean")]), 1860, 100)
    ret = wf.node("Return result", "n8n-nodes-base.code", 2, code(r"""
const j = $input.first().json;
return [{ json: {
  job: j.job, args: j.args, run: j.run, state: j.state, elapsed: j.elapsed ?? 0,
  timed_out: !!j.timed_out, result: j.result, log_tail: j.log_tail || [],
}}];
"""), 2100, 220)
    wf.chain(t, v, s, ps, st)
    wf.link(st, w, 0)
    wf.link(st, ret, 1)
    wf.chain(w, p, pp, again)
    wf.link(again, w, 0)
    wf.link(again, ret, 1)
    return wf.dump()


# ================================================================ 1. nightly drift check
def drift():
    wf = WF("lylatDriftCheck1", "infra · nightly drift check", ["lylat", "infra", "read-only"])
    wf.note("""## Nightly drift check (read-only)
Every night at 04:30 (America/New_York, after the 01:00 backups settle) n8n asks a0-nix to run
`tofu plan` for **every root** against **main as committed** (a fresh plan-only worktree: uncommitted edits in
the main checkout can't fake drift) and reports roots whose plan isn't empty.

- **drift** = reality ≠ main: a change someone made by hand, an apply that never happened (e.g. committed
  DNS records nobody applied), or a provider-side change (HA moved a VM, a resource deleted in the UI).
- **failed** = the plan itself broke (provider down, greatfox off for roots that touch it, expired token).

greatfox (standalone PVE, often powered off at night) is probed first; when its API is down the runner leaves
its resources out of the plans (`tofu -exclude`: leaf-20, its VMs, its node settings, pvestatd target) and
the report says so, instead of failing every night.

Notifies ntfy `lylat-ops` only when something differs or failed; Mondays it also sends a short
"all clean" heartbeat so silence still means something. Takes ~10-20 min (14 roots, one at a time).

Nothing is applied. To fix drift: look at the plan, then either apply main or revert the manual change.""",
            -520, -60, w=500, h=580, color=4)
    sch = wf.node("Every night 04:30", "n8n-nodes-base.scheduleTrigger", 1.2,
                  {"rule": {"interval": [{"field": "cronExpression", "expression": "30 4 * * *"}]}}, 60, 120)
    man = wf.node("Run now (manual)", "n8n-nodes-base.manualTrigger", 1, {}, 60, 320)
    job = wf.node("Job: drift, all roots", "n8n-nodes-base.code", 2, code(r"""
// args: [] = every root in dependency order (runner ROOTS). Name roots to narrow it, e.g. ['services-config'].
return [{ json: { job: 'drift', args: [], max_minutes: 150, poll_seconds: 60 } }];
"""), 300, 220)
    run = run_lib(wf, "Run on a0-nix (start + wait)", 540, 220)
    rep = wf.node("Build report", "n8n-nodes-base.code", 2, code(r"""
const j = $input.first().json;
const r = j.result || {};
const roots = r.roots || [];
const drifted = roots.filter(x => x.exit === 2);
const failed = roots.filter(x => x.exit !== 0 && x.exit !== 2);
const lines = [];
if (j.state === 'refused' || j.timed_out || (!roots.length && j.state !== 'ok')) {
  lines.push(`Drift run **${j.state}**${j.timed_out ? ' (timed out)' : ''}: ${(r.error || (j.log_tail || []).slice(-3).join(' / ')).slice(0, 500)}`);
}
for (const x of drifted) {
  lines.push(`**${x.root}**: ${x.summary || 'changes'}`);
  for (const c of x.changes.slice(0, 8)) lines.push(`- ${c}`);
  if (x.changes.length > 8) lines.push(`- … ${x.changes.length - 8} more`);
}
for (const x of failed) lines.push(`**${x.root}** plan FAILED: ${(x.errors[0] || 'see run log').slice(0, 200)}`);
if (r.main_dirty && r.main_dirty.length) lines.push(`\n_main checkout has uncommitted files: ${r.main_dirty.join(', ')}_`);
// greatfox off (usual at night): its VMs/leaf-20/settings were left out of the plans, not failed.
const gfNote = (r.greatfox || '').startsWith('down') ? '\n_greatfox was off: its resources were not checked._' : '';
if (gfNote) lines.push(gfNote);
const clean = j.state === 'ok';
let msg = lines.join('\n');
if (msg.length > 3800) msg = msg.slice(0, 3800) + '\n…';
return [{ json: {
  clean, state: j.state, run: j.run,
  title: clean ? `Drift check: all ${roots.length} roots match main`
               : `Drift: ${drifted.length} root(s) differ, ${failed.length} failed (main ${(r.head || '').split(' ')[0]})`,
  message: clean ? `Every root plans clean against ${r.head || 'main'}.${gfNote}` : msg,
  priority: failed.length || j.state === 'failed' || j.timed_out ? 4 : 3,
  tags: clean ? ['white_check_mark'] : (failed.length ? ['x', 'construction'] : ['construction']),
  monday: new Date().getDay() === 1,
}}];
"""), 780, 220)
    any_ = wf.node("Anything to report?", "n8n-nodes-base.if", 2,
                   if_([cond("={{ $json.clean }}", "false", None, "boolean")]), 1000, 220)
    notify = wf.node("ntfy: drift report", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', title: $json.title, message: $json.message, priority: $json.priority, "
        "tags: $json.tags, markdown: true, click: " + EXEC_URL[3:-3] + " }) }}"), 1240, 120)
    mon = wf.node("Monday heartbeat?", "n8n-nodes-base.if", 2,
                  if_([cond("={{ $json.monday }}", "true", None, "boolean")]), 1240, 340)
    hb = wf.node("ntfy: all clean (weekly)", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', title: $json.title, message: $json.message, priority: 2, "
        "tags: $json.tags }) }}"), 1480, 300)
    wf.chain(sch, job)
    wf.chain(man, job)
    wf.chain(job, run, rep, any_)
    wf.link(any_, notify, 0)
    wf.link(any_, mon, 1)
    wf.link(mon, hb, 0)
    return wf.dump()


# ================================================================ 2. Alertmanager webhook triage
def alerts():
    wf = WF("lylatAlertTriage", "alerts · Alertmanager webhook → triage → ntfy", ["lylat", "alerts"])
    wf.note("""## Alertmanager → n8n → ntfy (with a local-LLM first look)
Today Alertmanager's receiver is `null`: alerts fire and nobody hears. This gives them a voice.

**To switch it on** (monitoring-config, alertmanager.yml): a receiver
```yaml
- name: n8n
  webhook_configs:
    - url: https://n8n.lylat.space/webhook/alertmanager
      send_resolved: true
      http_config:
        authorization: { credentials_file: /etc/alertmanager/n8n.token }   # Bearer token
```
The token is in `~/n8n-jobs/secrets/alertmanager-webhook.token` on a0-nix (n8n credential
"Alertmanager → n8n webhook token"). Then activate this workflow.

**Steps:** split the group into alerts → drop known noise (greatfox/leaf-20/gf.pbs being off on purpose, the
Watchdog) → dedupe (same alert + same status within 6 h is sent once; workflow static data, only in active
mode) → firing alerts get a 3-line "likely cause / first checks" from the local qwen on the V100 (best effort:
if the LLM is down or slow the alert still goes out) → ntfy with priority by severity. Resolved alerts go out
quietly (priority 2).""", -560, -120, w=540, h=600, color=6)
    hook = wf.node("Alertmanager webhook", "n8n-nodes-base.webhook", 2,
                   {"httpMethod": "POST", "path": "alertmanager", "authentication": "headerAuth",
                    "responseMode": "onReceived", "options": {"responseCode": 200}}, 60, 220, CRED_AM,
                   webhookId=nid())
    split = wf.node("Split, drop noise, dedupe", "n8n-nodes-base.code", 2, code(r"""
// Alertmanager sends one group: { status, alerts: [ { status, labels, annotations, startsAt, endsAt, fingerprint } ] }
const NOISE = [
  // greatfox (standalone PVE) is powered off on purpose, often at night: its own targets and what runs on it.
  a => /greatfox|leaf-20|gf\.pbs/.test(a.labels.host || a.labels.instance || ''),
  a => a.labels.alertname === 'Watchdog' || a.labels.alertname === 'InfoInhibitor',
];
const REPEAT_HOURS = 6;
const seen = $getWorkflowStaticData('global');           // persists between runs of the ACTIVE workflow
seen.alerts = seen.alerts || {};
const now = Date.now();
for (const [k, t] of Object.entries(seen.alerts)) if (now - t > 7 * 86400e3) delete seen.alerts[k];

const body = $input.first().json.body || {};
const out = [];
for (const a of body.alerts || []) {
  a.labels = a.labels || {}; a.annotations = a.annotations || {};
  if (NOISE.some(f => f(a))) continue;
  const key = `${a.fingerprint}|${a.status}`;
  if (seen.alerts[key] && now - seen.alerts[key] < REPEAT_HOURS * 3600e3) continue;
  seen.alerts[key] = now;
  out.push({ json: {
    status: a.status,                                   // firing | resolved
    alertname: a.labels.alertname,
    severity: a.labels.severity || 'warning',
    host: a.labels.host || a.labels.instance || a.labels.job || '?',
    summary: a.annotations.summary || a.annotations.description || '',
    labels: a.labels,
    startsAt: a.startsAt,
    generatorURL: a.generatorURL,
  }});
}
return out;
"""), 300, 220)
    firing = wf.node("Firing?", "n8n-nodes-base.if", 2, if_([cond("={{ $json.status }}", "equals", "firing")]), 540, 220)
    llm = wf.node("Local LLM: likely cause + first checks", "n8n-nodes-base.httpRequest", 4.2, http_json(
        "POST", LLM,
        "={{ JSON.stringify({ model: '" + LLM_MODEL + "', max_tokens: 220, temperature: 0.2, messages: ["
        "{ role: 'system', content: 'You are the on-call helper for a homelab (Proxmox+Ceph, VyOS EVPN leaves, MikroTik spines, "
        "Talos Kubernetes, Prometheus/Loki). Given one Prometheus alert, answer in at most 3 short lines: 1) most likely cause, "
        "2) first two things to check (commands or dashboards). No preamble. If unsure, say so.' },"
        "{ role: 'user', content: 'Alert ' + $json.alertname + ' (' + $json.severity + ') on ' + $json.host + ': ' + $json.summary + "
        "'\\nLabels: ' + JSON.stringify($json.labels) }] }) }}", timeout=60000), 780, 120,
        onError="continueRegularOutput", retryOnFail=False)
    fmt = wf.node("Format firing", "n8n-nodes-base.code", 2, code(r"""
// Pair each LLM answer with its alert (same order); an LLM error leaves the hint empty, the alert still goes out.
const alerts = $('Firing?').all();
const PRIO = { critical: 5, warning: 4, info: 2 };
return $input.all().map((r, i) => {
  const a = alerts[i].json;
  const hint = r.json?.choices?.[0]?.message?.content?.trim();
  return { json: {
    title: `${a.severity.toUpperCase()}: ${a.alertname} on ${a.host}`,
    message: `${a.summary}${hint ? `\n\n**First look (local qwen, may be wrong):**\n${hint}` : ''}\n\n_since ${a.startsAt}_`,
    priority: PRIO[a.severity] || 3,
    tags: a.severity === 'critical' ? ['rotating_light'] : ['warning'],
    click: 'https://grafana.lylat.space/alerting/list',
  }};
});
"""), 1020, 120)
    resolved = wf.node("Format resolved", "n8n-nodes-base.code", 2, code(r"""
return $input.all().map(i => ({ json: {
  title: `resolved: ${i.json.alertname} on ${i.json.host}`,
  message: i.json.summary || 'resolved', priority: 2, tags: ['white_check_mark'],
  click: 'https://grafana.lylat.space/alerting/list',
}}));
"""), 780, 340)
    send = wf.node("ntfy: alert", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', title: $json.title, message: $json.message, priority: $json.priority, "
        "tags: $json.tags, markdown: true, click: $json.click }) }}"), 1260, 220)
    wf.chain(hook, split, firing)
    wf.link(firing, llm, 0)
    wf.link(firing, resolved, 1)
    wf.chain(llm, fmt, send)
    wf.chain(resolved, send)
    return wf.dump()


# ================================================================ 3. Forgejo PR: plan → approve → merge → apply
def change():
    wf = WF("lylatChangePipe1", "change · Forgejo PR → plan → approve → apply", ["lylat", "change", "writes"])
    wf.note(f"""## Change pipeline: every repo change (human or AI) the same way
Covers VM deployments, new VNIs/VRFs/zones, fw-wan changes, port changes: anything that is an edit in the tofu
repo. The AI (Hermes) only opens a PR; **you** approve on your phone; n8n never invents changes.

1. **Forgejo PR event** (opened / synchronized / reopened, base `main`) or **Run by hand** with a branch name.
2. **Plan on a0-nix**: runner `start plan <branch>` fetches the branch, finds the roots its diff touches
   (direct root files, linked inventory tfvars, sourced modules; unknown reach = every root) and plans them in a
   throwaway worktree. Plans are kept with the run.
3. **Comment the plan on the PR** (per root: summary + changed resources).
4. **ntfy approval**: Approve / Reject buttons POST to this execution's resume URL with a one-time nonce;
   24 h timeout = expired. (ntfy topics are open to anyone who knows the name: keep `{TOPIC}` private or put an
   access token on it before trusting the buttons.)
5. **Approved** → merge the PR on Forgejo → runner `start apply <plan-run>`: fast-forwards main to origin/main,
   re-plans each root and applies ONLY if the fresh plan equals the approved one, root by root, `-parallelism=1`.
6. **Post-check** in Prometheus (targets down, firing alerts) → comment + ntfy.

**Switches:** `apply` is disabled in the runner until `apply` is added to `~/.config/lylat/n8n-jobs.enable` on
a0-nix; until then step 5 reports `refused` and nothing changes. Fill the "Forgejo API token" credential
(a bot user's token with repo write) before activating. Forgejo webhook: `https://n8n.lylat.space/webhook/forgejo-pr`,
Authorization header = the "Forgejo → n8n webhook token" credential (`~/n8n-jobs/secrets/forgejo-webhook.token`).

Not covered on purpose: fabric changes still want the canary order (leaf-11 first); a fabric PR should be
split into canary + rest, or applied by hand.""", -640, -200, w=600, h=760, color=6)
    hook = wf.node("Forgejo PR event", "n8n-nodes-base.webhook", 2,
                   {"httpMethod": "POST", "path": "forgejo-pr", "authentication": "headerAuth",
                    "responseMode": "onReceived", "options": {"responseCode": 202}}, 0, 120, CRED_FJ_HOOK,
                   webhookId=nid())
    man = wf.node("Run by hand", "n8n-nodes-base.manualTrigger", 1, {}, 0, 360)
    setb = wf.node("Branch to plan (edit me)", "n8n-nodes-base.code", 2, code(r"""
// Manual runs: plan this branch (must exist on Forgejo). pr: the PR number to comment on, or null.
return [{ json: { manual: true, branch: 'my-feature-branch', pr: null, title: 'manual plan', url: null, author: 'houndsolo' } }];
"""), 220, 360)
    norm = wf.node("Normalize PR event", "n8n-nodes-base.code", 2, code(r"""
// Forgejo/Gitea pull_request webhook -> { branch, pr, title, url, author }. Everything else is ignored.
const b = $input.first().json.body || {};
const pr = b.pull_request || {};
const wanted = ['opened', 'synchronized', 'reopened'];
if (!wanted.includes(b.action) || pr.base?.ref !== 'main' || pr.draft || (pr.title || '').startsWith('WIP')) return [];
if (pr.head?.repo?.full_name && pr.head.repo.full_name !== pr.base?.repo?.full_name) return [];  // no forks
return [{ json: { manual: false, branch: pr.head.ref, pr: pr.number, title: pr.title, url: pr.html_url,
                  author: pr.user?.login, sha: pr.head.sha } }];
"""), 220, 120)
    job = wf.node("Job: plan branch", "n8n-nodes-base.code", 2, code(r"""
const pr = $input.first().json;
return [{ json: { job: 'plan', args: [pr.branch], max_minutes: 90, poll_seconds: 30 } }];
"""), 460, 240)
    run = run_lib(wf, "Plan on a0-nix", 680, 240)
    summ = wf.node("Plan summary", "n8n-nodes-base.code", 2, code(r"""
const pr = $('Job: plan branch').first().json;                       // job args
const ctx = $('Job: plan branch').first().json;
const src = ($('Normalize PR event').isExecuted ? $('Normalize PR event') : $('Branch to plan (edit me)')).first().json;
const j = $input.first().json;
const r = j.result || {};
const roots = r.roots || [];
const parts = [`### n8n plan of \`${src.branch}\` @ ${r.commit || '?'}`, ''];
if (!roots.length) parts.push(`No root to plan (files: ${(r.files || []).join(', ') || 'none'}).`);
for (const x of roots) {
  const icon = x.exit === 0 ? '✅' : x.exit === 2 ? '📝' : '❌';
  parts.push(`${icon} **${x.root}**: ${x.summary || (x.errors || [])[0] || 'no summary'}`);
  for (const c of (x.changes || []).slice(0, 25)) parts.push(`  - \`${c}\``);
  if ((x.changes || []).length > 25) parts.push(`  - … ${x.changes.length - 25} more`);
}
if (j.state === 'refused' || j.timed_out) parts.push(`\n**${j.state}**${j.timed_out ? ' (timed out)' : ''}: ${r.error || ''}`);
parts.push(`\nRun \`${j.run}\` on a0-nix · [n8n execution](https://n8n.lylat.space/workflow/${$workflow.id}/executions/${$execution.id})`);
const nonce = Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2);
return [{ json: {
  ...src, plan_run: j.run, state: j.state, comment: parts.join('\n'),
  changed: (r.changed_roots || []).join(', '), failed: (r.failed || []).join(', '),
  short: roots.map(x => `${x.root}: ${x.summary || 'error'}`).join('\n').slice(0, 1500),
  nonce,
}}];
"""), 900, 240)
    has_pr = wf.node("PR to comment on?", "n8n-nodes-base.if", 2,
                     if_([cond("={{ $json.pr }}", "notEmpty", None)]), 1120, 240)
    comment = wf.node("Comment plan on PR", "n8n-nodes-base.httpRequest", 4.2, http_json(
        "POST", f"={{{{ '{FORGEJO}/api/v1/repos/{REPO}/issues/' + $json.pr + '/comments' }}}}",
        "={{ JSON.stringify({ body: $json.comment }) }}", auth_cred=True), 1340, 140, CRED_FJ_API,
        onError="continueRegularOutput")
    back = wf.node("Plan context", "n8n-nodes-base.code", 2, code(r"""
return [{ json: $('Plan summary').first().json }];
"""), 1560, 240)
    changes = wf.node("Changes to apply?", "n8n-nodes-base.if", 2,
                      if_([cond("={{ $json.state }}", "equals", "changes")]), 1780, 240)
    ask = wf.node("ntfy: approve?", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', priority: 4, tags: ['memo'], markdown: true, "
        "title: 'Apply ' + $json.branch + '? (' + $json.changed + ')', "
        "message: ($json.title || '') + '\\n\\n' + $json.short, click: $json.url || undefined, actions: ["
        "{ action: 'http', label: 'Approve', url: $execution.resumeUrl + '?decision=approve&nonce=' + $json.nonce, method: 'POST', clear: true },"
        "{ action: 'http', label: 'Reject', url: $execution.resumeUrl + '?decision=reject&nonce=' + $json.nonce, method: 'POST', clear: true }"
        "].concat($json.url ? [{ action: 'view', label: 'PR', url: $json.url }] : []) }) }}"), 2000, 140)
    wait = wf.node("Wait for decision (24 h)", "n8n-nodes-base.wait", 1.1,
                   {"resume": "webhook", "httpMethod": "POST", "limitWaitTime": True, "limitType": "afterTimeInterval",
                    "resumeAmount": 24, "resumeUnit": "hours", "options": {}}, 2220, 140, webhookId=nid())
    dec = wf.node("Decision", "n8n-nodes-base.code", 2, code(r"""
const ctx = $('Plan context').first().json;
const q = $input.first().json.query || {};
let decision = 'expired';                                   // the wait timed out: no webhook call
if (q.decision) decision = q.nonce === ctx.nonce ? q.decision : 'bad-nonce';
return [{ json: { ...ctx, decision } }];
"""), 2440, 140)
    appr = wf.node("Approved?", "n8n-nodes-base.if", 2,
                   if_([cond("={{ $json.decision }}", "equals", "approve")]), 2660, 140)
    merge = wf.node("Merge PR on Forgejo", "n8n-nodes-base.httpRequest", 4.2, http_json(
        "POST", f"={{{{ '{FORGEJO}/api/v1/repos/{REPO}/pulls/' + $json.pr + '/merge' }}}}",
        "={{ JSON.stringify({ Do: 'merge', merge_message_field: 'Merged by n8n after approval (plan run ' + $json.plan_run + ')' }) }}",
        auth_cred=True), 2880, 40, CRED_FJ_API)
    ajob = wf.node("Job: apply approved plan", "n8n-nodes-base.code", 2, code(r"""
const ctx = $('Decision').first().json;
return [{ json: { job: 'apply', args: [ctx.plan_run], max_minutes: 120, poll_seconds: 30 } }];
"""), 3100, 40)
    arun = run_lib(wf, "Apply on a0-nix", 3320, 40)
    pc1 = wf.node("Post-check: targets down", "n8n-nodes-base.httpRequest", 4.2,
                  prom_query("count(up == 0) or vector(0)"), 3540, 40, onError="continueRegularOutput")
    pc2 = wf.node("Post-check: firing alerts", "n8n-nodes-base.httpRequest", 4.2,
                  prom_query('count(ALERTS{alertstate="firing"}) or vector(0)'), 3760, 40, onError="continueRegularOutput")
    arep = wf.node("Apply report", "n8n-nodes-base.code", 2, code(r"""
const ctx = $('Decision').first().json;
const a = $('Apply on a0-nix').first().json;
const v = n => Number($(n).first().json?.data?.result?.[0]?.value?.[1] ?? NaN);
const down = v('Post-check: targets down'), firing = v('Post-check: firing alerts');
const applied = (a.result?.applied || []).map(x => `${x.root}: ${x.summary || 'exit ' + x.exit}`).join('\n');
const ok = a.state === 'ok';
return [{ json: { ...ctx, ok,
  title: `${ok ? 'Applied' : 'Apply ' + a.state}: ${ctx.branch}`,
  message: `${applied || a.result?.error || ''}\n\nAfter apply: ${down} targets down, ${firing} alerts firing.`,
  comment: `### n8n apply: **${a.state}**\n\n${applied || a.result?.error || ''}\n\nPost-check: ${down} scrape targets down, ${firing} alerts firing (Prometheus mon01).`,
}}];
"""), 3980, 40)
    rej = wf.node("Not applied", "n8n-nodes-base.code", 2, code(r"""
const c = $input.first().json;
return [{ json: { ...c, ok: false, title: `Not applied (${c.decision}): ${c.branch}`,
  message: `Decision: ${c.decision}. Nothing changed.`, comment: `n8n: not applied (${c.decision}).` } }];
"""), 2880, 260)
    nochg = wf.node("Nothing to apply / plan failed", "n8n-nodes-base.code", 2, code(r"""
const c = $input.first().json;
return [{ json: { ...c, ok: c.state === 'ok', title: c.state === 'ok' ? `Plan clean: ${c.branch}` : `Plan ${c.state}: ${c.branch}`,
  message: c.state === 'ok' ? 'No changes in any touched root.' : `Failed roots: ${c.failed || '?'}\n\n${c.short}`, comment: null } }];
"""), 2000, 380)
    fc = wf.node("Comment result on PR", "n8n-nodes-base.httpRequest", 4.2, http_json(
        "POST", f"={{{{ '{FORGEJO}/api/v1/repos/{REPO}/issues/' + $json.pr + '/comments' }}}}",
        "={{ JSON.stringify({ body: $json.comment }) }}", auth_cred=True), 4220, 140, CRED_FJ_API,
        onError="continueRegularOutput")
    fin = wf.node("ntfy: result", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', title: $('Result').first().json.title, message: $('Result').first().json.message, "
        "priority: $('Result').first().json.ok ? 3 : 4, tags: $('Result').first().json.ok ? ['white_check_mark'] : ['x'], "
        "markdown: true, click: " + EXEC_URL[3:-3] + " }) }}"), 4660, 240)
    result = wf.node("Result", "n8n-nodes-base.noOp", 1, {}, 4000, 260)
    hasc = wf.node("Comment to post?", "n8n-nodes-base.if", 2, if_([
        cond("={{ $json.pr }}", "notEmpty", None), cond("={{ $json.comment }}", "notEmpty", None)]), 4220, 300)
    wf.chain(hook, norm, job)
    wf.chain(man, setb, job)
    wf.chain(job, run, summ, has_pr)
    wf.link(has_pr, comment, 0)
    wf.link(has_pr, back, 1)
    wf.chain(comment, back, changes)
    wf.link(changes, ask, 0)
    wf.link(changes, nochg, 1)
    wf.chain(ask, wait, dec, appr)
    wf.link(appr, merge, 0)
    wf.link(appr, rej, 1)
    wf.chain(merge, ajob, arun, pc1, pc2, arep, result)
    wf.chain(rej, result)
    wf.chain(nochg, result)
    wf.link(result, hasc)
    wf.link(hasc, fc, 0)
    wf.link(hasc, fin, 1)
    wf.link(fc, fin)
    return wf.dump()


# ================================================================ 4. VyOS rolling upgrade
def vyos():
    wf = WF("lylatVyosUpgrade", "upgrade · VyOS build + rolling upgrade (canary → fabric)", ["lylat", "upgrade", "writes"])
    wf.note("""## VyOS: build the patched image, then roll it out (canary first, health gate after every host)
Manual only: you pick the time. Parameters in **Upgrade parameters**.

**A. Build** (`build_new_image: true`, ~1 h): runner job `vyos-build` on a0-nix starts VM 150 vyos-build-vm if
it's off, copies `tooling/vyos-image/` over and runs `build.sh`: fresh vyos-build `rolling` → checks which of our
fixes upstream already has → flavor **generic** (`generic.toml`: iso + qcow2, cloud-init, guest agent; `add
system image` refuses any other flavor) → kernel with **b853b94** (IPv6 onlink nexthop, needed for IPv6-VTEP D-VNI
routes; skipped automatically once the pinned kernel has it) → `build-vyos-image --version 1.5-rolling-<ts>
generic` → verifies the ISO (version.json flavor generic, vmlinuz = patched kernel, frr ≥ 10.7.1 inside) →
publishes iso to `cephfs:import/` + `cephfs:iso/`, qcow2 to `cephfs:import/` (sha256 checked) → shuts VM 150 down
again. Patch list and why: `tooling/vyos-image/README.md`. Never changes `vm_images.vyos.import_image`.
Then an ntfy **Roll out / Stop** with the manifest. (`build_new_image: false` + `image_version` reuses a build.)

**B. Rollout**: order from the runner (`vyos-order <scope>`): leaf-11 canary → VTEP leaves 12-17, 20 → external
leaves 18, 42, 19 one at a time; services = dhcp02 then dhcp01; fw-wan alone. Hosts down right now (greatfox →
leaf-20) are skipped. Per host: `start vyos-upgrade <host> <version>` → settle → gate until healthy or timeout
(all BGP sessions Established, BFD up, node_exporter up). A failed gate stops everything and pages you. After the
canary: ntfy Continue / Stop.

**Not live yet:** `vyos-upgrade` in the runner answers `refused` (not implemented, and guarded by
`~/.config/lylat/n8n-jobs.enable`). The build half works today.""",
            -680, -360, w=620, h=820, color=6)
    man = wf.node("Start (manual)", "n8n-nodes-base.manualTrigger", 1, {}, 0, 200)
    params = wf.node("Upgrade parameters (edit me)", "n8n-nodes-base.code", 2, code(r"""
return [{ json: {
  build_new_image: true,      // false: roll out an image that's already built + published (image_version)
  image_version: '',          // e.g. '1.5-rolling-202611140411' (cephfs iso/vyos-<version>-generic-amd64.iso)
  scope: 'fabric',            // fabric | services | fw-wan
  pause_after_canary: true,   // ntfy approval after leaf-11 before the rest
  settle_seconds: 120,        // after the job reports done: BGP/BFD/EVPN need a moment
  gate_minutes: 10,           // how long the health gate may take before the rollout stops
}}];
"""), 220, 200)
    bq = wf.node("Build a new image?", "n8n-nodes-base.if", 2,
                 if_([cond("={{ $json.build_new_image }}", "true", None, "boolean")]), 440, 200)
    bjob = wf.node("Job: build image", "n8n-nodes-base.code", 2, code(r"""
// version left empty: the runner names it 1.5-rolling-<UTC yyyymmddHHMM> like every image in the fleet
return [{ json: { job: 'vyos-build', args: [], max_minutes: 210, poll_seconds: 120 } }];
"""), 660, 40)
    brun = run_lib(wf, "Build on vyos-build-vm", 880, 40)
    bok = wf.node("Build ok?", "n8n-nodes-base.if", 2, if_([cond("={{ $json.state }}", "equals", "ok")]), 1100, 40)
    bsum = wf.node("Image summary + nonce", "n8n-nodes-base.code", 2, code(r"""
const r = $input.first().json.result;
const m = r.manifest;
const pk = m.packages || {};
const kernelPkg = Object.keys(pk).find(k => k.startsWith('linux-image')) || '?';
return [{ json: {
  version: r.version, manifest: m, published: r.published,
  nonce: Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2),
  text: [
    `**${r.version}** (flavor ${m.flavor}), vyos-build ${m.vyos_build_commit}`,
    `kernel ${m.kernel}: patches ${(m.kernel_patches || []).join(', ') || 'none (upstream has the fix)'}`,
    `${kernelPkg} ${pk[kernelPkg] || ''} · frr ${pk.frr || '?'} · vyos-1x ${pk['vyos-1x'] || '?'}`,
    `iso sha256 ${m.iso.sha256.slice(0, 16)}…`,
    `published: ${(r.published || []).join(', ')}`,
  ].join('\n'),
}}];
"""), 1320, -60)
    bask = wf.node("ntfy: image built, roll out?", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', priority: 4, tags: ['package'], markdown: true, "
        "title: 'VyOS image built: roll out to ' + $('Upgrade parameters (edit me)').first().json.scope + '?', "
        "message: $json.text, "
        "actions: [{ action: 'http', label: 'Roll out', url: $execution.resumeUrl + '?decision=continue&nonce=' + $json.nonce, method: 'POST', clear: true },"
        "{ action: 'http', label: 'Stop', url: $execution.resumeUrl + '?decision=stop&nonce=' + $json.nonce, method: 'POST', clear: true }] }) }}"),
        1540, -60)
    bwait = wf.node("Wait for rollout go (24 h)", "n8n-nodes-base.wait", 1.1,
                    {"resume": "webhook", "httpMethod": "POST", "limitWaitTime": True, "limitType": "afterTimeInterval",
                     "resumeAmount": 24, "resumeUnit": "hours", "options": {}}, 1760, -60, webhookId=nid())
    bgo = wf.node("Roll out?", "n8n-nodes-base.if", 2, if_([
        cond("={{ $json.query?.decision }}", "equals", "continue"),
        cond("={{ $json.query?.nonce }}", "equals", "={{ $('Image summary + nonce').first().json.nonce }}")]), 1980, -60)
    bnot = wf.node("Built, not rolled out", "n8n-nodes-base.stopAndError", 1,
                   {"errorMessage": "Image built and published, rollout not approved (stop, expired, or bad nonce)."},
                   2200, -160)
    built = wf.node("Use the new build", "n8n-nodes-base.code", 2, code(r"""
return [{ json: { version: $('Image summary + nonce').first().json.version } }];
"""), 2200, 40)
    bfail = wf.node("ntfy: build FAILED", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', priority: 4, tags: ['x'], markdown: true, "
        "title: 'VyOS image build ' + $json.state + ($json.timed_out ? ' (timed out)' : ''), "
        "message: ((($json.result || {}).error) || '') + '\\n```\\n' + ((($json.result || {}).build_log_tail) || $json.log_tail || []).slice(-12).join('\\n') + '\\n```', "
        "click: " + EXEC_URL[3:-3] + " }) }}"), 1320, 160)
    bstop = wf.node("Stop: build failed", "n8n-nodes-base.stopAndError", 1,
                    {"errorMessage": "VyOS image build failed: no router was touched (see the ntfy message)."}, 1540, 160)
    existing = wf.node("Use an existing build", "n8n-nodes-base.code", 2, code(r"""
const v = $input.first().json.image_version;
if (!/^[0-9A-Za-z.+-]+$/.test(v || '')) throw new Error('set image_version (or build_new_image: true)');
return [{ json: { version: v } }];
"""), 660, 360)
    image = wf.node("Image to roll out", "n8n-nodes-base.code", 2, code(r"""
const p = $('Upgrade parameters (edit me)').first().json;
return [{ json: { ...p, image_version: $input.first().json.version } }];
"""), 2420, 200)
    order = wf.node("Upgrade order", "n8n-nodes-base.ssh", 1, ssh("={{ 'vyos-order ' + $json.scope }}"), 2640, 200,
                    CRED_SSH)
    up = wf.node("Which VyOS hosts are up", "n8n-nodes-base.httpRequest", 4.2,
                 prom_query('up{job="vyos-node"}'), 2860, 200)
    items = wf.node("Hosts → items", "n8n-nodes-base.code", 2, code(r"""
const p = $('Image to roll out').first().json;
const ord = JSON.parse($('Upgrade order').first().json.stdout);
const upNow = new Set(($input.first().json.data?.result || []).filter(r => r.value[1] === '1').map(r => r.metric.host));
const skipped = ord.order.filter(o => !upNow.has(o.host)).map(o => o.host);
$getWorkflowStaticData('global').lastSkipped = skipped;   // for the final report
return ord.order.filter(o => upNow.has(o.host)).map((o, i) => ({ json: { ...p, ...o, index: i, skipped } }));
"""), 3080, 200)
    X = 3080 + 220   # rollout part, shifted right of the build part
    loop = wf.node("One host at a time", "n8n-nodes-base.splitInBatches", 3, {"batchSize": 1, "options": {}}, X, 200)
    hjob = wf.node("Job: upgrade this host", "n8n-nodes-base.code", 2, code(r"""
const h = $input.first().json;
return [{ json: { job: 'vyos-upgrade', args: [h.host, h.image_version], max_minutes: 45, poll_seconds: 30 } }];
"""), X + 220, 300)
    hrun = run_lib(wf, "Upgrade on a0-nix", X + 440, 300)
    ok = wf.node("Upgrade job ok?", "n8n-nodes-base.if", 2, if_([cond("={{ $json.state }}", "equals", "ok")]),
                 X + 660, 300)
    settle = wf.node("Settle", "n8n-nodes-base.wait", 1.1,
                     {"amount": "={{ $('One host at a time').first().json.settle_seconds }}", "unit": "seconds"},
                     X + 880, 200, webhookId=nid())
    gctx = wf.node("Gate context", "n8n-nodes-base.code", 2, code(r"""
const h = $('One host at a time').first().json;
const g = $getWorkflowStaticData('global');
if (g.gateHost !== h.host) { g.gateHost = h.host; g.gateDeadline = Date.now() + h.gate_minutes * 60e3; }
return [{ json: { ...h, deadline: g.gateDeadline } }];
"""), X + 1100, 200)
    bgp = wf.node("Gate: BGP sessions", "n8n-nodes-base.httpRequest", 4.2,
                  prom_query("={{ 'min(frr_bgp_peer_state{host=\"' + $json.host + '\"}) or vector(0)' }}"), X + 1320, 200)
    bfd = wf.node("Gate: BFD peers", "n8n-nodes-base.httpRequest", 4.2,
                  prom_query("={{ 'min(frr_bfd_peer_state{host=\"' + $('Gate context').first().json.host + '\"}) or vector(1)' }}"),
                  X + 1540, 200)
    hup = wf.node("Gate: node_exporter up", "n8n-nodes-base.httpRequest", 4.2,
                  prom_query("={{ 'max(up{job=\"vyos-node\",host=\"' + $('Gate context').first().json.host + '\"}) or vector(0)' }}"),
                  X + 1760, 200)
    ev = wf.node("Evaluate gate", "n8n-nodes-base.code", 2, code(r"""
const c = $('Gate context').first().json;
const val = n => Number($(n).first().json?.data?.result?.[0]?.value?.[1] ?? 0);
const bgp = val('Gate: BGP sessions'), bfd = val('Gate: BFD peers'), up = val('Gate: node_exporter up');
// frr_bgp_peer_state: 1 = Established; the min over all peers of the host must be 1. BFD 1 = up (no BFD = 1).
const healthy = bgp === 1 && bfd === 1 && up === 1;
return [{ json: { ...c, healthy, expired: !healthy && Date.now() > c.deadline, gate: { bgp, bfd, up } } }];
"""), X + 1980, 200)
    hl = wf.node("Healthy?", "n8n-nodes-base.if", 2, if_([cond("={{ $json.healthy }}", "true", None, "boolean")]),
                 X + 2200, 200)
    exp = wf.node("Gate timed out?", "n8n-nodes-base.if", 2, if_([cond("={{ $json.expired }}", "true", None, "boolean")]),
                  X + 2420, 340)
    retry = wf.node("Wait 30 s and re-check", "n8n-nodes-base.wait", 1.1, {"amount": 30, "unit": "seconds"},
                    X + 2640, 460, webhookId=nid())
    canary = wf.node("Canary done → pause?", "n8n-nodes-base.if", 2, if_([
        cond("={{ $json.stage }}", "equals", "canary"),
        cond("={{ $json.pause_after_canary }}", "true", None, "boolean")]), X + 2420, 60)
    nonce = wf.node("Approval nonce", "n8n-nodes-base.code", 2, code(r"""
const c = $input.first().json;
return [{ json: { ...c, nonce: Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2) } }];
"""), X + 2640, -40)
    ask = wf.node("ntfy: continue after canary?", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', priority: 4, tags: ['construction'], markdown: true, "
        "title: 'VyOS canary ' + $json.host + ' on ' + $json.image_version + ' healthy: continue?', "
        "message: 'Gate: BGP ' + $json.gate.bgp + ', BFD ' + $json.gate.bfd + ', up ' + $json.gate.up + '. Next: the rest of ' + $json.scope + '.', "
        "actions: [{ action: 'http', label: 'Continue', url: $execution.resumeUrl + '?decision=continue&nonce=' + $json.nonce, method: 'POST', clear: true },"
        "{ action: 'http', label: 'Stop', url: $execution.resumeUrl + '?decision=stop&nonce=' + $json.nonce, method: 'POST', clear: true }] }) }}"),
        X + 2860, -40)
    wait = wf.node("Wait for go (12 h)", "n8n-nodes-base.wait", 1.1,
                   {"resume": "webhook", "httpMethod": "POST", "limitWaitTime": True, "limitType": "afterTimeInterval",
                    "resumeAmount": 12, "resumeUnit": "hours", "options": {}}, X + 3080, -40, webhookId=nid())
    go = wf.node("Go?", "n8n-nodes-base.if", 2, if_([
        cond("={{ $json.query?.decision }}", "equals", "continue"),
        cond("={{ $json.query?.nonce }}", "equals", "={{ $('Approval nonce').first().json.nonce }}")]), X + 3300, -40)
    nxt = wf.node("Next host", "n8n-nodes-base.noOp", 1, {}, X + 3520, 140)
    stopped = wf.node("Stopped by you / expired", "n8n-nodes-base.stopAndError", 1,
                      {"errorMessage": "Rollout stopped after the canary (decision: stop, expired, or bad nonce)."},
                      X + 3520, -140)
    page = wf.node("ntfy: rollout STOPPED", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', priority: 5, tags: ['rotating_light'], markdown: true, "
        "title: 'VyOS rollout STOPPED at ' + ($json.host || $('One host at a time').first().json.host), "
        "message: ($json.gate ? 'Health gate failed: BGP ' + $json.gate.bgp + ', BFD ' + $json.gate.bfd + ', up ' + $json.gate.up : "
        "'Upgrade job ' + $json.state + ': ' + JSON.stringify($json.result || {}).slice(0, 600)) + "
        "'\\nThe remaining hosts were NOT touched.', click: " + EXEC_URL[3:-3] + " }) }}"), X + 2640, 640)
    fail = wf.node("Stop rollout", "n8n-nodes-base.stopAndError", 1,
                   {"errorMessage": "VyOS rollout stopped: upgrade job or health gate failed (see the ntfy message)."},
                   X + 2860, 640)
    done = wf.node("ntfy: rollout complete", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', priority: 3, tags: ['white_check_mark'], "
        "title: 'VyOS rollout complete: ' + $('Image to roll out').first().json.image_version + ' (' + $('Image to roll out').first().json.scope + ')', "
        "message: $input.all().length + ' hosts upgraded and healthy. Skipped (down at start): ' + "
        "(($getWorkflowStaticData('global').lastSkipped || []).join(', ') || 'none') }) }}"), X + 220, 60)
    # build part
    wf.chain(man, params, bq)
    wf.link(bq, bjob, 0)
    wf.link(bq, existing, 1)
    wf.chain(bjob, brun, bok)
    wf.link(bok, bsum, 0)
    wf.link(bok, bfail, 1)
    wf.chain(bfail, bstop)
    wf.chain(bsum, bask, bwait, bgo)
    wf.link(bgo, built, 0)
    wf.link(bgo, bnot, 1)
    wf.chain(built, image)
    wf.chain(existing, image)
    # rollout part
    wf.chain(image, order, up, items, loop)
    wf.link(loop, done, 0)          # output 0 = done
    wf.link(loop, hjob, 1)          # output 1 = loop
    wf.chain(hjob, hrun, ok)
    wf.link(ok, settle, 0)
    wf.link(ok, page, 1)
    wf.chain(settle, gctx, bgp, bfd, hup, ev, hl)
    wf.link(hl, canary, 0)
    wf.link(hl, exp, 1)
    wf.link(exp, page, 0)
    wf.link(exp, retry, 1)
    wf.link(retry, gctx)
    wf.link(canary, nonce, 0)
    wf.link(canary, nxt, 1)
    wf.chain(nonce, ask, wait, go)
    wf.link(go, nxt, 0)
    wf.link(go, stopped, 1)
    wf.link(nxt, loop)
    wf.link(page, fail)
    return wf.dump()


# ================================================================ 5. upstream release watch
def releases():
    wf = WF("lylatReleaseWatch", "watch · upstream releases → digest", ["lylat", "watch", "read-only"])
    wf.note("""## Upstream release watch (read-only)
Daily at 08:15: what we run vs what upstream published.

1. **Pinned versions** from the runner (`versions`): every container in software-versions.auto.tfvars, Talos,
   Kubernetes, the VyOS image, n8n, xmrig, nvidia_gpu_exporter, plus RouterOS read live from spine-1.
2. **Latest upstream**: GitHub `releases/latest` per repo (VyOS: newest nightly of vyos/vyos-nightly-build),
   RouterOS from upgrade.mikrotik.com (stable channel). Unauthenticated GitHub allows 60 calls/h: ~30 per run.
3. **Compare**: numeric version compare (v-prefix and distro suffixes like `-ls372`, `-fpm` ignored); VyOS by
   build date. Tags that don't parse are skipped, never guessed.
4. **Only news**: each component+version is reported once (workflow static data).
5. **Local LLM summary** of the release notes (breaking changes / upgrade notes, 4 bullets) for at most
   6 components per day, then one ntfy digest. Use it to decide; the upgrade itself is a PR (change pipeline)
   or the VyOS rollout.""", -560, -140, w=520, h=560, color=4)
    sch = wf.node("Daily 08:15", "n8n-nodes-base.scheduleTrigger", 1.2,
                  {"rule": {"interval": [{"field": "cronExpression", "expression": "15 8 * * *"}]}}, 0, 120)
    man = wf.node("Run now (manual)", "n8n-nodes-base.manualTrigger", 1, {}, 0, 320)
    ver = wf.node("Pinned versions (a0-nix)", "n8n-nodes-base.ssh", 1, ssh("versions"), 220, 220, CRED_SSH)
    items = wf.node("Components → items", "n8n-nodes-base.code", 2, code(r"""
const v = JSON.parse($input.first().json.stdout);
return Object.entries(v.components)
  .filter(([, c]) => c.upstream && !c.upstream.startsWith('special:'))
  .map(([name, c]) => ({ json: {
    name, current: c.current, source: c.source, repo: c.upstream,
    // VyOS publishes nightlies as normal releases: take the newest one, not "latest".
    url: name === 'vyos' ? `https://api.github.com/repos/${c.upstream}/releases?per_page=1`
                         : `https://api.github.com/repos/${c.upstream}/releases/latest`,
  }}))
  .concat(v.components.routeros ? [{ json: { name: 'routeros', current: v.components.routeros.current,
    source: v.components.routeros.source, repo: 'mikrotik', url: 'https://upgrade.mikrotik.com/routeros/NEWESTa7.stable' } }] : []);
"""), 440, 220)
    gh = wf.node("Latest upstream release", "n8n-nodes-base.httpRequest", 4.2,
                 {"method": "GET", "url": "={{ $json.url }}", "sendHeaders": True,
                  "headerParameters": {"parameters": [{"name": "User-Agent", "value": "lylat-n8n-release-watch"},
                                                      {"name": "Accept", "value": "application/vnd.github+json"}]},
                  "options": {"timeout": 20000, "batching": {"batch": {"batchSize": 5, "batchInterval": 1000}},
                              "response": {"response": {"responseFormat": "autodetect"}}}},
                 660, 220, onError="continueRegularOutput")
    cmp_ = wf.node("Compare + only news", "n8n-nodes-base.code", 2, code(r"""
const comps = $('Components → items').all().map(i => i.json);
const seen = $getWorkflowStaticData('global'); seen.reported = seen.reported || {};
const num = s => (String(s).replace(/^v/, '').match(/^\d+(\.\d+)*/) || [null])[0];
const cmp = (a, b) => { const x = a.split('.').map(Number), y = b.split('.').map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d; } return 0; };
const vyosDate = s => { const m = String(s).match(/(20\d{2})[.]?(\d{2})[.]?(\d{2})/); return m ? m[1] + m[2] + m[3] : null; };
const out = [];
$input.all().forEach((r, i) => {
  const c = comps[i];
  let latest, notes = '', link = '';
  if (c.name === 'routeros') {
    latest = String(r.json.data || r.json || '').split(' ')[0];
    link = 'https://mikrotik.com/download/changelogs';
  } else {
    const rel = Array.isArray(r.json) ? r.json[0] : r.json;
    if (!rel || !rel.tag_name || rel.prerelease) return;
    latest = rel.tag_name; notes = (rel.body || '').slice(0, 6000); link = rel.html_url;
  }
  let newer;
  if (c.name === 'vyos') { const a = vyosDate(c.current), b = vyosDate(latest); if (!a || !b) return; newer = b > a; }
  else { const a = num(c.current), b = num(latest); if (!a || !b) return; newer = cmp(b, a) > 0; }
  if (!newer) return;
  const key = `${c.name}@${latest}`;
  if (seen.reported[key]) return;
  seen.reported[key] = Date.now();
  out.push({ json: { ...c, latest, notes, link } });
});
return out.slice(0, 12);
"""), 880, 220)
    anyn = wf.node("Anything new?", "n8n-nodes-base.if", 2,
                   if_([cond("={{ $json.name }}", "notEmpty", None)]), 1100, 220)
    llm = wf.node("Local LLM: what changed", "n8n-nodes-base.httpRequest", 4.2, http_json(
        "POST", LLM,
        "={{ JSON.stringify({ model: '" + LLM_MODEL + "', max_tokens: 200, temperature: 0.2, messages: ["
        "{ role: 'system', content: 'Summarize software release notes for a homelab operator in at most 4 short bullets: breaking changes, "
        "required upgrade steps, notable fixes. Say \"no notes\" if the text is empty. No preamble.' },"
        "{ role: 'user', content: $json.name + ' ' + $json.current + ' -> ' + $json.latest + '\\n\\n' + ($json.notes || '') }] }) }}",
        timeout=90000), 1320, 140, onError="continueRegularOutput")
    dig = wf.node("Digest", "n8n-nodes-base.code", 2, code(r"""
const news = $('Anything new?').all().map(i => i.json);
const sums = $input.all();
const parts = news.map((n, i) => {
  const s = i < 6 ? (sums[i]?.json?.choices?.[0]?.message?.content || '').trim() : '';
  return `**${n.name}** ${n.current} → **${n.latest}** ([notes](${n.link}))${s ? '\n' + s : ''}`;
});
let msg = parts.join('\n\n');
if (msg.length > 3900) msg = msg.slice(0, 3900) + '\n…';
return [{ json: { title: `${news.length} upstream release(s) newer than what we run`, message: msg } }];
"""), 1540, 140)
    send = wf.node("ntfy: release digest", "n8n-nodes-base.httpRequest", 4.2, ntfy(
        "={{ JSON.stringify({ topic: '" + TOPIC + "', title: $json.title, message: $json.message, priority: 2, "
        "tags: ['package'], markdown: true }) }}"), 1760, 140)
    wf.chain(sch, ver)
    wf.chain(man, ver)
    wf.chain(ver, items, gh, cmp_, anyn)
    wf.link(anyn, llm, 0)
    wf.chain(llm, dig, send)
    return wf.dump()


if __name__ == "__main__":
    for f in (lib(), drift(), alerts(), change(), vyos(), releases()):
        print(f)
