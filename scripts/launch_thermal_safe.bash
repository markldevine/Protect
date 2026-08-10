#!/usr/bin/bash
# launch_thermal_safe.bash
# Thermal-optimized launch for 35B MoE models on Strix Halo
# Prevents thermal emergency shutdowns by balancing performance vs heat

set -euo pipefail

# ====================== ROCm (optimized for gfx1151) ======================
export HSA_OVERRIDE_GFX_VERSION=11.5.1
export MIOPEN_FIND_MODE=2

# ====================== CONFIG ======================
BASE_DIR="$HOME/AI/LLMs/inference/llama.cpp"
SERVER_BIN="$BASE_DIR/ROCm/llama-server"

# Default values
MODEL=""
CTX_SIZE=65536  # 64K context - thermal safe
GPU_LAYERS=48   # Keep reasonable GPU offload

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
        --n-gpu-layers)
            GPU_LAYERS="$2"
            shift 2
            ;;
        --help|-h)
            echo "Usage: $0 --model <path> [--ctx-size 65536] [--n-gpu-layers 48]"
            echo "Defaults: ctx=64K (thermal safe), gpu-layers=48"
            echo "For max performance: --ctx-size 262144 --n-gpu-layers 99"
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            exit 1
            ;;
    esac
done

if [[ -z "$MODEL" ]]; then
    echo "Error: --model is required"
    exit 1
fi

# ====================== NETWORK ======================
if /usr/bin/ip address show dev wlp194s0 2>/dev/null | grep -q '    inet 192.168.1.57/24'; then
    HOST_FLAG="--host 0.0.0.0"
else
    HOST_FLAG="--host 127.0.0.1"
fi

# ====================== THERMAL SAFETY CHECK ======================
# Warn if ctx-size is too high for thermal safety
if [[ "$CTX_SIZE" -gt 131072 ]]; then
    echo "⚠️  WARNING: ctx-size $CTX_SIZE is high risk for thermal shutdown"
    echo "   Current VRAM usage: ~8-10GB for KV cache alone"
    echo "   Recommend: --ctx-size 65536 or 131072"
    read -p "Continue anyway? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# ====================== LAUNCH ======================
cd "$BASE_DIR" || exit 1

echo "🔥 Thermal-safe launch configuration:"
echo "   Model: $MODEL"
echo "   Context: $CTX_SIZE tokens"
echo "   GPU layers: $GPU_LAYERS"
echo "   Backend: ROCm (optimized for Strix Halo)"
echo "   KV cache: q8_0 (balanced precision)"
echo ""

declare -a CMD=(
    "$SERVER_BIN"
    --model "$MODEL"
    --ctx-size "$CTX_SIZE"
    --cache-type-k q8_0
    --cache-type-v q8_0
    --flash-attn on
    --n-gpu-layers "$GPU_LAYERS"
    --port 8080
    --no-mmap
    --reasoning on
    --reasoning-format auto
    --chat-template-kwargs '{"preserve_thinking": true}'
    $HOST_FLAG
)

# Auto-detect reasoning models
if echo "$MODEL" | grep -qiE "deepseek|ornith|qwen"; then
    echo "→ Reasoning model detected — adding --jinja"
    CMD+=("--jinja")
fi

echo "🚀 Launching..."
echo "   If fans max out and GPU hits 85°C+, system will emergency shutdown"
echo "   Monitor with: amdgpu_top"
echo ""

exec "${CMD[@]}"
