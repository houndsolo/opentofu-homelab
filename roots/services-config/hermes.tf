# Hermes Agent (github.com/NousResearch/hermes-agent) on every role "hermes" VM (hermes01), moved off a0-nix so
# the agent doesn't share a box with the tofu state and the device credentials. The VM runs the Matrix gateway
# (@hermes; profile qwen = @qwen, one multiplexed process), Hermes' sessions, skills, memories and cron, and herdr
# for the agent panes the owner watches. Repo, state, lylat/OpenBao credentials, device ssh keys and the
# Claude Code / Codex logins stay on a0-nix; Hermes reaches them with `ssh a0-nix` (key made on this VM) through
# the wrappers below (`lylat ...` = `ssh a0-nix lylat ...`). Design and cutover runbook: Obsidian
# Instructions/opentofu-vm-files/07-hermes-vm.md.
#
# Install (no NixOS here): a pinned uv binary, a uv-managed CPython, and Hermes from its pinned commit with the
# commit's own uv.lock (`uv sync --frozen`, editable from /opt/hermes/src-<commit>: upstream refuses wheel builds
# outside Nix) into /opt/hermes/venv-<commit> (root-owned: the agent can't change its
# own code; versions change here only). herdr is the same pinned release binary as /etc/nixos/herdr.nix.
# Settings OpenTofu owns (var.hermes_settings, the copy of hermes.nix's settings) are rendered to
# /etc/hermes/config.base.yaml and merged into $HERMES_HOME/config.yaml before every gateway start; other keys and
# every secret (bot tokens in the profiles' .env, auth.json, the E2EE recovery keys) live only in HERMES_HOME,
# copied over from a0-nix once at cutover, never in the repo or the state.
#
# The gateway unit is installed but stays off until var.hermes.gateway_enabled = true (cutover: stop a0-nix's
# gateway first; two gateways with one bot token must never run at once).
variable "hermes" {
  description = "Hermes Agent + herdr on the role = \"hermes\" VMs (pinned versions, a0-nix access, gateway switch). null = don't deploy."
  type = object({
    # Same commit as a0-nix's flake input (hermes --version: 2026.9.24, upstream 32dbc1dc).
    repo   = optional(string, "NousResearch/hermes-agent")
    commit = optional(string, "32dbc1dcda2255fd35969ec99cfc0170988c3eca")
    python = optional(string, "3.14") # uv-managed CPython; a0-nix runs 3.14.8
    # The extras whose dependencies are all in a0-nix's Nix build (compared dist by dist), so the same tools work.
    extras = optional(list(string), [
      "all", "anthropic", "matrix", "messaging", "slack", "telegram", "discord", "wecom", "dingtalk", "feishu", "mcp",
      "acp", "uvloop", "exa", "firecrawl", "parallel-web", "fal", "edge-tts", "tts-premium", "voice", "stt-whisper",
      "audio-io", "doc-extract", "computer-use", "trace-upload", "otlp", "modal", "daytona", "vercel", "bedrock",
      "vertex", "azure-identity", "termux", "sms", "google", "youtube", "web",
    ])
    uv = optional(object({
      version = optional(string, "0.13.10")
      sha256  = optional(string, "bf65ac1a0af10f92c522d91ac096c7c0a39657647b155577e7836c2cbbb4526c") # uv-x86_64-unknown-linux-gnu.tar.gz
    }), {})
    herdr = optional(object({
      version = optional(string, "0.9.5")                                                            # = /etc/nixos/herdr.nix
      sha256  = optional(string, "14d9e8bc8b4a9e0118d77c32266f76d461f09b40342eb23752960bd89f59929d") # herdr-linux-x86_64 (herdr.nix's SRI hash)
    }), {})
    user                = optional(string, "mechanic")                # the gateway's user (uid 1000 on the debian13 image), linger on
    hermes_home         = optional(string, "/var/lib/hermes/.hermes") # same path as on a0-nix: skills, cron jobs and sessions name it
    usage_exporter_port = optional(number, 9466)                      # hermes-usage-exporter on the telemetry address (monitoring-config job hermes)
    # Off until the cutover (Obsidian runbook); true = enable + start hermes-agent.service.
    gateway_enabled = optional(bool, false)
    a0_nix = optional(object({
      address  = optional(string, "10.20.250.255") # mgmt, on-link from eth0
      host_key = optional(string, "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIErg9As6UsQ7xyQhqGW9ylEVbcrsGcrNIeYiAfRdoGpA")
      ports    = optional(list(number), [22, 22000]) # ssh, Syncthing (the vault)
      key_name = optional(string, "id_ed25519_a0nix")
    }), {})
    # Commands that run on a0-nix: name on this VM => remote command line (arguments are appended, quoted).
    remote_commands = optional(map(string), {
      lylat        = "lylat"
      lylat-obs    = "lylat-obs"
      lylat-triage = "lylat-triage"
      bao-hermes   = "bao-hermes"
      dt           = "dt"
      a0           = "cd ~/network_automation/tofu/opentofu-homelab && direnv exec ." # a0 tofu -chdir=roots/x plan ...
    })
    # Debian packages for the tools Hermes runs (browser tool: Debian's Chromium; python-olm may build from source).
    packages = optional(list(string), ["git", "curl", "jq", "ripgrep", "ffmpeg", "chromium", "nodejs", "npm", "sqlite3", "rsync", "build-essential", "cmake", "nftables", "syncthing", "openssh-client"])
  })
  default = {}

  validation {
    condition     = var.hermes == null || try(can(regex("^[0-9a-f]{40}$", var.hermes.commit)) && can(regex("^[0-9a-f]{64}$", var.hermes.uv.sha256)) && can(regex("^[0-9a-f]{64}$", var.hermes.herdr.sha256)), false)
    error_message = "hermes.commit must be a full 40-hex commit, uv.sha256 and herdr.sha256 64-hex sha256 sums."
  }
}

variable "hermes_settings" {
  description = "Hermes settings OpenTofu owns: merged into $HERMES_HOME/config.yaml before every gateway start (these keys win, others are kept). Copy of /etc/nixos/hermes.nix services.hermes-agent.settings; no secrets here."
  type        = any
  default = {
    model = { provider = "anthropic", default = "claude-opus-5-5" }
    agent = { reasoning_effort = "medium" }
    providers = {
      v100 = {
        name          = "V100 · Qwen3.8-27B Q6_K_XL (stock / abliterated, router swaps)"
        api           = "http://10.12.0.10:8080/v1"
        api_key       = "none"
        transport     = "chat_completions"
        default_model = "qwen3.8-27b-v100"
        # llama-server router mode on the V100 (~/v100-llama/models.ini): one model in VRAM at a time, asking for the
        # other one unloads it first (~15-30 s).
        models = {
          "qwen3.8-27b-v100"             = { context_length = 131072 }
          "qwen3.8-27b-abliterated-v100" = { context_length = 131072 }
        }
      }
    }
    fallback_providers = []
    auxiliary = {
      vision           = { provider = "auto", model = "auto", timeout = 300 }
      compression      = { provider = "auto", model = "auto", timeout = 600 }
      title_generation = { provider = "auto", model = "auto", timeout = 120 }
      approval         = { provider = "auto", model = "auto", timeout = 120 }
    }
    telemetry = { shared_metrics = { enabled = false, send = false } }
    plugins   = { enabled = ["herdr-agent-state"] }
    matrix    = { allowed_users = ["@houndsolo:matrix.lylat.space"] }
    browser   = { executable_path = "/usr/bin/chromium" }
    # web_search -> the lab's SearXNG (https://searxng.lylat.space, roots/talos/manifests/searxng; SEARXNG_URL in each
    # profile's .env). SearXNG can't extract pages, so web_extract stays on Firecrawl (keyless when selected).
    web = { search_backend = "searxng", extract_backend = "firecrawl" }
    # MCP servers (tools mcp_<server>_<tool>). Every one read-only by construction: its credential can't write.
    # Tokens come from the profile .env ($${VAR} is expanded by Hermes, not tofu); sampling off (no server may call
    # the model). Versions pinned; npx/uvx cache them after the first start. lazy: the first start of a new or changed
    # server is eager (fills ~/.hermes schema cache), later sessions spawn a server only when one of its tools is called.
    mcp_servers = {
      netbox = { # NetBox user hermes-mcp: view-only ObjectPermission, token write_enabled=false
        command  = "/opt/hermes/bin/uvx"
        args     = ["netbox-mcp-server==1.5.0"]
        env      = { NETBOX_URL = "https://netbox.lylat.space/", NETBOX_TOKEN = "$${NETBOX_TOKEN}" }
        timeout  = 60
        sampling = { enabled = false }
        lazy     = true # registered from the schema cache, spawned on first use (not in every session)
      }
      forgejo = {                               # Forgejo user hermes (restricted, read collaborator), token with read:* scopes only
        command  = "/usr/local/bin/forgejo-mcp" # 3.6.0, git.b4mad.industries/agentic-forges/forgejo-mcp (sha256-checked)
        args     = ["-transport", "stdio", "-url", "https://git.lylat.space"]
        env      = { FORGEJO_ACCESS_TOKEN = "$${FORGEJO_ACCESS_TOKEN}" }
        tools    = { include = ["get_*", "list_*", "search_*", "check_*"] } # 174 tools otherwise; the writes would 403 anyway
        timeout  = 60
        sampling = { enabled = false }
        lazy     = true # registered from the schema cache, spawned on first use (not in every session)
      }
      kubernetes = { # ServiceAccount kube-system/hermes-mcp (view + cluster read), config /etc/hermes/kubernetes-mcp.d
        command  = "npx"
        args     = ["-y", "kubernetes-mcp-server@0.1.3", "--config-dir", "/etc/hermes/kubernetes-mcp.d"]
        timeout  = 60
        sampling = { enabled = false }
        lazy     = true # registered from the schema cache, spawned on first use (not in every session)
      }
      opentofu = { # OpenTofu registry docs (providers, modules, resources); no credentials
        command  = "npx"
        args     = ["-y", "@opentofu/opentofu-mcp-server@0.1.5"]
        timeout  = 60
        sampling = { enabled = false }
        lazy     = true # registered from the schema cache, spawned on first use (not in every session)
      }
    }
  }
}

locals {
  hermes_vms = { for name, vm in var.vms : name => vm if vm.owner == "services-vms" && vm.role == "hermes" }

  hermes_home      = var.hermes == null ? "" : var.hermes.hermes_home
  hermes_short     = var.hermes == null ? "" : substr(var.hermes.commit, 0, 12)
  hermes_user_home = var.hermes == null ? "" : "/home/${var.hermes.user}"
  hermes_uid       = 1000 # cloud-init's first user on the debian13 image; the deploy checks it

  hermes_files = {
    for name, vm in(var.hermes == null ? {} : local.hermes_vms) : name => concat([
      { path = "/etc/systemd/system/hermes-agent.service", units = var.hermes.gateway_enabled ? ["hermes-agent"] : [], content = templatefile("${path.module}/templates/hermes-agent.service.tftpl", {
        user        = var.hermes.user
        uid         = local.hermes_uid
        home        = local.hermes_user_home
        hermes_home = local.hermes_home
      }) },
      { path = "/etc/hermes/config.base.yaml", units = var.hermes.gateway_enabled ? ["hermes-agent"] : [], restart = true, content = yamlencode(var.hermes_settings) },
      { path = "/usr/local/sbin/hermes-config-merge", mode = "0755", content = file("${path.module}/templates/hermes-config-merge.py") },
      # Interactive shells (herdr panes) use the gateway's state, like addToSystemPackages on NixOS.
      { path = "/etc/profile.d/hermes.sh", content = "# Managed by OpenTofu (services-config, hermes.tf).\nexport HERMES_HOME=${local.hermes_home}\n" },
      { path = "/etc/nftables-hermes-egress.nft", units = ["hermes-egress"], content = templatefile("${path.module}/templates/hermes-egress.nft.tftpl", {
        mgmt_if  = "eth0"
        a0_nix   = var.hermes.a0_nix.address
        a0_ports = var.hermes.a0_nix.ports
        k8s_api  = try(var.dns_hosts["k8s-api"].A, "") # the Talos VIP (talos.endpoint_vip); no record = no rule
      }) },
      # kubernetes MCP (mcp_servers.kubernetes): read-only, core toolset only (the "config" toolset would print the
      # kubeconfig and its token), Secrets denied on the client as well. The kubeconfig itself (ServiceAccount
      # kube-system/hermes-mcp, roots/talos/manifests/hermes-mcp) is hand-placed on the VM, 0600, never in tofu.
      { path = "/etc/hermes/kubernetes-mcp.d/10-lylat.toml", content = <<-EOT
          # Managed by OpenTofu (services-config, hermes.tf).
          kubeconfig = "${local.hermes_user_home}/.kube/hermes-mcp.kubeconfig"
          read_only = true
          toolsets = ["core"]
          list_output = "table"
          denied_resources = [{ group = "", version = "v1", kind = "Secret" }]
        EOT
      },
      { path = "/etc/systemd/system/hermes-egress.service", units = ["hermes-egress"], content = file("${path.module}/templates/hermes-egress.service") },
      { path = "/etc/ssh/ssh_config.d/50-a0-nix.conf", content = templatefile("${path.module}/templates/hermes-ssh.conf.tftpl", {
        a0_nix   = var.hermes.a0_nix.address
        user     = var.hermes.user
        key_name = var.hermes.a0_nix.key_name
      }) },
      { path = "/etc/ssh/a0-nix.known_hosts", content = "${var.hermes.a0_nix.address} ${var.hermes.a0_nix.host_key}\n" },
      # Model usage (tokens, calls, cost per profile/model) from state.db for Prometheus: monitoring-config job hermes
      # scrapes <telemetry address>:9466 (dashboard Services/local-ai). Read-only, as the gateway's user.
      { path = "/usr/local/libexec/hermes-usage-exporter.py", mode = "0755", units = ["hermes-usage-exporter"], content = file("${path.module}/templates/hermes-usage-exporter.py") },
      { path = "/etc/systemd/system/hermes-usage-exporter.service", units = ["hermes-usage-exporter"], content = templatefile("${path.module}/templates/hermes-usage-exporter.service.tftpl", {
        user        = var.hermes.user
        listen      = "${local.scrape_ip[name]}:${var.hermes.usage_exporter_port}"
        hermes_home = local.hermes_home
      }) },
      ], [
      for cmd, remote in var.hermes.remote_commands : {
        path = "/usr/local/bin/${cmd}", mode = "0755", content = templatefile("${path.module}/templates/hermes-remote.sh.tftpl", { name = cmd, remote = remote })
      }
    ])
  }

  # Idempotent installs, each skipped when the pinned version is already in place.
  hermes_install = var.hermes == null ? [] : [
    "[ \"$(id -u '${var.hermes.user}')\" = '${local.hermes_uid}' ] || { echo 'hermes: ${var.hermes.user} is not uid ${local.hermes_uid}' >&2; exit 1; }",
    "install -d -m 0755 /opt/hermes /opt/hermes/bin",
    # uv
    "[ \"$(/opt/hermes/bin/uv --version 2>/dev/null | cut -d' ' -f2)\" = '${var.hermes.uv.version}' ] || { t=$(mktemp -d) && curl -fsSL -o \"$t/uv.tgz\" 'https://github.com/astral-sh/uv/releases/download/${var.hermes.uv.version}/uv-x86_64-unknown-linux-gnu.tar.gz' && echo '${var.hermes.uv.sha256}  '\"$t/uv.tgz\" | sha256sum -c --quiet - && tar -xzf \"$t/uv.tgz\" -C \"$t\" && install -m 0755 \"$t\"/uv-x86_64-unknown-linux-gnu/uv \"$t\"/uv-x86_64-unknown-linux-gnu/uvx /opt/hermes/bin/ && rm -rf \"$t\" && echo 'installed uv ${var.hermes.uv.version}'; }",
    # Hermes from the pinned commit with its own lock file; the venv is per commit, /opt/hermes/venv points at it.
    "[ -x /opt/hermes/venv-${local.hermes_short}/bin/hermes ] || { t=/opt/hermes/src-${local.hermes_short} && rm -rf \"$t\" && mkdir -p \"$t\" && curl -fsSL 'https://codeload.github.com/${var.hermes.repo}/tar.gz/${var.hermes.commit}' | tar -xz -C \"$t\" --strip-components=1 && UV_PYTHON_INSTALL_DIR=/opt/hermes/python UV_PYTHON_PREFERENCE=only-managed UV_CACHE_DIR=/var/cache/hermes-uv UV_PROJECT_ENVIRONMENT=/opt/hermes/venv-${local.hermes_short} /opt/hermes/bin/uv sync -q --project \"$t\" --frozen --no-dev --compile-bytecode --python '${var.hermes.python}' ${join(" ", [for e in var.hermes.extras : "--extra '${e}'"])} && echo 'installed hermes ${local.hermes_short}'; }",
    "ln -sfn /opt/hermes/venv-${local.hermes_short} /opt/hermes/venv",
    "ln -sfn /opt/hermes/venv/bin/hermes /usr/local/bin/hermes",
    # herdr (release binary, same file as herdr.nix)
    "[ \"$(sha256sum /usr/local/bin/herdr 2>/dev/null | cut -d' ' -f1)\" = '${var.hermes.herdr.sha256}' ] || { curl -fsSL -o /usr/local/bin/.herdr.new 'https://github.com/herdrdev/herdr/releases/download/v${var.hermes.herdr.version}/herdr-linux-x86_64' && echo '${var.hermes.herdr.sha256}  /usr/local/bin/.herdr.new' | sha256sum -c --quiet - && chmod 0755 /usr/local/bin/.herdr.new && mv /usr/local/bin/.herdr.new /usr/local/bin/herdr && echo 'installed herdr ${var.hermes.herdr.version}'; }",
    # The user manager for Hermes' systemd-run --user workers and cron, also without a login.
    "loginctl enable-linger '${var.hermes.user}'",
    # The key for a0-nix, made here once; only its public half is printed (add it to a0-nix, see the runbook).
    "k='${local.hermes_user_home}/.ssh/${var.hermes.a0_nix.key_name}'; [ -s \"$k\" ] || { runuser -u '${var.hermes.user}' -- install -d -m 0700 '${local.hermes_user_home}/.ssh' && runuser -u '${var.hermes.user}' -- ssh-keygen -q -t ed25519 -N '' -C \"hermes@$(hostname)-to-a0-nix\" -f \"$k\"; }; echo \"a0-nix key: $(cat \"$k.pub\")\"",
  ]
}

module "hermes" {
  source   = "../../modules/services/quadlet-deploy"
  for_each = local.hermes_files

  name     = "hermes"
  host     = each.key
  files    = each.value
  units    = concat(["hermes-egress", "hermes-usage-exporter"], var.hermes.gateway_enabled ? ["hermes-agent"] : [])
  packages = var.hermes.packages
  dirs = [
    { path = "/var/lib/hermes", mode = "0750", owner = "${local.hermes_uid}:${local.hermes_uid}" },
    { path = local.hermes_home, mode = "0700", owner = "${local.hermes_uid}:${local.hermes_uid}" },
  ]
  checks = ["nft -c -f \"$stage/etc/nftables-hermes-egress.nft\""]
  post_install = concat(
    local.hermes_install,
    ["systemctl enable --quiet hermes-egress.service hermes-usage-exporter.service"],
    var.hermes.gateway_enabled ? ["systemctl enable --quiet hermes-agent.service"] : [],
  )
  verify = concat(
    [
      "/opt/hermes/venv/bin/python -c 'import hermes_cli, mautrix, anthropic' || { echo 'hermes venv incomplete' >&2; exit 1; }",
      "nft list table inet hermes_egress >/dev/null",
      "retry systemctl is-active -q hermes-usage-exporter.service",
    ],
    var.hermes.gateway_enabled ? ["retry systemctl is-active -q hermes-agent.service"] : [],
  )
}

resource "terraform_data" "hermes" {
  for_each = local.hermes_files

  triggers_replace = [
    sha256(module.hermes[each.key].script),
    local.hermes_vms[each.key].management_address,
    local.hermes_vms[each.key].vm_id,
    local.hermes_vms[each.key].config.ssh_username,
  ]

  connection {
    type        = "ssh"
    host        = split("/", local.hermes_vms[each.key].management_address)[0]
    user        = local.hermes_vms[each.key].config.ssh_username
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "5m"
  }

  provisioner "remote-exec" {
    inline = ["install -d -m 0700 /tmp/tofu-hermes-${self.id}"]
  }

  provisioner "file" {
    content     = module.hermes[each.key].script
    destination = "/tmp/tofu-hermes-${self.id}/deploy.sh"
  }

  provisioner "remote-exec" {
    inline = [
      "rc=0; sudo -n bash /tmp/tofu-hermes-${self.id}/deploy.sh || rc=$?; rm -rf /tmp/tofu-hermes-${self.id}; exit $rc",
    ]
  }
}

output "hermes" {
  description = "Hermes VMs: management address (ssh), pinned commit, whether the gateway is switched on."
  value = {
    for name, vm in local.hermes_vms : name => {
      ssh     = "mechanic@${split("/", vm.management_address)[0]}"
      commit  = var.hermes == null ? null : var.hermes.commit
      gateway = var.hermes == null ? false : var.hermes.gateway_enabled
    }
  }
}
