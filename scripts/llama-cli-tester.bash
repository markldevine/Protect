# warm up: You are a precise coding assistant. Confirm you are fully loaded and ready by replying with exactly: "System ready for benchmarking with Qwen3.6-35B-A3B or Ornith-1.0-35B. KV cache and context handling initialized."
#
./Vulkan/llama-cli -m /path/to/model.gguf -f long_context.txt \
  -c 262144 --cache-type-k q8_0 --cache-type-v q8_0 -fa -ngl 99 \
  $HOST_FLAG --port 8080 \
  -n 200 -p "Process the entire provided context. At the end, recall and quote the first sentence exactly."
