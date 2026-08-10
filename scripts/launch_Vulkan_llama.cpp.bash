#!/usr/bin/bash
# launch_Vulkan_llama.cpp.bash
# Usage example: ./launch_Vulkan_llama.cpp.bash --model ~/AI/LLMs/models/Qwen3.6-35B-A3B-Q8_0.gguf --ctx-size 131072

set -euo pipefail

# ====================== VULKAN TUNING FOR STRIX HALO (gfx1151) ======================
# Force Mesa RADV
export AMD_VULKAN_ICD=RADV

# Explicitly point to the correct ICD
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/radeon_icd.x86_64.json

echo "Vulkan env vars set:"
echo "AMD_VULKAN_ICD=$AMD_VULKAN_ICD"
echo "VK_ICD_FILENAMES=$VK_ICD_FILENAMES"

# ====================== CONFIG ======================
BASE_DIR="$HOME/AI/LLMs/inference/llama.cpp"
SERVER_BIN="$BASE_DIR/Vulkan/llama-server"

CUSTOM_SWITCHES="--cache-type-k q8_0 --cache-type-v q8_0 --flash-attn on --n-gpu-layers 99 --port 8080 --no-mmap --reasoning on --reasoning-format auto"

# Default values
MODEL=""
CTX_SIZE=65536   # sensible fallback

# ====================== ARGUMENT PARSING ======================
while [[ $# -gt 0 ]]; do
    case "$1" in
        --model)
            MODEL="$2"
            shift 2
            ;;
        --ctx-size)
            CTX_SIZE="$2"
            shift 2
            ;;
        --help|-h)
            echo "Usage: $0 --model <path/to/model.gguf> --ctx-size <number>"
            echo "Optional: Add any extra llama-server flags after these."
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            echo "Usage: $0 --model <path/to/model.gguf> --ctx-size <number>"
            exit 1
            ;;
    esac
done

if [[ -z "$MODEL" ]]; then
    echo "Error: --model is required"
    exit 1
fi

# ====================== CONDITIONAL HOST FOR HOME NETWORK ======================
if /usr/bin/ip address show dev wlp194s0 2>/dev/null | grep -q '    inet 192.168.1.57/24 brd 192.168.1.255'; then
    HOST_FLAG="--host 0.0.0.0"
    echo "Home network detected — listening on all interfaces (0.0.0.0:8080)"
    echo "→ Accessible from laptop (localhost), desktop Hermes, and other home devices."
else
    HOST_FLAG="--host 127.0.0.1"
    echo "Not on home network — binding to localhost only (127.0.0.1:8080)"
fi

# ====================== LAUNCH ======================
cd "$BASE_DIR" || exit 1

#case "$MODEL" in
#	/home/mdevine/AI/LLMs/models/Qwen3.6-35B-A3B-Q8_0.gguf)
#		echo Found $MODEL
#        ;;
#	/home/mdevine/AI/LLMs/models/ornith-1.0-35b-Q8_0.gguf)
#		echo Found $MODEL
#        ;;
#	/home/mdevine/AI/LLMs/models/Qwen-AgentWorld-35B-A3B-Q8_0.gguf)
#		echo Found $MODEL
#        ;;
#	/home/mdevine/AI/LLMs/models/Q5_K_M/Qwen3-Next-80B-A3B-Instruct-Q5_K_M-00002-of-00002.gguf)
#		echo Found $MODEL
#        ;;
#	/home/mdevine/AI/LLMs/models/Q5_K_M/Qwen3-Next-80B-A3B-Instruct-Q5_K_M-00001-of-00002.gguf)
#		echo Found $MODEL
#        ;;
#esac
#exit 0

echo "Launching Vulkan build with model: $MODEL"
echo "Context size: $CTX_SIZE"
echo "Host: $HOST_FLAG"

declare -a CMD=(
    "$SERVER_BIN"
    --model "$MODEL"
    --ctx-size "$CTX_SIZE"
    --cache-type-k q8_0
    --cache-type-v q8_0
    --flash-attn on
    --n-gpu-layers 48
    --port 8080
    --no-mmap
    --reasoning on
    --reasoning-format deepseek
    --chat-template-kwargs '{"preserve_thinking": true}'
    $HOST_FLAG
)

# ====================== MODEL-SPECIFIC TUNING ======================
# Auto-detect DeepSeek models and push --jinja
if echo "$MODEL" | grep -qiE "deepseek|ornith|qwen"; then
    echo "Reasoning model detected — adding --jinja flag"
    CMD+=("--jinja")
fi

#%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
exec "${CMD[@]}"
#%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
