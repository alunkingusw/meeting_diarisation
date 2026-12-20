# Group Meeting Transcription Platform

This application is developed as part of my research into improved supervision of gruop projects. You can read more about my research by following my ResearchGate profile (link at bottom of page).

This full stack application is developed to help manage groups who are working together on a project. Currently the application allows you to manage:
- multiple groups
- members within the groups
- group meetings with attendance (including guests)
- upload associated audio of meetings
- upload transcriptions from meetings *or* transcribe them from the uploaded audio using diarisation tools

The aim is that the generation of transcription files will improve as the AI learns the voices of the group members. Data storage is kept local so that the data remains private.

The next stage of the application development will be to add interaction with an LLM to:
- query the generated transcripts
- summarise the meetings for a supervisor

Additionally, the application aims to allow a group to reference a repository which will gather development statistics to complement the meeting transcription data.

---

## Tech Stack

- **Backend:** FastAPI, SQLAlchemy, Alembic
- **Database:** PostgreSQL + pgAdmin
- **Frontend:** Next.js (React + TypeScript)
- **Containerisation:** Docker + Docker Compose
- **Environment Management:** `python-dotenv`

For the current LangGraph and RAG implementation, see the
[implementation guide](docs/langchain-langgraph-storage-retrieval.md). The implemented three-specialist
query architecture and remaining Phase 6 evaluation/rollout work are tracked in the
[NLP agent roadmap](docs/roadmap.md).

---

## Getting Started

### 1. Clone the repository

```bash
git clone https://github.com/yourusername/group-meeting-transcripts.git
cd group-meeting-transcripts
```

### 2. Create a .env.docker file in ./
```
# .env
POSTGRES_USER=your_user
POSTGRES_PASSWORD=your_password
POSTGRES_DB=diarisation_db
POSTGRES_PORT=5432
POSTGRES_HOST=db

PGADMIN_DEFAULT_EMAIL=admin@example.com
PGADMIN_DEFAULT_PASSWORD=admin

HUGGING_FACE_TOKEN = see step 3
```

### 3. Generate your HuggingFace token
Accept the terms and conditions on these models
https://huggingface.co/pyannote/segmentation
https://huggingface.co/pyannote/speaker-diarization
https://huggingface.co/pyannote/embedding


### 4. Start the project with Docker Compose
```bash
docker compose -f deploy/docker-compose.yml up --build
```

This will:

✔️ Build the FastAPI backend (api)

✔️ Run PostgreSQL (db)

✔️ Run pgAdmin (pgadmin)

✔️ Run frontend (frontend) if enabled

✔️ Automatically apply Alembic migrations on startup

### Create the first administrator

Set `INITIAL_ADMIN_USERNAME` and `INITIAL_ADMIN_PASSWORD` in the root `.env` before starting the
API. The password must be at least 12 characters; `INITIAL_ADMIN_EMAIL` is optional. On startup,
the API creates that administrator only if the database contains no administrator. This also
works on an existing database with legacy users; it leaves those accounts and their data intact.
Passwords are stored as one-way hashes. The frontend login form then accepts that username and
password.

Opening a protected frontend link (for example `/home/1/members`) while signed out
redirects to the sign-in form and returns to that page after login. Invalid or expired
sessions are cleared when the API responds with HTTP 401; the return link preserves
the path, query string, and fragment. HTTP 403 (permission denied), HTTP 404 (group
not found), and network/server errors are displayed without signing the user out.

For an already-running deployment whose database has no users, add these values to its `.env`
and recreate the API container:

```bash
docker compose -f deploy/docker-compose.yml up -d --force-recreate api
```

Remove the `INITIAL_ADMIN_*` values after the account appears. They are only for first-user
provisioning. Authenticated administrators can create accounts through `POST /users/` in the API
docs, and can reset passwords through `PUT /users/{user_id}`.

The new migration adds password hashes and administrator status. Existing accounts are not
given passwords automatically and cannot log in until an administrator assigns them one. After
the initial administrator signs in, an admin can assign those users new passwords using the API
docs; do not restore the previous ID-only login.
Keep `SECRET_KEY` unique and private, and use HTTPS when exposing the frontend or API beyond a
trusted local network.

The repository also includes the email agent under `services/email-agent`. To enable the
integrated deployment, copy its example files and configure the mailbox, backend, and internal
API token:

```bash
cp services/email-agent/config/config.example.yaml services/email-agent/config/config.yaml
cp services/email-agent/.env.example services/email-agent/.env
mkdir -p services/email-agent/data
```

Set `internal_api.enabled: true` in the agent configuration and use the same token as
`EMAIL_API_TOKEN` in the meeting manager `.env`. The agent is reachable from the API container at
`http://agent:8080/internal/email`; it is not published to the host by default.

### Isolated GitHub/Trello local test

The local-test Compose override gives the test its own PostgreSQL volume and local data
directories; it does not reuse the normal project's database or Chroma data. It also runs only
the API and database, so the email agent does not need to be configured. This integrations-only
image skips downloading audio models; the normal build still preloads them by default.

Copy `.env` to `.env.local-test`, then set test-only values for `POSTGRES_USER`,
`POSTGRES_PASSWORD`, `POSTGRES_DB`, and a unique `SECRET_KEY`. Leave `POSTGRES_HOST=db` and
`POSTGRES_PORT=5432`. To create the first administrator, also set
`INITIAL_ADMIN_USERNAME` and `INITIAL_ADMIN_PASSWORD` (at least 12 characters). The test env
file is ignored by Git.

Start the API and database:

```bash
docker compose --env-file .env --env-file .env.local-test \
  -f docker-compose.yml -f docker-compose.local-test.yml up --build -d api
```

Open http://localhost:8000/docs, authenticate with the initial administrator, create a group
with a GitHub repository URL and Trello board ID, then call `POST /groups/{group_id}/ingest`.
Check `GET /groups/{group_id}/stats` and the ingest result to confirm which activity records
were read. Set `GITHUB_TOKEN` for private repositories; Trello requires both `TRELLO_API_KEY`
and `TRELLO_TOKEN`. Never paste tokens into chat or commit either env file.

Stop the test stack with the same Compose files and `down` (omit `-v` to retain the test
database). The test database volume is named `meeting_diarisation_local_test_postgres_data`.

## API Usage
Once the server is running, access:

**FastAPI root:** http://localhost:8000

**Docs:** http://localhost:8000/docs

**pgAdmin:** http://localhost:5050

**Next.js frontend:** http://localhost:3000

## API contract

The FastAPI application is the source of truth for the service contract. With the backend
dependencies and environment configured, export the OpenAPI document with:

```bash
python scripts/export_openapi.py --output docs/openapi.json
```

The contract tests verify the paths and schemas consumed by the email agent. Generated client
code is checked into `services/email-agent/app/diarisation/generated_client` and can be
regenerated with:

```bash
openapi-python-client generate \
   --path docs/openapi.json \
   --output-path services/email-agent/app/diarisation/generated_client \
   --overwrite
```

The manual client remains the runtime compatibility layer until the generated operations have
been compared and adopted incrementally.

---
## Folder Structure


```bash
Copy
Edit
.
├── backend/                # FastAPI backend
│   ├── db.py
│   ├── models.py
│   ├── main.py
│   ├── routes/
├── alembic/            # Alembic migrations
├── frontend/           # Next.js app
├── docker-compose.yml
├── Dockerfile
└── .env                #<- the .env file you need to create
```
---
## Troubleshooting

If database connection fails, confirm .env is loaded and Docker volumes are clean.

- Use docker-compose down -v to reset volume data.

- Use print(os.getenv(...)) to debug env variables in db.py.

## PyTorch Images and GPU Support

The API image uses a separately built local base image containing PyTorch and TorchAudio. This
prevents the large Torch installation from running when application code is rebuilt. The default
in `.env` is the CPU image:

```env
API_BASE_IMAGE=meeting-api-torch:cpu
```

Build it once (or rebuild it only when `torch-requirements.txt` changes):

```bash
docker build -f Dockerfile.torch -t meeting-api-torch:cpu .
```

Then launch the API and its database normally:

```bash
docker compose up --build api
```

Application dependencies also use `torch-requirements.txt` as pip constraints, so installing
them cannot upgrade the base image's Torch/TorchAudio pair independently. Keep that file
alongside `requirements.txt` for local installs too. PyAnnote 3.3.2 requires the legacy
`torchaudio.AudioMetaData` API, which was removed in TorchAudio 2.9.

If an existing API build fails with `AttributeError: module 'torchaudio' has no attribute
'AudioMetaData'`, rebuild the API with these constraints:

```bash
docker compose build api
docker compose up -d api
```

Rebuild the Torch base image first if it predates the versions in `torch-requirements.txt`.
The constraints accept the matching CPU and CUDA wheel variants.

### NVIDIA GPU

Install an NVIDIA driver and the NVIDIA Container Toolkit on the host before using a GPU image.
Choose a CUDA wheel index compatible with the host driver; for example, CUDA 12.6:

```bash
docker build -f Dockerfile.torch --build-arg TORCH_INDEX_URL=https://download.pytorch.org/whl/cu126 -t meeting-api-torch:cu126 .
```

Set the selected image in `.env`:

```env
API_BASE_IMAGE=meeting-api-torch:cu126
```

Start the API with the GPU override, which exposes all host GPUs to the API container:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu.yml up --build api
```

Verify that Docker can see the GPU before starting the API:

```bash
docker run --rm --gpus all nvidia/cuda:12.6.3-base-ubuntu22.04 nvidia-smi
```

For a different supported CUDA release, replace `cu126` in both the wheel URL and image tag.

## Building Custom PyTorch/TorchAudio Wheels for GPU

If you need to build PyTorch or TorchAudio with support for your specific GPU, you can create a custom wheel (`.whl`) file. This allows you to install PyTorch locally or in Docker without downloading prebuilt binaries.

### Overview

1. **Determine your GPU architecture (compute capability)**
   - Each NVIDIA GPU has a compute capability (e.g., `sm_61` for GTX 1070). The newer GPUs will have support included with the latest Torch release, but you may need to build a custom wheel if you have an older card (like me!)
   - You can find the list of compute capabilities on NVIDIA's official documentation: [CUDA GPUs](https://developer.nvidia.com/cuda-gpus).

2. **Install prerequisites**
   - You will need a working Python environment, compiler toolchain, and CUDA toolkit compatible with your GPU.
   - For Linux, this usually means installing `cmake`, `ninja-build`, `gcc`, and Python development headers.
   - For Windows, Visual Studio Build Tools are required along with the CUDA toolkit.
   - See PyTorch’s official build guide: [https://github.com/pytorch/pytorch#from-source](https://github.com/pytorch/pytorch#from-source)

3. **Clone the repositories**
   - Clone PyTorch and TorchAudio (or any other libraries you need) from their official GitHub repositories with `--recursive` to include submodules.

4. **Set GPU architecture flags**
   - PyTorch allows you to specify which GPU architectures to build for. Setting the appropriate architecture ensures optimized performance on your hardware.
   - For guidance, refer to the official PyTorch documentation on building for CUDA: [https://pytorch.org/docs/stable/notes/windows.html#build-from-source](https://pytorch.org/docs/stable/notes/windows.html#build-from-source)

5. **Build the wheel**
   - Use Python’s standard build system to create a `.whl` file.  
   - Once built, you can install it locally or use it in Docker.

6. **Install locally or in Docker**
   - Install the wheel using `pip install <wheel-file>` on your local machine.  
   - In Docker, you can copy the wheel into your image and install it during the build process to avoid downloading from the internet.

### Additional Resources

- PyTorch From Source: [https://github.com/pytorch/pytorch#from-source](https://github.com/pytorch/pytorch#from-source)  
- TorchAudio From Source: [https://github.com/pytorch/audio#building-from-source](https://github.com/pytorch/audio#building-from-source)  
- NVIDIA CUDA Toolkit: [https://developer.nvidia.com/cuda-toolkit](https://developer.nvidia.com/cuda-toolkit)  

> Note: Building PyTorch from source can take a long time depending on your system. Make sure to include only the GPU architectures you need to reduce build time and wheel size.

## License
MIT License — feel free to use, modify and distribute.

## Contributors
Alun King -
[ResearchGate Profile](https://www.researchgate.net/profile/Alun-King?ev=hdr_xprf)