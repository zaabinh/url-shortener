# URL Shortener

Create short links with custom codes, automatic `https://` for bare URLs, expiration,
click counts, and a private management list for each browser without signing in.

Live site: <https://urlshortener.zaabinh.id.vn>. The deployment branch is **`master`**.

Docker seminar: [learning guide](docker_integration.md),
[manual commands by chapter](cmd.md),
[English checkpoint report](docs/seminar-checkpoints.md), and
[PowerShell demos with presentation pauses](scripts/seminar/README.md).
The [manual three-chapter flow](cmd.md) covers host-database access with port mapping,
Docker networks and persistent volumes, then local Compose cache MISS/HIT and a quick Vultr update.
For `Seminar_N1.pdf`, use the [chapter-by-chapter demo runbook](docs/SEMINAR_SLIDE_RUNBOOK.md):
finish each chapter's theory, then run `.\demo 1` (through `.\demo 4`) from PowerShell at the repository root.

```powershell
docker compose up -d --build --wait --wait-timeout 180
# Open http://localhost:8080. Only Nginx publishes a host port.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/09-redis.ps1
# Replay historical source in .seminar/source and show commands + output:
powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts/seminar/run.ps1 -Phase 9 -ShowDiff
# Preview without switching source or executing the demo: add -ListSteps.
```

The stack contains a static Next.js/Nginx frontend, FastAPI, PostgreSQL with a named
volume, and disposable Redis. New links redirect through `GET /{public_code}`
with a chosen public code (or eight random characters) and no owner ID; existing public and `/u/{owner_id}/{code}` links stay valid. URL management uses
`/api/urls`. Git checkpoints run from `seminar/00-local` to `seminar/11-final`.
Phase-0 reset previews by default; `-Apply -DeleteData` explicitly erases seminar
database data. See the demo guide before resetting.

The application uses Next.js, FastAPI and PostgreSQL, with optional Redis caching.

## Production deployment and CI/CD

Pushes and pull requests run application checks and Docker smoke tests. A push to
`master` deploys its exact commit to Vultr after the Docker smoke job succeeds.
Application checks in `ci.yml` run independently of the deploy job.

The server checkout is `/home/deploy/url-shortener`, using **`compose.yaml` +
`compose.override.yaml`**. Host Nginx serves the HTTPS domain and proxies to the
frontend at `127.0.0.1:8080`; frontend Nginx forwards API and redirect requests to
the backend. PostgreSQL and Redis stay on the internal Docker network.

Production requires `OWNER_COOKIE_SECURE=true` in the root Compose `.env`, and
these values in `services.backend.environment` of the server override:

```yaml
BASE_URL: https://urlshortener.zaabinh.id.vn
CORS_ORIGINS: https://urlshortener.zaabinh.id.vn
OWNER_COOKIE_SECURE: "true"
```

The backend migrates ownership and per-owner short-code uniqueness before starting. Existing links
retain their redirect behavior; legacy links are hidden from personal lists.
Local HTTP Compose defaults to `OWNER_COOKIE_SECURE=false`.

See [ownership and rollout commands](docs/ANONYMOUS_OWNERSHIP.md) and the
[shared Vultr server guide](docs/VULTR_SHARED_SERVER_DEPLOYMENT.md) for SSH,
GitHub Actions secrets, Cloudflare, and hosting alongside Finance Manager.

## Requirements

Python 3.11+, Node.js 20.9+, and a running PostgreSQL server. Leave `REDIS_URL=` to run without Redis. Commands below use PowerShell from the repository root.

## Database

Using an administrator PostgreSQL session, create the local role and database if they do not exist:

```sql
CREATE ROLE shortener_user WITH LOGIN PASSWORD 'shortener_password';
CREATE DATABASE url_shortener OWNER shortener_user;
```

Run CREATE DATABASE separately, outside a transaction. These are example local credentials; adjust them to your installation.

## Backend

```powershell
cd backend
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install --require-hashes --only-binary=:all: -r requirements-dev.txt
Copy-Item .env.example .env
```

Keep an existing backend/.env instead of overwriting it. Update DATABASE_URL to match your database, credentials and port.

Initialize or migrate the database and start the API:

```powershell
.\.venv\Scripts\python.exe -m app.db.migrate
.\.venv\Scripts\python.exe -m uvicorn app.main:app --reload
```

The repeatable migration adds anonymous ownership and preserves existing links. Docker runs it before starting the API. The current schema uses UUID IDs and expires_at TIMESTAMPTZ. Older SERIAL/expired_at schemas need a separate migration first.

## Frontend

In another terminal, from the repository root:

```powershell
cd frontend
npm ci
npm run dev
```

Open <http://localhost:3000>. frontend/.env.development sets the API to http://localhost:8000. Override it in frontend/.env.local if needed and restart Next.js after changing environment variables.

The form supports an optional 1-32 character alphanumeric custom code, expiration presets, Shorten/Expand, and Reset. After shortening, the URL control fits its text and padding while staying inside the form; expanding restores full width. After creation, Shorten/Expand only toggles the displayed URL; use Reset to create another link. Recent URLs includes Refresh, pagination, Copy, Go, and Delete. Back to top appears when scrolling to the list.

## API and configuration

Swagger: <http://localhost:8000/docs>.

| Method | Endpoint | Result |
|---|---|---|
| GET | /app/health | 200, `{"status":"healthy"}`; application liveness only |
| POST | /api/session | 204; initialize/renew the browser's HttpOnly ownership cookie |
| POST | /api/urls | 201; accepts original_url, optional expires_at and optional short_code |
| GET | /api/urls?limit=20&offset=0 | This browser's links, newest first; limit 1-100; no cookie returns [] |
| GET | /{public_code} | Public short alias; 302, missing 404, expired 410; old aliases still supported |
| GET | /u/{owner_id}/{short_code} | Compatibility redirect for previously shared owner-scoped links |
| DELETE | /api/urls/{short_code} | 204; missing or owned by another browser returns 404 |

Only HTTP/HTTPS destinations up to 2048 characters are accepted. A custom public short code is trimmed, case-sensitive, and must contain 1-32 ASCII letters or digits; `api`, `app`, `docs`, and `redoc` are reserved. Blank input generates a random code. Custom public codes are globally unique: a code already used by any browser or historical public link returns 409. The existing unique index on `legacy_code` enforces this even for concurrent requests. Management remains private to each browser. Explicit expiration must include a timezone and be in the future; omitted expiration defaults to 30 days. Clicks increase only on successful redirects. Redis errors fall back to PostgreSQL; database failures return 503.

Create/list responses include `short_path`; use that path to construct shared links.
New links use `/{public_code}`: custom input selects this exact public code, while blank input generates an eight-character alias. Codes are globally unique, including historical aliases.
The API retains `short_code` as the owner-scoped management key; it may differ from the public code for older links or when an older management key already uses the requested code.
The repeatable migration assigns short aliases to existing owner-scoped links.
Old `/short_code` and `/u/{owner_id}/{short_code}` links keep working. Redis keys include the full
redirect path so equal short codes from different owners never share cache entries.

Backend reads backend/.env. Process environment variables override file values.

URL management requires the cookie from `POST /api/session` (create without it returns 401).
The frontend initializes it automatically and includes credentials with API requests.
Ownership lasts 180 days after the last session initialization; clearing cookies or
switching browsers loses management access. Shared redirect links stay public.
Unclaimed links created before anonymous ownership stay usable but remain hidden from personal lists and cannot be claimed.
See [ownership and server rollout](docs/ANONYMOUS_OWNERSHIP.md) for HTTPS configuration.

| Variable | Purpose |
|---|---|
| DATABASE_URL | SQLAlchemy connection URL; see backend/.env.example |
| REDIS_URL | Empty disables Redis; otherwise e.g. redis://localhost:6379/0 |
| CACHE_TTL_SECONDS | Maximum cache lifetime, default 3600; 0 disables cache writes |
| OWNER_COOKIE_SECURE | Default true; false only for local HTTP; root Compose .env sets it for containers |
| OWNER_COOKIE_MAX_AGE_SECONDS | Ownership cookie lifetime, default 15552000 (180 days) |
| CORS_ORIGINS | Comma-separated frontend origins |
| SHORT_CODE_LENGTH | Code length, default 7, allowed 1-32 |
| BASE_URL | Backend origin setting; frontend derives links from NEXT_PUBLIC_API_BASE_URL |

Cache hits still verify validity and update clicks in PostgreSQL. Redis does not replace the database.

## Checks

Backend tests use isolated in-memory SQLite databases and mocked Redis:

```powershell
cd backend
.\.venv\Scripts\python.exe -m pytest -q
```

Frontend API tests and production build:

```powershell
cd frontend
node --test tests/api.test.mjs
npm run build
```

Browser tests intercept API requests. Build with a same-origin API; Playwright starts the static server on port 8080 automatically:

```powershell
cd frontend
npm exec --no -- playwright install chromium webkit
node -e "const r=require('node:child_process').spawnSync(process.execPath,['node_modules/next/dist/bin/next','build'],{stdio:'inherit',env:{...process.env,NEXT_PUBLIC_API_BASE_URL:''}});process.exit(r.status??1)"
npm run test:e2e
npm run test:e2e -- responsive.spec.js --browser=webkit
```

On macOS/Linux use .venv/bin/python and `NEXT_PUBLIC_API_BASE_URL='' npm run build`.

See the [test catalog](docs/test/README.md), [database design](docs/DATABASE_DESIGN.md), [backend fixes](docs/BACKEND_FIXES.md), and the [Docker seminar walkthrough](docker_integration.md). The current application and deployment live on `master`. Use scripts/switch-tag.ps1 to select historical seminar checkpoints; those checkpoints describe the application at their respective stages.

## Updating dependency locks

Python direct dependencies are pinned in backend/requirements.in and backend/requirements-dev.in. Generated .txt files lock all resolved dependencies with SHA256 hashes, including platform-specific packages. CI installs wheels only and verifies hashes. Runtime dependencies stay aligned between both locks.

After deliberately updating an input version, regenerate both locks from the repository root with uv 0.13.6:

```powershell
uv pip compile backend/requirements.in --universal --python-version 3.12 --generate-hashes --output-file backend/requirements.txt
uv pip compile backend/requirements-dev.in --constraint backend/requirements.txt --universal --python-version 3.12 --generate-hashes --output-file backend/requirements-dev.txt
```

Commit the input and generated lock changes together, then run tests. Frontend versions and integrity hashes are tracked in frontend/package-lock.json; npm ci installs that lock. CI invokes the installed Playwright binary directly, so a missing package fails instead of triggering an npx download. Chromium's revision is selected by that locked Playwright version; Linux system libraries installed by --with-deps still follow the runner's OS repositories.
