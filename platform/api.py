#!/usr/bin/env python3
"""DevOps Sandbox Control API — FastAPI"""

import json, subprocess, os, time
from pathlib import Path
from fastapi import FastAPI, HTTPException
from fastapi.responses import PlainTextResponse
from pydantic import BaseModel
from typing import Optional

ROOT = Path(__file__).parent.parent
ENVS_DIR = ROOT / "envs"
LOGS_DIR = ROOT / "logs"
PLATFORM = ROOT / "platform"

app = FastAPI(title="DevOps Sandbox API", version="1.0.0")

# ── Helpers ──────────────────────────────────────────────────────────────────

def load_envs():
    envs = []
    for f in ENVS_DIR.glob("*.json"):
        try:
            data = json.loads(f.read_text())
            now = int(time.time())
            data["ttl_remaining"] = max(0, data["created_at"] + data["ttl"] - now)
            envs.append(data)
        except Exception:
            pass
    return envs

def load_env(env_id: str):
    f = ENVS_DIR / f"{env_id}.json"
    if not f.exists():
        raise HTTPException(status_code=404, detail=f"Environment {env_id} not found")
    data = json.loads(f.read_text())
    now = int(time.time())
    data["ttl_remaining"] = max(0, data["created_at"] + data["ttl"] - now)
    return data

def run_script(script: str, *args) -> tuple[int, str]:
    result = subprocess.run(
        [str(PLATFORM / script), *args],
        capture_output=True, text=True
    )
    return result.returncode, result.stdout + result.stderr

# ── Models ────────────────────────────────────────────────────────────────────

class CreateEnvRequest(BaseModel):
    name: str
    ttl: Optional[int] = 1800

class OutageRequest(BaseModel):
    mode: str  # crash | pause | network | recover | stress

# ── Endpoints ─────────────────────────────────────────────────────────────────

@app.post("/envs", status_code=201)
def create_env(req: CreateEnvRequest):
    """Create a new sandbox environment"""
    code, output = run_script("create_env.sh", req.name, str(req.ttl))
    if code != 0:
        raise HTTPException(status_code=500, detail=output)
    # Return the newly created env
    active = load_envs()
    active.sort(key=lambda e: e["created_at"], reverse=True)
    return {"message": "Environment created", "output": output, "env": active[0] if active else None}

@app.get("/envs")
def list_envs():
    """List all active environments with TTL remaining"""
    return {"environments": load_envs(), "count": len(load_envs())}

@app.delete("/envs/{env_id}")
def destroy_env(env_id: str):
    """Destroy an environment"""
    load_env(env_id)  # 404 if not found
    code, output = run_script("destroy_env.sh", env_id)
    if code != 0:
        raise HTTPException(status_code=500, detail=output)
    return {"message": f"Environment {env_id} destroyed", "output": output}

@app.get("/envs/{env_id}/logs", response_class=PlainTextResponse)
def get_logs(env_id: str):
    """Get last 100 lines of app.log"""
    load_env(env_id)
    log_file = LOGS_DIR / env_id / "app.log"
    archived  = LOGS_DIR / "archived" / env_id / "app.log"
    target = log_file if log_file.exists() else archived
    if not target.exists():
        return f"No logs found for {env_id}"
    lines = target.read_text().splitlines()
    return "\n".join(lines[-100:])

@app.get("/envs/{env_id}/health")
def get_health(env_id: str):
    """Get last 10 health check results"""
    load_env(env_id)
    log_file = LOGS_DIR / env_id / "health.log"
    if not log_file.exists():
        return {"env_id": env_id, "checks": [], "message": "No health data yet"}
    lines = log_file.read_text().splitlines()
    return {"env_id": env_id, "checks": lines[-10:], "total_checks": len(lines)}

@app.post("/envs/{env_id}/outage")
def trigger_outage(env_id: str, req: OutageRequest):
    """Trigger outage simulation"""
    load_env(env_id)
    valid_modes = {"crash", "pause", "network", "recover", "stress"}
    if req.mode not in valid_modes:
        raise HTTPException(status_code=400, detail=f"Invalid mode. Use: {valid_modes}")
    code, output = run_script("simulate_outage.sh", "--env", env_id, "--mode", req.mode)
    if code != 0:
        raise HTTPException(status_code=500, detail=output)
    return {"message": f"Outage [{req.mode}] triggered on {env_id}", "output": output}

@app.get("/")
def root():
    return {"service": "DevOps Sandbox API", "version": "1.0.0", "docs": "/docs"}
