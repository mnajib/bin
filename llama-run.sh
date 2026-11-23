#!/usr/bin/env bash
# llama-run.sh — launch a local LLM via llama-server (Vulkan backend)
#
# v2.0 — adds --help, --list, model menu, per-model sampling presets
#
# Quick start:
#   llama-run.sh              # interactive menu
#   llama-run.sh -m qwen3     # launch Qwen3 14B directly
#   llama-run.sh --help       # full usage

#
# TEST
#
# ~/bin/llama-run.sh -m qwen3 -n 6144 -- --parallel 1 \
#   --chat-template-kwargs '{"enable_thinking": false}'
#

set -euo pipefail

VERSION="2.0"
DEFAULT_MODEL="dolphin"

# ── Model catalogue ─────────────────────────────────────────────────────
MODEL_ORDER=(dolphin qwen3 qwen3-abl gpt-oss)

declare -A MODEL_ID=(
  [dolphin]="bartowski/dolphin-2.9-llama3-8b-GGUF:Q4_K_M"
  [qwen3]="bartowski/Qwen_Qwen3-14B-GGUF:Q4_K_M"
  [qwen3-abl]="richardyoung/Qwen3-14B-abliterated-GGUF:Q4_K_M"
  [gpt-oss]="ggml-org/gpt-oss-20b-GGUF:MXFP4"
)

declare -A MODEL_DESC=(
  [dolphin]="Dolphin 2.9 Llama3 8B — uncensored, fastest (~50 tok/s)"
  [qwen3]="Qwen3 14B — general quality, strong reasoning (~15-20 tok/s)"
  [qwen3-abl]="Qwen3 14B Abliterated — uncensored + quality (~15-20 tok/s)"
  [gpt-oss]="gpt-oss-20b (MoE) — fast + strong (~87 tok/s on RX 9060 XT)"
)

declare -A MODEL_TEMP=(  [dolphin]=0.7 [qwen3]=0.6 [qwen3-abl]=0.6 [gpt-oss]=1.0 )
declare -A MODEL_REPEAT=([dolphin]=1.1 [qwen3]=1.0 [qwen3-abl]=1.0 [gpt-oss]=1.0 )
declare -A MODEL_TOP_K=( [dolphin]=""  [qwen3]=40  [qwen3-abl]=40  [gpt-oss]="" )
declare -A MODEL_TOP_P=( [dolphin]=""  [qwen3]=""  [qwen3-abl]=""  [gpt-oss]=0.95 )
declare -A MODEL_MIN_P=( [dolphin]=""  [qwen3]=0.01 [qwen3-abl]=0.01 [gpt-oss]=0.01 )
declare -A MODEL_STOP=(
  [dolphin]="<|im_end|>,<|eot_id|>"
  [qwen3]="<|im_end|>"
  [qwen3-abl]="<|im_end|>"
  [gpt-oss]="<|return|>,<|end|>"
)

# ── Runtime defaults (overridable via env or flags) ─────────────────────
CTX="${DOLPHIN_CTX:-8192}"
PORT="${DOLPHIN_PORT:-8099}"
MAX_TOKENS="${DOLPHIN_MAX_TOKENS:-2048}"
MODEL_KEY=""
EXTRA=()

# ── Functions ───────────────────────────────────────────────────────────
usage() {
cat <<EOF
llama-run.sh v${VERSION} — launch a local LLM via llama-server (Vulkan backend)

USAGE
  llama-run.sh [OPTIONS] [-- EXTRA_ARGS...]

OPTIONS
  -h, --help              Show this help and exit
  -V, --version           Show version and exit
  -l, --list              List available models and exit
  -m, --model NAME        Select model by short name (skips menu)
  -c, --ctx N             Context window in tokens (default: 8192)
  -p, --port N            Server port (default: 8099)
  -n, --max-tokens N      Max tokens per response (default: 2048)
  --                      Forward everything after this to llama-server

ENVIRONMENT
  DOLPHIN_CTX             Default context (overridden by -c)
  DOLPHIN_PORT            Default port (overridden by -p)
  DOLPHIN_MAX_TOKENS      Default max tokens (overridden by -n)

MODELS
  Run 'llama-run.sh --list' to see the full catalogue with recommended
  sampling. Short names: ${MODEL_ORDER[*]}

EXAMPLES
  llama-run.sh                       # interactive menu
  llama-run.sh -m qwen3              # launch Qwen3 14B directly
  llama-run.sh -m gpt-oss -c 16384   # gpt-oss-20b with 16K context
  llama-run.sh -p 8100               # launch on port 8100
  llama-run.sh -- --verbose          # pass --verbose to llama-server

NOTES
  The server exposes an OpenAI-compatible API and a built-in chat UI at
  http://127.0.0.1:<PORT>. Stop with Ctrl+C.
EOF
}

list_models() {
  printf 'Available models (short name -> repo):\n\n'
  for key in "${MODEL_ORDER[@]}"; do
    printf '  %s\n' "$key"
    printf '    %s\n' "${MODEL_DESC[$key]}"
    printf '    repo:     %s\n' "${MODEL_ID[$key]}"
    printf '    sampling: temp=%s repeat=%s' \
      "${MODEL_TEMP[$key]}" "${MODEL_REPEAT[$key]}"
    if [[ -n "${MODEL_TOP_K[$key]}" ]]; then printf ' top_k=%s' "${MODEL_TOP_K[$key]}"; fi
    if [[ -n "${MODEL_TOP_P[$key]}" ]]; then printf ' top_p=%s' "${MODEL_TOP_P[$key]}"; fi
    if [[ -n "${MODEL_MIN_P[$key]}" ]]; then printf ' min_p=%s' "${MODEL_MIN_P[$key]}"; fi
    printf '\n'
    printf '    stops:    %s\n\n' "${MODEL_STOP[$key]}"
  done
}

choose_model() {
  local -a keys=()
  local i=1 key choice
  printf '\nAvailable models:\n\n' >&2
  for key in "${MODEL_ORDER[@]}"; do
    printf '  %d) %-12s %s\n' "$i" "$key" "${MODEL_DESC[$key]}" >&2
    printf '     %s\n\n' "${MODEL_ID[$key]}" >&2
    keys+=("$key")
    i=$(( i + 1 ))
  done

  while true; do
    if ! read -r -p "Select model [1-${#keys[@]}, Enter for ${DEFAULT_MODEL}]: " choice; then
      echo >&2
      echo "Aborted." >&2
      exit 1
    fi
    if [[ -z "$choice" ]]; then
      printf '%s\n' "$DEFAULT_MODEL"
      return
    fi
    if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#keys[@]} )); then
      printf '%s\n' "${keys[$(( choice - 1 ))]}"
      return
    fi
    echo "Invalid selection. Enter a number 1-${#keys[@]}." >&2
  done
}

# ── Argument parsing ────────────────────────────────────────────────────
while (( $# > 0 )); do
  case "$1" in
    -h|--help)     usage; exit 0 ;;
    -V|--version)  printf 'llama-run.sh %s\n' "$VERSION"; exit 0 ;;
    -l|--list)     list_models; exit 0 ;;
    -m|--model)
      [[ $# -ge 2 ]] || { echo "Error: $1 requires a value." >&2; exit 2; }
      MODEL_KEY="$2"; shift 2 ;;
    -c|--ctx)
      [[ $# -ge 2 ]] || { echo "Error: $1 requires a value." >&2; exit 2; }
      CTX="$2"; shift 2 ;;
    -p|--port)
      [[ $# -ge 2 ]] || { echo "Error: $1 requires a value." >&2; exit 2; }
      PORT="$2"; shift 2 ;;
    -n|--max-tokens)
      [[ $# -ge 2 ]] || { echo "Error: $1 requires a value." >&2; exit 2; }
      MAX_TOKENS="$2"; shift 2 ;;
    --) shift; EXTRA+=("$@"); break ;;
    -*) echo "Unknown option: $1" >&2; echo >&2; usage >&2; exit 2 ;;
    *)  EXTRA+=("$1"); shift ;;
  esac
done

# ── Model selection ─────────────────────────────────────────────────────
if [[ -z "$MODEL_KEY" ]]; then
  if [[ -t 0 ]]; then
    MODEL_KEY="$(choose_model)"
  else
    MODEL_KEY="$DEFAULT_MODEL"
  fi
fi

if [[ -z "${MODEL_ID[$MODEL_KEY]:-}" ]]; then
  echo "Error: unknown model '$MODEL_KEY'." >&2
  echo "Run 'llama-run.sh --list' to see available models." >&2
  exit 2
fi

# ── Port check ──────────────────────────────────────────────────────────
if ss -ltn "sport = :${PORT}" 2>/dev/null | grep -q ":${PORT}"; then
  echo "Error: port ${PORT} is already in use." >&2
  echo "Stop the existing server or pass -p <other-port>." >&2
  exit 1
fi

# ── Announce ────────────────────────────────────────────────────────────
printf '\nLaunching llama-server\n'
printf '  Model:      %s\n' "$MODEL_KEY"
printf '  Repo:       %s\n' "${MODEL_ID[$MODEL_KEY]}"
printf '  URL:        http://127.0.0.1:%s\n' "$PORT"
printf '  Context:    %s tokens\n' "$CTX"
printf '  Max output: %s tokens\n' "$MAX_TOKENS"
printf '  Sampling:   temp=%s repeat=%s' \
  "${MODEL_TEMP[$MODEL_KEY]}" "${MODEL_REPEAT[$MODEL_KEY]}"
if [[ -n "${MODEL_TOP_K[$MODEL_KEY]}" ]]; then printf ' top_k=%s' "${MODEL_TOP_K[$MODEL_KEY]}"; fi
if [[ -n "${MODEL_TOP_P[$MODEL_KEY]}" ]]; then printf ' top_p=%s' "${MODEL_TOP_P[$MODEL_KEY]}"; fi
if [[ -n "${MODEL_MIN_P[$MODEL_KEY]}" ]]; then printf ' min_p=%s' "${MODEL_MIN_P[$MODEL_KEY]}"; fi
printf '\n'
printf '  Stops:      %s\n' "${MODEL_STOP[$MODEL_KEY]}"
if (( ${#EXTRA[@]} > 0 )); then
  printf '  Extra:      '
  printf '%q ' "${EXTRA[@]}"
  printf '\n'
fi
printf '\nStop with Ctrl+C\n\n'

# ── Build and run ───────────────────────────────────────────────────────
run_args=(
  llama-server
  -hf "${MODEL_ID[$MODEL_KEY]}"
  --ctx-size "${CTX}"
  --port "${PORT}"
  --jinja
  --reverse-prompt "${MODEL_STOP[$MODEL_KEY]}"
  --temp "${MODEL_TEMP[$MODEL_KEY]}"
  --repeat-penalty "${MODEL_REPEAT[$MODEL_KEY]}"
  -n "${MAX_TOKENS}"
)
if [[ -n "${MODEL_TOP_K[$MODEL_KEY]}" ]]; then run_args+=(--top-k "${MODEL_TOP_K[$MODEL_KEY]}"); fi
if [[ -n "${MODEL_TOP_P[$MODEL_KEY]}" ]]; then run_args+=(--top-p "${MODEL_TOP_P[$MODEL_KEY]}"); fi
if [[ -n "${MODEL_MIN_P[$MODEL_KEY]}" ]]; then run_args+=(--min-p "${MODEL_MIN_P[$MODEL_KEY]}"); fi
if (( ${#EXTRA[@]} > 0 )); then run_args+=("${EXTRA[@]}"); fi

quoted=""
for a in "${run_args[@]}"; do
  quoted+="$(printf '%q ' "$a")"
done

exec nix-shell -p llama-cpp-vulkan --run "$quoted"
