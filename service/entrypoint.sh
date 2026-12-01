#!/bin/sh
# Starts the whisper.cpp server and the Chatterdeck watcher. On stop, both get
# SIGTERM, so the watcher can put the microphone back the way it was.
MODEL="${WHISPER_MODEL:-base.en}"
THREADS="${WHISPER_THREADS:-4}"

# Optional models (small.en) are downloaded by the installer into a folder
# that is mounted at /extra-models.
MODEL_FILE="/extra-models/ggml-${MODEL}.bin"
[ -f "$MODEL_FILE" ] || MODEL_FILE="/models/ggml-${MODEL}.bin"
if [ ! -f "$MODEL_FILE" ]; then
    echo "Model ${MODEL} not found; using base.en"
    MODEL_FILE="/models/ggml-base.en.bin"
fi

nice -n 5 whisper-server -m "$MODEL_FILE" -l en -t "$THREADS" \
    --host 127.0.0.1 --port 8178 --no-gpu &
SERVER=$!
python3 /app/chatterdeckd.py &
WATCHER=$!

trap 'kill -TERM $WATCHER $SERVER 2>/dev/null; wait $WATCHER' INT TERM
wait $WATCHER
kill $SERVER 2>/dev/null
