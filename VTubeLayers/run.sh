#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

# Prefer the already-created uv environment (including Python 3.12 on CachyOS).
if [[ ! -x .venv/bin/python ]]; then
    if command -v uv >/dev/null 2>&1; then
        uv python install 3.12
        uv venv --python 3.12 .venv
    elif command -v python3.12 >/dev/null 2>&1; then
        python3.12 -m venv .venv
    else
        echo "Python 3.12 não encontrado. Instale uv (sudo pacman -S uv) e execute novamente."
        exit 1
    fi
fi

# Do not source activate: works in Bash, Zsh and Fish because we call venv Python directly.
if command -v uv >/dev/null 2>&1; then
    uv pip install --python .venv/bin/python -r requirements.txt
else
    .venv/bin/python -m ensurepip --upgrade
    .venv/bin/python -m pip install --upgrade pip
    .venv/bin/python -m pip install -r requirements.txt
fi
.venv/bin/python - <<'CHECK'
import sys, mediapipe as mp
print("Python:", sys.version.split()[0])
print("MediaPipe:", getattr(mp, "__version__", "unknown"))
if not hasattr(mp, "solutions"):
    raise SystemExit("MediaPipe sem mp.solutions; use a versão 0.10.21.")
CHECK
exec .venv/bin/python vtube_layers.py
