#!/bin/bash
# Downloads the notes model (2.7 GB) and registers it with Ollama as "jot-lfm2". Run once.
# It downloads the file directly because `ollama pull` ends in "no Location header" for this model.
set -euo pipefail

config="$(cd "$(dirname "$0")/../Config" && pwd)"
file="LFM2-2.6B-Transcript-Q8_0.gguf"
url="https://huggingface.co/LiquidAI/LFM2-2.6B-Transcript-GGUF/resolve/main/$file"
sha="25aa76ed4056c2d6e099240ea57d81dcf6dba3e94cf31c7d9fdc5b1cac8d90bd"

command -v ollama >/dev/null || { echo "Ollama isn't installed. Run: brew install ollama"; exit 1; }

matches() { echo "$sha  $config/$file" | shasum -a 256 -c - >/dev/null 2>&1; }

if ! matches; then
    echo "Downloading the model (2.7 GB)..."
    curl -fL -C - -o "$config/$file" "$url"
    matches || { rm -f "$config/$file"; echo "The download was damaged. Run this again."; exit 1; }
fi

# Ollama has to be running to register a model. Start it only if it isn't, and stop it afterwards.
if ! ollama list >/dev/null 2>&1; then
    ollama serve >/dev/null 2>&1 &
    server=$!
    trap 'kill "$server" 2>/dev/null || true' EXIT
    for _ in {1..60}; do ollama list >/dev/null 2>&1 && break; sleep 0.25; done
fi

(cd "$config" && ollama create jot-lfm2 -f LFM2.Modelfile)
rm -f "$config/$file"    # Ollama keeps its own copy
echo "Done. Jot can write notes on this Mac now."
