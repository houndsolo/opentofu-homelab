# n8n job runner on a0-nix (`lylat-job`)

The only command n8n may run on a0-nix. Installed at `~/n8n-jobs/lylat-job` (copy of this file) with
`~/n8n-jobs/plan-worktree.sh` (copy of the lylat-netops skill script) next to it.

Also deployed: `~/n8n-jobs/vyos-image/` (copy of `tooling/vyos-image/`, used by `vyos-build`).

`~/.ssh/authorized_keys`:
```
command="/home/mechanic/n8n-jobs/lylat-job",restrict,from="10.20.100.21,10.20.100.22,10.20.100.23" ssh-ed25519 ... n8n@lylat-k8s
```
Pods reach a0-nix masqueraded to the k8s workers' management addresses (10.20.100.21-23); `restrict` = no
pty, no forwarding. A key leak gives exactly the jobs below.

| Job | Kind | What |
|---|---|---|
| `health` | instant | head, branch, dirty files, running tofu applies, enabled jobs, last drift run |
| `versions` | instant | pinned versions (software-versions tfvars, Talos/k8s, VyOS image, n8n, xmrig, nvidia exporter) + RouterOS live from spine-1, with the upstream repo of each |
| `vyos-order [fabric\|services\|fw-wan\|all]` | instant | upgrade order (canary leaf-11, VTEPs, external leaves one by one; dhcp02 → dhcp01; fw-wan alone) + gate queries |
| `start drift [root ...]` | detached | plan-only worktree of `main`, `tofu plan -detailed-exitcode` per root, worktree removed. Probes greatfox (10.20.7.20:8006) first; when it's off its resources are `-exclude`d (GREATFOX_EXCLUDES) and the result says `greatfox: down`. A plan of only data reads (0 to add/change/destroy) counts as clean |
| `start plan <branch>` | detached | fetches `origin/<branch>`, roots touched by the diff (root files, linked inventory tfvars, sourced modules; unknown = all), plans saved with the run |
| `start apply <plan-run>` | detached, **guarded** | clean main, fast-forward to origin/main, the plan's commit must be in main, re-plan each root and apply only if the changes equal the approved plan |
| `start vyos-build [version]` | detached | patched generic VyOS image: starts VM 150 vyos-build-vm if off, copies `~/n8n-jobs/vyos-image` (= `tooling/vyos-image`) over, runs `build.sh` (~1 h), publishes iso to cephfs `import/` + `template/iso/` and qcow2 to `import/` via macbeth (sha256 checked), shuts the VM down again if it started it |
| `start vyos-upgrade <host> <version>` | detached, **guarded** | not implemented: answers `refused` |
| `status <run>` / `runs` | instant | state (`running`, `ok`, `changes`, `failed`, `refused`), result, log tail |

Answers are one JSON object on stdout. Runs live in `~/n8n-jobs/runs/<run>/` (meta.json, result.json, log, plans).
Detached jobs survive the ssh session (n8n restarts, network changes, a k8s upgrade of n8n's own cluster).

**Guarded jobs** run only when named in `~/.config/lylat/n8n-jobs.enable` (one per line). The owner edits that
file on a0-nix; nothing in n8n can.

Update: copy `tooling/n8n-jobs/lylat-job` to `~/n8n-jobs/lylat-job` and `tooling/vyos-image/` to `~/n8n-jobs/vyos-image/`.
Test: `SSH_ORIGINAL_COMMAND="health" ~/n8n-jobs/lylat-job`.
