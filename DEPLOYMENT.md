# GV-CoT Deployment Guide for Render

This guide explains the deployment configuration for running the GV-CoT Streamlit app on Render with persistent data storage and automatic model downloads.

## Overview

The deployment setup consists of:

1. **Updated app.py** — Uses environment variables for paths, adds startup file verification
2. **requirements.txt** — CPU-only dependencies for faster deployment
3. **Dockerfile** — Multi-layer build with system packages for torch-geometric
4. **render.yaml** — Render Blueprint defining web service and persistent disk
5. **.dockerignore** — Excludes large data files from the Docker image

## Key Changes

### 1. Environment-Based Paths (app.py)

**Before:**
```python
BASE_DIR = Path(r"D:\gvcot")
```

**After:**
```python
BASE_DIR = Path(os.environ.get("DATA_DIR", "/data"))
```

**Why:** Allows the same image to run anywhere:
- Development: set `DATA_DIR=/path/to/local/data`
- Production: defaults to `/data` (persistent disk mount point on Render)

### 2. Automatic File Verification & Download (app.py)

A new `_ensure_required_files()` function runs before Streamlit renders. It:

1. **Checks** for required files: `gat_best.pt`, `cot_chains.json`, `musique_cot_chains.json`
2. **Creates** data directories if missing
3. **Downloads** missing files from HuggingFace Hub using `hf_hub_download()`
4. **Configures** the repo via `HF_REPO_ID` environment variable (default: `gvcot/models`)
5. **Shows** a spinner during download (good UX for large files)

**Example environment setup:**
```bash
HF_REPO_ID=your-username/gvcot-models
# (Public repo containing gat_best.pt, cot_chains.json, etc.)
```

**First deploy flow:**
1. Container starts
2. `_ensure_required_files()` runs
3. Downloads missing files (~230 MB total) to `/data`
4. Persistent disk caches them
5. App starts, all models ready
6. Subsequent deploys: files already cached, instant start

### 3. CPU-Only PyTorch (requirements.txt)

Render's standard instances have no GPU. We specify CPU-only wheels in two places:

**requirements.txt:**
```
torch==2.1.2
torchvision==0.16.2
torchaudio==2.1.2
```

**Dockerfile:**
```dockerfile
pip install --index-url https://download.pytorch.org/whl/cpu -r requirements.txt
```

**Why:** 
- CPU wheels are 3x smaller than GPU wheels
- Faster image builds and deploys
- GPU wheels would fail on CPU-only hardware anyway

### 4. Dockerfile Strategy

The Dockerfile uses:

- **Base image:** `python:3.11-slim` (faster builds than full Python)
- **System packages:** `build-essential`, `gcc`, `g++` (required for torch-geometric compilation)
- **Layer caching:** `requirements.txt` copied first, so dependency layer is cached across app code changes
- **Health check:** Pings `/_stcore/health` every 30s
- **Port handling:** Respects Render's `$PORT` env var via `--server.port=$PORT`

### 5. Docker Image Size Optimization

The **.dockerignore** excludes:
- `data/cot_chains.json`, `musique_cot_chains.json` (~180 MB)
- `models/gat_best.pt` (~50 MB)
- `__pycache__/`, `.git/`, venv folders
- Build artifacts

**Result:** Image is ~1.5 GB (not 2+ GB), enabling faster deploys and cheaper storage.

### 6. Render.yaml Blueprint

The `render.yaml` defines:

```yaml
services:
  - type: web
    name: gvcot-streamlit
    runtime: docker
    disk:
      name: gvcot-data
      mountPath: /data
      sizeGB: 2
```

**Persistent disk configuration:**
- **Size:** 2 GB (covers models + data + cache + headroom)
- **Mount path:** `/data` (matched by `DATA_DIR` env var in app.py)
- **Persistence:** Survives redeploys; files cache across app updates

**Environment variables (set in Render dashboard or via redeploy):**
- `DATA_DIR=/data` — Persistent disk mount path
- `HF_REPO_ID=gvcot/models` — HuggingFace repo with model/data files
- `PORT=8501` — Streamlit port (injected by Render)

## Deployment Steps

### Prerequisites

1. **HuggingFace Hub repo** with:
   - `gat_best.pt` (model weights, ~50 MB)
   - `cot_chains.json` (HotpotQA chains, ~145 MB)
   - `musique_cot_chains.json` (MuSiQue chains, ~38 MB)

   **To prepare:**
   ```bash
   # In your HF Hub repo (e.g., username/gvcot-models):
   huggingface-hub CLI or git-lfs to upload files
   # Make the repo public so `hf_hub_download` works without token
   ```

2. **Render account** (free tier works for testing)

3. **GitHub repo** with this code and all deployment files

### Step 1: Upload Model/Data to HuggingFace Hub

```bash
# Create a repo on huggingface.co
# git clone it locally
cd your-hf-repo

# Copy model and data files
cp /path/to/gat_best.pt .
cp /path/to/cot_chains.json .
cp /path/to/musique_cot_chains.json .

# Commit and push
git add .
git commit -m "Add models and data"
git push

# Note the repo ID (e.g., username/gvcot-models)
```

### Step 2: Push Code to GitHub

Ensure your repo contains:
- `Dockerfile`
- `requirements.txt`
- `.dockerignore`
- `render.yaml`
- `app.py` (with updated `BASE_DIR`)
- All source code (models/, data/, static/, etc.)
- `graph_template.html`

```bash
git add Dockerfile requirements.txt .dockerignore render.yaml
git commit -m "Add Render deployment config"
git push
```

### Step 3: Deploy on Render

1. Go to **https://dashboard.render.com**
2. Click **+ New → Web Service**
3. Select **Deploy an existing repo → your GitHub repo**
4. Render auto-detects `render.yaml`; follow the prompts
5. In the **Environment** section, set:
   - `HF_REPO_ID` = `username/gvcot-models` (or your repo)
   - `DATA_DIR` = `/data` (default, usually pre-filled)
6. Click **Create Web Service**

**First deploy takes ~10-15 min:**
- Builds Docker image (~6 min)
- Starts container
- Downloads models/data from HF (~4 min)
- Streamlit starts

**Subsequent deploys take ~2-3 min** (image layer cache + persistent disk).

### Step 4: Monitor Deployment

- Check **Logs** tab for download progress and startup issues
- Once live, visit the URL to test
- First inference run may take 20-30s (model lazy-loads)

## Environment Variables

Set these in the Render dashboard or via redeploy:

| Variable | Default | Purpose |
|----------|---------|---------|
| `DATA_DIR` | `/data` | Mount path for persistent disk |
| `HF_REPO_ID` | `gvcot/models` | HuggingFace repo with model/data |
| `PORT` | `8501` | Streamlit port (injected by Render) |
| `STREAMLIT_SERVER_HEADLESS` | `true` | Disable browser auto-open |
| `STREAMLIT_SERVER_ENABLECORS` | `false` | Disable CORS for security |

**Optional: Private HF Repos**

If your HF repo is private, set a secret:
1. In Render dashboard → **Environment** → **Add Secret**
2. Name: `HUGGING_FACE_HUB_TOKEN`
3. Value: Your HF Hub API token (from https://huggingface.co/settings/tokens)

The `_ensure_required_files()` function will use this token automatically.

## Troubleshooting

### "FileNotFoundError: gat_best.pt not found"

The file is in `BASE_DIR / "models" / gat_best.pt`, but `BASE_DIR` is `/data` on Render.

**Solution:**
- Ensure `HF_REPO_ID` points to a public HuggingFace repo with `gat_best.pt`
- Or manually upload files to the persistent disk via Render CLI:
  ```bash
  render upload-dir --path=/path/to/models gvcot-data:/data/models
  ```

### "Failed to download from HF Hub"

**Possible causes:**
- Repo is private and `HUGGING_FACE_HUB_TOKEN` not set
- HF repo doesn't contain the file
- Network timeout (very rare on Render)

**Solution:**
- Check HF repo exists and is public
- If private, set `HUGGING_FACE_HUB_TOKEN` secret
- Try redeploy (may recover from transient error)

### "Permission denied: /data"

The persistent disk mount failed.

**Solution:**
- Restart the service (button in Render dashboard)
- Ensure `disk.mountPath: /data` matches `DATA_DIR=/data`

### App starts but takes 60+ seconds

**First run:** Model loads (SBERT + GAT) takes 20-30s. This is normal.

**Subsequent runs:** Should be instant (cached via `@st.cache_resource`).

**If consistently slow:**
- Check Render instance has enough RAM (standard = 512 MB; should be OK for this app)
- Monitor CPU in Render dashboard; if maxed out, upgrade plan

### Docker image build fails

**Common issue:** Missing system packages for torch-geometric

**Solution:**
- Ensure Dockerfile includes:
  ```dockerfile
  RUN apt-get install -y --no-install-recommends \
      build-essential gcc g++ git
  ```
- Check `.dockerignore` doesn't exclude critical source files

### Large image size (>2 GB)

**Likely cause:** data/ or models/ files included in image

**Solution:**
- Verify `.dockerignore` excludes:
  ```
  data/cot_chains.json
  data/musique_cot_chains.json
  models/gat_best.pt
  ```

## Local Testing

Before deploying, test locally with Docker:

```bash
# Build image locally
docker build -t gvcot-test .

# Run with mounted /data directory
docker run -e DATA_DIR=/data -e HF_REPO_ID=gvcot/models \
  -p 8501:8501 \
  -v /path/to/local/data:/data \
  gvcot-test

# Visit http://localhost:8501
```

## Cost Optimization

- **Standard instance:** ~$7/month on Render free tier trial
- **Persistent disk (2GB):** ~$2/month
- **Total:** ~$9/month (significantly cheaper than Lambda or Cloud Run with GPU)

To reduce costs:
- Keep app idle (Render stops services not in use)
- Reduce persistent disk size if needed (1 GB minimum; currently ~280 MB used)
- Use cheaper storage for model cache (S3, GCS, etc. — requires code changes)

## Next Steps

1. Upload models/data to HuggingFace Hub
2. Push code + deployment files to GitHub
3. Deploy on Render
4. Share the public URL with collaborators
5. Monitor logs and usage

For questions or issues, check:
- Render docs: https://docs.render.com
- Streamlit docs: https://docs.streamlit.io
- HuggingFace docs: https://huggingface.co/docs
