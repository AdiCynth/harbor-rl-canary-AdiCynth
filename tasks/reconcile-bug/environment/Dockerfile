FROM python:3.12-slim

# tmux is required by the terminus-2 agent harness (not by the task itself);
# pre-installing it avoids Harbor's flaky build-tmux-from-source fallback.
RUN apt-get update \
    && apt-get install -y --no-install-recommends tmux \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY reconcile.py /app/reconcile.py
