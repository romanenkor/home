#!/usr/bin/env bash
# One-command setup for Linux on AMD Strix Halo. Run as your normal user.
set -euo pipefail

repo=SC117/Qwen4-35B-A3B-abliterated-UD-GGUF
revision=a12118c9f9bdc8eb20f02122acd881a3762b2abe
image=ghcr.io/gufo-org/toolboxes/gufo-runtime@sha256:d7dd91fb093320dd655deaf8bf8a6c58ae38e383aaf5272c774ccf6a6a0a15c3
model_dir=${GUFO_MODEL_DIR:-"$HOME/models/four"}
export PATH="$HOME/.local/bin:$PATH"

die() { printf '%s\n' "$*" >&2; exit 1; }
usage() {
  cat <<'HELP'
bash setup-gufo-strix-qwen4.sh                         Install and choose a quant
bash setup-gufo-strix-qwen4.sh setup UD-Q4_K_XL         Install and download directly
bash setup-gufo-strix-qwen4.sh preview UD-Q4_K_XL       Show hf download plan (requires hf)
bash setup-gufo-strix-qwen4.sh run UD-Q4_K_XL           Start the local server via Compose
Set GUFO_MODEL_DIR to change the destination (default ~/models/four).
Menu formats: UD-Q4_K_XL and UD-Q8_K_XL. Explicit experimental: UD-Q4_K_M.
HELP
}
mode=${1:-setup}
case "$mode" in
  -h|--help) usage; exit ;;
  setup|preview|run) ;;
  *) usage >&2; exit 2 ;;
esac
(( $# <= 2 )) || die "Expected at most one quant name after the command."
quant=${2:-}
if [[ -n $quant ]]; then
  case "$quant" in
    UD-Q4_K_XL|UD-Q8_K_XL) ;;
    UD-Q4_K_M) echo "Experimental: Gufo does not list this Qwen4 layout. Model loading may fail." >&2 ;;
    *) die "Unknown or unsupported quant: $quant. See --help." ;;
  esac
elif [[ $mode != setup ]]; then
  die "Supply the quant name. See --help."
fi

if [[ $mode == setup ]]; then
  [[ $(uname -sm) == 'Linux x86_64' && $EUID != 0 ]] || die "Run as a regular user on x86-64 Linux."
  [[ -r /dev/kfd && -w /dev/kfd && -d /dev/dri ]] || die "Enable the AMD GPU driver and grant this user access to /dev/kfd and the DRI render device, then sign in again."
  if ! command -v hf >/dev/null; then
    command -v curl >/dev/null || die "Install curl and rerun setup."
    curl -fsSL --retry 3 https://hf.co/cli/install.sh | bash -s -- --exclude-skill
  fi
  hf download --help >/dev/null
  packages=()
  command -v podman >/dev/null || packages+=(podman)
  podman compose version >/dev/null 2>&1 || packages+=(podman-compose)
  command -v crun >/dev/null || packages+=(crun)
  if (( ${#packages[@]} )); then
    if command -v apt-get >/dev/null; then
      sudo apt-get update
      sudo apt-get install -y "${packages[@]}" uidmap
    elif command -v dnf >/dev/null; then
      sudo dnf install -y "${packages[@]}"
    else
      die "Install the missing packages (${packages[*]}) for your distribution, then rerun."
    fi
  fi
  if [[ -z $quant ]]; then
    echo "Downloads including image projector. Allow additional unified memory for inference."
    echo "  1) UD-Q4_K_XL   37.14 GB"
    echo "  2) UD-Q8_K_XL   63.19 GB"
    while true; do
      read -rp "Choose [1]: " choice </dev/tty || die "For unattended setup pass the quant name after bash -s -- setup."
      case "${choice:-1}" in
        1) quant=UD-Q4_K_XL; break ;;
        2) quant=UD-Q8_K_XL; break ;;
        *) echo "Enter 1 or 2." ;;
      esac
    done
  fi
fi

stem="$quant/Qwen4-35B-A3B-abliterated-$quant"
first="$stem-00001-of-00002.gguf"
second="$stem-00002-of-00002.gguf"
projector=mmproj-BF16.gguf
download=(hf download "$repo" "$first" "$second" "$projector" --revision "$revision" --local-dir "$model_dir")
if [[ $mode == preview ]]; then exec "${download[@]}" --dry-run; fi
podman compose version >/dev/null || die "Podman could not start a Compose provider. Check the error above."
if [[ $mode == setup ]]; then
  mkdir -p -- "$model_dir/.gufo"
fi
model_dir=$(realpath -- "$model_dir")
project="$model_dir/.gufo"
manifest="$project/compose.yaml"
if [[ $mode == setup ]]; then
  # Stage in the same directory so relative mounts work during preflight and
  # an interrupted download leaves any previous selection usable.
  pending=$(mktemp "$project/compose.XXXXXXXX.yaml")
  trap 'rm -f -- "$pending"' EXIT
  cat > "$pending" <<YAML
name: gufo-qwen4
services:
  gufo:
    image: "$image"
    runtime: crun
    network_mode: host
    userns_mode: "keep-id:uid=1000,gid=1000"
    group_add: [keep-groups]
    devices:
      - /dev/kfd:/dev/kfd
      - /dev/dri:/dev/dri
    volumes:
      - "../:/models:ro,z"
      - "extensions:/home/gufo/.local/share/gufo/extensions"
    command:
      - gufo
      - serve
      - llm
      - --model
      - "/models/$first"
      - --mmproj
      - "/models/$projector"
      - --speculative
      - mtp
      - --mtp-model
      - "/models/$first"
      - --context
      - "4096"
      - --sessions
      - "1"
      - --host
      - "127.0.0.1"
      - --port
      - "8080"
      - --served-model-name
      - qwen4
volumes:
  extensions:
    external: true
    name: gufo-extensions
YAML
  compose=(podman compose -p gufo-qwen4 -f "$pending")
  "${compose[@]}" config >/dev/null
  podman volume create --ignore gufo-extensions >/dev/null
  "${compose[@]}" pull
  inventory=$("${compose[@]}" run --rm --no-deps -T gufo gufo diagnose --section inventory)
  printf '%s\n' "$inventory"
  [[ $inventory == *gfx1151* ]] || die "Gufo could not detect the gfx1151 GPU. Check host driver and render-device access."
  "${download[@]}"
fi
for file in "$first" "$second" "$projector"; do
  [[ -s "$model_dir/$file" ]] || die "Missing or empty file: $model_dir/$file. Rerun setup."
done
if [[ $mode == run ]]; then
  [[ -f $manifest ]] && grep -Fqx "      - \"/models/$first\"" "$manifest" || die "Run setup for $quant to generate its Compose file."
  exec podman compose -p gufo-qwen4 -f "$manifest" up
fi
mv -f -- "$pending" "$manifest"
printf '\nManage the local server:\n  cd %q\n' "$project"
cat <<'HELP'
  podman compose up -d
  podman compose logs -f gufo

Stop the server from the same directory:
  podman compose down
HELP
cat <<'HELP'
After the model loads, test in another terminal:
  curl -fsS http://127.0.0.1:8080/v1/models
  curl -fsS http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{"model":"qwen4","messages":[{"role":"user","content":"Hello!"}],"max_tokens":128}'
HELP
