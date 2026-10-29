"""Converts the Opus-MT Chinese/English models to CTranslate2 int8 for earshot-engine, with HF tokenizer
files made from their SentencePiece models (ct2rs reads tokenizer.json; the sentencepiece feature can't be
used next to sherpa-onnx's static library).

Developer tool, not shipped: run once with a Python that has ctranslate2, transformers, sentencepiece and
torch (CPU is fine):  python3 scripts/convert-mt-models.py [models-dir]
Writes <models-dir>/opus-mt-en-zh-ct2 and opus-mt-zh-en-ct2, each with model.bin, source-tokenizer.json,
target-tokenizer.json and the licence note. Licences: en-zh Apache-2.0, zh-en CC-BY-4.0 (attribution)."""

import os
import shutil
import subprocess
import sys

import sentencepiece.sentencepiece_model_pb2 as sentencepiece_model_pb2
from tokenizers import SentencePieceUnigramTokenizer

# tokenizers' from_spm imports a top-level `sentencepiece_model_pb2`; the sentencepiece package ships it.
sys.modules["sentencepiece_model_pb2"] = sentencepiece_model_pb2

MODELS = [("Helsinki-NLP/opus-mt-en-zh", "opus-mt-en-zh-ct2"), ("Helsinki-NLP/opus-mt-zh-en", "opus-mt-zh-en-ct2")]


def default_models_dir():
    env = os.environ.get("EARSHOT_MODEL_DIR")
    if env:
        return env
    if sys.platform == "win32":
        return os.path.join(os.environ["LOCALAPPDATA"], "Earshot", "models")
    return os.path.expanduser("~/Library/Caches/earshot-windows/models")


def convert(repo, name, models_dir):
    out = os.path.join(models_dir, name)
    if os.path.isfile(os.path.join(out, "target-tokenizer.json")):
        print(f"already at {out}")
        return
    tmp = out + ".tmp"
    shutil.rmtree(tmp, ignore_errors=True)
    subprocess.run(
        [sys.executable, "-m", "ctranslate2.converters.transformers", "--model", repo, "--output_dir", tmp,
         "--quantization", "int8", "--copy_files", "source.spm", "target.spm"],
        check=True,
    )
    for spm, json in [("source.spm", "source-tokenizer.json"), ("target.spm", "target-tokenizer.json")]:
        SentencePieceUnigramTokenizer.from_spm(os.path.join(tmp, spm)).save(os.path.join(tmp, json))
        os.remove(os.path.join(tmp, spm))
    os.replace(tmp, out)
    print(f"converted {repo} -> {out}")


if __name__ == "__main__":
    models_dir = sys.argv[1] if len(sys.argv) > 1 else default_models_dir()
    os.makedirs(models_dir, exist_ok=True)
    for repo, name in MODELS:
        convert(repo, name, models_dir)
