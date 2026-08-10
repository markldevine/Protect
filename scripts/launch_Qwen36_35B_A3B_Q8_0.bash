
llama-server \
  -m ~/AI/LLMs/models/Qwen3.6-35B-A3B-Q8_0.gguf \
  --host 192.168.1.57 \
  --port 8000 \
  -c 65536 \
  --no-mmap \
  --flash-attn \
  --cache-type-k q8_0 \
  --cache-type-v q8_0
