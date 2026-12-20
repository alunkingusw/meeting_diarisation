ARG API_BASE_IMAGE=meeting-api-torch:cpu
FROM ${API_BASE_IMAGE}

ARG HUGGING_FACE_TOKEN
ENV HUGGING_FACE_TOKEN=${HUGGING_FACE_TOKEN}
ARG PRELOAD_AUDIO_MODELS=true

#set model locations for cache (we set them offline later)
ENV XDG_CACHE_HOME=/models
ENV TRANSFORMERS_CACHE=/models/hf
ENV PYANNOTE_CACHE=/models/pyannote

# git is needed to clone group repos for GitHub ingestion (backend/project_rag)
RUN apt-get update && apt-get install -y --no-install-recommends git && rm -rf /var/lib/apt/lists/*

# Copy requirements and install
COPY requirements.txt torch-requirements.txt ./
RUN pip install --upgrade pip
RUN pip install -r requirements.txt

# Pre-download audio models unless the build is for an integrations-only test.
RUN if [ "$PRELOAD_AUDIO_MODELS" = "true" ]; then \
    python3 -c "import whisper; whisper.load_model('base')" && \
    python3 -c "from pyannote.audio import Pipeline; Pipeline.from_pretrained('pyannote/speaker-diarization')" && \
    python3 -c "from pyannote.audio import Model; Model.from_pretrained('pyannote/embedding', use_auth_token=['HUGGING_FACE_TOKEN'])"; \
    fi

#set models to run offline, to ensure data security
#ENV TRANSFORMERS_OFFLINE=1
#ENV HF_DATASETS_OFFLINE=1
ENV WANDB_MODE=offline


# Set work directory
WORKDIR /backend

# Copy backend code
COPY backend/ ./backend/
COPY alembic alembic
COPY alembic.ini .

# Expose port
EXPOSE 8000

# Run the FastAPI backend
CMD ["uvicorn", "backend.main:backend", "--host", "0.0.0.0", "--port", "8000"]
