#!/usr/bin/env python3
# Managed by OpenTofu (services-config, hermes.tf). Hermes model usage for Prometheus (monitoring-config job hermes,
# dashboard Services/local-ai): sums of every profile's state.db table session_model_usage, read-only, on each scrape.
# Counters only grow until sessions are deleted (a drop = a counter reset to Prometheus, which rate()/increase() handle).
#   hermes-usage-exporter.py --listen 10.55.24.65:9466 --home /var/lib/hermes/.hermes
import argparse, glob, os, sqlite3, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

FIELDS = [  # column, metric suffix, help
    ("api_call_count", "api_calls_total", "Model API calls"),
    ("input_tokens", "input_tokens_total", "Input (prompt) tokens, not counting cache reads"),
    ("output_tokens", "output_tokens_total", "Output (completion) tokens"),
    ("cache_read_tokens", "cache_read_tokens_total", "Prompt tokens served from the provider's cache"),
    ("cache_write_tokens", "cache_write_tokens_total", "Prompt tokens written to the provider's cache"),
    ("reasoning_tokens", "reasoning_tokens_total", "Reasoning tokens"),
    ("estimated_cost_usd", "estimated_cost_usd_total", "Hermes' cost estimate in USD (0 for local models)"),
]
LOCAL_PREFIXES = ("http://10.12.", "http://127.", "http://localhost")  # the local AI hosts (10.12.0.10-12)


def esc(v):
    return str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def labels(d):
    return "{" + ",".join(f'{k}="{esc(v)}"' for k, v in d.items()) + "}"


def databases(home):
    yield "default", os.path.join(home, "state.db")
    for path in sorted(glob.glob(os.path.join(home, "profiles", "*", "state.db"))):
        yield path.split(os.sep)[-2], path


def collect(home):
    rows, sessions, last_activity, errors = [], {}, {}, 0
    t0 = time.monotonic()
    for profile, path in databases(home):
        if not os.path.exists(path):
            continue
        try:
            db = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=5)
            cols = ", ".join(f"sum({c})" for c, _, _ in FIELDS)
            for model, provider, base_url, *sums in db.execute(
                f"select model, billing_provider, billing_base_url, {cols} from session_model_usage group by 1, 2, 3"
            ):
                rows.append((profile, model, provider or "unknown", base_url or "", [v or 0 for v in sums]))
            for source, n in db.execute("select source, count(*) from sessions group by 1"):
                sessions[(profile, source)] = n
            row = db.execute("select max(coalesce(last_activity_at, started_at)) from sessions").fetchone()
            if row and row[0]:
                last_activity[profile] = row[0]
            db.close()
        except sqlite3.Error:
            errors += 1
    # A model is local when any of its rows went to a local host (some older rows carry no base URL).
    local_models = {model for _, model, _, url, _ in rows if url.startswith(LOCAL_PREFIXES)}
    usage = {}
    for profile, model, provider, _, sums in rows:
        key = (profile, model, provider, "true" if model in local_models else "false")
        acc = usage.setdefault(key, [0.0] * len(FIELDS))
        for i, v in enumerate(sums):
            acc[i] += v
    out = []
    for i, (_, suffix, help_) in enumerate(FIELDS):
        name = f"hermes_model_{suffix}"
        out += [f"# HELP {name} {help_}, by profile/model/provider (local = a local AI host).", f"# TYPE {name} counter"]
        for (profile, model, provider, local), acc in sorted(usage.items()):
            out.append(f"{name}{labels({'profile': profile, 'model': model, 'provider': provider, 'local': local})} {acc[i]:.17g}")
    out += ["# HELP hermes_sessions_total Sessions in state.db, by profile and source.", "# TYPE hermes_sessions_total counter"]
    out += [f"hermes_sessions_total{labels({'profile': p, 'source': s})} {n}" for (p, s), n in sorted(sessions.items())]
    out += ["# HELP hermes_last_activity_timestamp_seconds Newest session activity per profile.",
            "# TYPE hermes_last_activity_timestamp_seconds gauge"]
    out += [f"hermes_last_activity_timestamp_seconds{labels({'profile': p})} {t:.0f}" for p, t in sorted(last_activity.items())]
    out += ["# HELP hermes_usage_read_errors state.db files that could not be read in this scrape.",
            "# TYPE hermes_usage_read_errors gauge", f"hermes_usage_read_errors {errors}",
            "# HELP hermes_usage_read_seconds Time to read every state.db.",
            "# TYPE hermes_usage_read_seconds gauge", f"hermes_usage_read_seconds {time.monotonic() - t0:.4f}"]
    return "\n".join(out) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--listen", required=True, help="address:port")
    ap.add_argument("--home", default=os.environ.get("HERMES_HOME", "/var/lib/hermes/.hermes"))
    a = ap.parse_args()
    host, port = a.listen.rsplit(":", 1)

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = urlparse(self.path).path
            if path == "/metrics":
                body, ctype = collect(a.home).encode(), "text/plain; version=0.0.4"
            elif path == "/":
                body, ctype = b"hermes-usage-exporter: /metrics\n", "text/plain"
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):  # no access log in the journal
            pass

    ThreadingHTTPServer((host, int(port)), Handler).serve_forever()


if __name__ == "__main__":
    main()
