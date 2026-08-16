#!/usr/bin/env raku

use LLM::Functions;
use JSON::Fast;

# -------------------------------------------------------
# 1. Dynamically discover the model currently served
# -------------------------------------------------------
sub get-local-model(Str $base-url = 'http://127.0.0.1:8080/v1') {
    my $proc = run 'curl', '-s', '--max-time', '5',
                   "$base-url/models", :out, :err;

    unless $proc.exitcode == 0 {
        die "Failed to query $base-url/models\n" ~
            $proc.err.slurp(:close);
    }

    my $json = from-json($proc.out.slurp(:close));

    # OpenAI-compatible response shape: { "data": [ { "id": "...", ... }, ... ] }
    my @models = $json<data> // [];
    die "No models found at $base-url/models" unless @models;

    # Prefer the first model (most local servers expose only one active model)
    return @models[0]<id>;
}

my $model-id = get-local-model();
say "Detected local model: $model-id\n";

# -------------------------------------------------------
# 2. Custom configuration for your local OpenAI-compatible server
# -------------------------------------------------------
my $local-conf = llm-configuration(
    'ChatGPT',
    name        => 'local-openai',
    module      => 'WWW::OpenAI',
    model       => $model-id,               # ← dynamically obtained
    base-url    => 'http://127.0.0.1:8080/v1',
    api-key     => 'sk-no-key-required',
    max-tokens  => 1024,
    temperature => 0.3,
);

# -------------------------------------------------------
# 3. Prompt that asks for Unsloth models with given traits
# -------------------------------------------------------
my $prompt = q:to/END/;
You are an expert on Hugging Face models.

Search your knowledge for models published by the organization **unsloth**.

Recommend 5–8 models that best match these characteristics:
- Parameter count roughly in the 7B–14B range (or the closest available)
- Quantized variants preferred (Q4_K_M, Q5_K_M, Q8_0, GGUF, AWQ, GPTQ, etc.)
- Suitable for local inference (llama.cpp, Ollama, vLLM, etc.)

For each recommendation give:
1. Full model id (author/name)
2. Approximate parameter count
3. Available quantizations / formats
4. One-sentence reason why it is a good fit

Reply in a clean Markdown list. Do not invent models that do not exist.
END

# -------------------------------------------------------
# 4. Call the local LLM
# -------------------------------------------------------
say "Querying local LLM at http://127.0.0.1:8080 …\n";

my $answer = llm-synthesize($prompt, e => $local-conf);

say $answer;
