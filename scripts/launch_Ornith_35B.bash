#
#	hermes config set model.provider custom
#	hermes config set model.base_url http://127.0.0.1:8000/v1
#	hermes config set model.default ornith-1.0-35b-Q8_0.gguf

llama-server \
  -m ./ornith-1.0-35b-Q8_0.gguf \
  --port 8000 \
  -c 65536 \
  --no-mmap \
  --flash-attn \
  --cache-type-k q8_0 \
  --cache-type-v q8_0
