#!/bin/sh
# Downloads the bundled streaming recognizer (sherpa-onnx's small bilingual zh/en Zipformer, Apache-2.0) into
# the models folder (EARSHOT_MODEL_DIR, or the user's cache), keeping only the files the app loads.
set -eu
MODEL=sherpa-onnx-streaming-zipformer-small-bilingual-zh-en-2023-02-16
DIR="${EARSHOT_MODEL_DIR:-$HOME/Library/Caches/earshot-windows/models}"
if [ -f "$DIR/$MODEL/tokens.txt" ]; then echo "already at $DIR/$MODEL"; exit 0; fi
mkdir -p "$DIR"
cd "$DIR"
curl -sSL -o "$MODEL.tar.bz2" "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/$MODEL.tar.bz2"
tar xjf "$MODEL.tar.bz2" && rm "$MODEL.tar.bz2"
# The fp32 encoder and joiner, the int8 decoder, chunk-size variants and test audio aren't used.
cd "$MODEL"
rm -rf 64 96 test_wavs bpe.model "encoder-epoch-99-avg-1.onnx" "joiner-epoch-99-avg-1.onnx" "decoder-epoch-99-avg-1.int8.onnx"
echo "model at $DIR/$MODEL"; du -sh .
