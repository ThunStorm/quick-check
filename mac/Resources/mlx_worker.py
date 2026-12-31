"""Optional offline MLX LM worker. One model instance for both editing passes."""
import json
import os
import sys
from pathlib import Path

os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1")
from mlx_lm import load, generate

directory = Path(sys.argv[1])
if not directory.is_dir() or not (directory / "config.json").is_file():
    raise SystemExit(1)
model, tokenizer = load(str(directory.resolve()), tokenizer_config={"trust_remote_code": False})
for line in sys.stdin:
    payload = json.loads(line)
    messages = [{"role": role, "content": payload[role]} for role in ("system", "user")]
    prompt = tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True, enable_thinking=False)
    answer = generate(model, tokenizer, prompt=prompt, max_tokens=2048, verbose=False)
    print(json.dumps({"answer": answer}), flush=True)
