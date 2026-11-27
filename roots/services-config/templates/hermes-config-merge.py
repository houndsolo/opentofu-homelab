#!/opt/hermes/venv/bin/python3
"""Managed by OpenTofu (services-config, hermes.tf).

hermes-config-merge <base.yaml> <config.yaml>: deep-merge the settings OpenTofu owns (base) into Hermes'
config.yaml. Keys in base win (maps merge recursively, everything else is replaced); keys only in config.yaml
(set with `hermes config set`, provider keys added by hand) are kept. Same rule as the NixOS module on a0-nix.
Writes only when something changed, atomically, mode 0600.
"""
import copy
import os
import sys
import tempfile

import yaml


def merge(dst, src):
    for key, value in src.items():
        if isinstance(value, dict) and isinstance(dst.get(key), dict):
            merge(dst[key], value)
        else:
            dst[key] = value
    return dst


def main():
    base_path, config_path = sys.argv[1], sys.argv[2]
    with open(base_path) as f:
        base = yaml.safe_load(f) or {}
    current = {}
    if os.path.exists(config_path):
        with open(config_path) as f:
            current = yaml.safe_load(f) or {}
    merged = merge(copy.deepcopy(current), base)
    if merged == current and os.path.exists(config_path):
        return
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(config_path), prefix=".config.yaml.")
    with os.fdopen(fd, "w") as f:
        yaml.safe_dump(merged, f, sort_keys=False, default_flow_style=False)
    os.chmod(tmp, 0o600)
    os.replace(tmp, config_path)
    print(f"hermes-config-merge: updated {config_path}")


if __name__ == "__main__":
    main()
