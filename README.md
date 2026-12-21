# Capstone 05 starter kit — PeopleFirst approvals service

Capstone brief: **Capstone 05 – Employee Operations** (PDF from your trainer).

> **You do not write or change application code.** Everything under `app/` is provided. You containerise it, deploy
> it to AWS and Azure, secure it, automate it, monitor it, break it on purpose, and tear it down.

## What the application does

Employees raise leave and equipment requests; managers approve only their own direct reports and never their own requests; the HR auditor can read everything and change nothing. Tokens are signed with a key from S3/Key Vault that can be rotated without downtime: put both old and new keys in the secret, then remove the old one — it keeps working for TOKEN_KEY_GRACE_SECONDS.

## What's in this kit

| Path | What it is |
|---|---|
| `app/` | Application source: `main.py`, `platform_lib.py` (shared logging/secrets/storage helpers) |
| `requirements.txt` | Python dependencies (pinned) |
| `scripts/` | Smoke tests, scenario tests and k6 load scripts |
| `README.md` | This file |

You add: `Dockerfile`, `.dockerignore`, `infra/aws`, `infra/azure`, `.github/workflows/`, and the evidence folders listed in your brief.

## Run it locally first (no Docker)

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
KIT=$PWD; cd app && TOKEN_KEY_SOURCE=file://$KIT/token-key.json GIT_SHA=local uvicorn main:app --host 0.0.0.0 --port 8080
# new terminal, from the kit root:
./scripts/smoke.sh http://localhost:8080 token-key.json
```

## How to run it in a container (what your Dockerfile must achieve)

- Python 3.12 base image; install `requirements.txt`; copy `app/` into the working directory.
- Start command: `uvicorn main:app --host 0.0.0.0 --port <PORT>` (use the port your trainer assigned).
- Run as a non-root user; add a `HEALTHCHECK` on the health path; pass `GIT_SHA` as a build argument → environment variable.
- Logs go to stdout as JSON — don't write log files.

## Secrets you create first

```bash
python3 -c "import json,secrets;print(json.dumps({'active':'k1','keys':{'k1':secrets.token_urlsafe(32)}}))" > token-key.json   # never commit
aws s3 cp token-key.json s3://<bucket>/secrets/token-key.json --sse aws:kms --sse-kms-key-id <cmk>
az keyvault secret set --vault-name <vault> -n token-key --file token-key.json
```

## Settings (environment variables)

| Variable | Purpose | Default |
|---|---|---|
| `TOKEN_KEY_SOURCE` | Secret holding a plain key or rotation JSON {"active":"k2","keys":{"k1":"…","k2":"…"}} | — (required) |
| `TOKEN_KEY_RELOAD_SECONDS` | How often the secret is re-read | 60 |
| `TOKEN_KEY_GRACE_SECONDS` | How long a removed key is still accepted | 300 |
| `GIT_SHA` | Short commit SHA, reported by /version | unknown |
| `IMAGE_DIGEST` | Image digest you deployed (set by your pipeline), reported by /version | unknown |
| `CLOUD / REGION` | aws or azure / region name, reported by /version and in every log line | local |
| `LOG_FORMAT` | json (one JSON object per line on stdout) or text | json |
| `SEED` | Your learner seed from the trainer; makes your synthetic data unique | 1000 |
| `FAULT_RATE` | 0.0–1.0 share of API requests that return 500 (never /health or /version) | 0 |

## Endpoints you will test (not build)

| Endpoint | Behaviour |
|---|---|
| `GET /health · GET /version` | ops |
| `POST /requests` | type LEAVE or EQUIPMENT |
| `POST /requests/{id}/approve | /reject` | manager rules enforced; 403 NOT_YOUR_REPORT / SELF_APPROVAL / NOT_A_MANAGER |
| `GET /requests` | scoped by role |
| `GET /requests/{id}/history` | audit trail |

Seed data: Employees E-101…E-130 (E-101+i reports to M-(10+i%4)); managers M-10…M-13 report to D-1; auditor A-1.

## Scripts

| Script | Purpose |
|---|---|
| `scripts/smoke.sh BASE_URL KEY_FILE` | basic checks |
| `scripts/authz-test.sh BASE_URL KEY_FILE` | 8-case allow/deny matrix |
| `tools/issue_token.py --key-file KEY --sub E-101 [--kid k1]` | mint tokens |
| `scripts/load.js (k6)` | use TOKEN and TOKEN2 during rotation |

All shell scripts need `bash`, `curl` and `python3`. k6 scripts need [k6](https://k6.io). Run scripts from the kit root.

## Rules

- Never commit secrets, key files or `local-secrets/`. Run `gitleaks detect` before every push.
- Synthetic data only. Deploy only in your approved sandbox, regions and budget.
