# Multi-stage build for GV-CoT Streamlit app on Render
FROM python:3.11-slim

# Set environment variables
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1

# Install system dependencies needed for torch-geometric and other C extensions
# torch-geometric requires compilation of native extensions
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    gcc \
    g++ \
    git \
    && rm -rf /var/lib/apt/lists/*

# Set working directory
WORKDIR /app

# Copy requirements first (for layer caching)
# If requirements.txt hasn't changed, this layer is cached even if app code changes
COPY requirements.txt .

# Install Python dependencies
# Use CPU-only wheels from PyTorch official index to keep image size down
RUN pip install --upgrade pip setuptools wheel && \
    pip install --no-cache-dir \
    --index-url https://download.pytorch.org/whl/cpu \
    -r requirements.txt

# Copy application code
COPY . .

# Create data directory for persistent disk mount
RUN mkdir -p /data

# Health check (curl inside container to verify Streamlit is responding)
HEALTHCHECK --interval=30s --timeout=10s --start-period=40s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8501/_stcore/health').read()" || exit 1

# Streamlit configuration (can be overridden by STREAMLIT_* env vars)
ENV STREAMLIT_SERVER_PORT=8501 \
    STREAMLIT_SERVER_ADDRESS=0.0.0.0 \
    STREAMLIT_SERVER_HEADLESS=true \
    STREAMLIT_SERVER_ENABLECORS=false \
    STREAMLIT_LOGGER_LEVEL=info

# Port 8501 is Streamlit's default; Render will inject $PORT and we'll respect it
EXPOSE 8501

# Run Streamlit on the port Render injects (defaults to 8501)
# $PORT env var is set by Render; we pass it to Streamlit
CMD exec streamlit run app.py \
    --server.port=$PORT \
    --server.address=0.0.0.0 \
    --server.headless=true \
    --server.enableCORS=false
