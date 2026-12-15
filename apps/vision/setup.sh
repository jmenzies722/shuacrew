#!/bin/bash
# Installs Shua's local eyes: a Python 3.12 runtime with mlx-vlm in ~/.shuacrew/vision/venv and the UI-Venus-1.5-2B
# (6-bit) grounding model in the Hugging Face cache (~2 GB). Free, runs on this Mac only. Needs uv (brew install uv).
set -euo pipefail
HOME_DIR="$HOME/.shuacrew/vision"
mkdir -p "$HOME_DIR"
if [ ! -x "$HOME_DIR/venv/bin/python" ]; then
  uv venv --python 3.12 "$HOME_DIR/venv"
fi
uv pip install --python "$HOME_DIR/venv/bin/python" "mlx-vlm==0.8.4"
"$HOME_DIR/venv/bin/python" -c 'from huggingface_hub import snapshot_download; print(snapshot_download("mlx-community/UI-Venus-1.5-2B-6bit"))'
echo "Local eyes installed. Turn them on in Settings → Shua → Hands (on by default)."
