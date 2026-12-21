"""PeopleFirst approvals service (Capstone 05). Learners do not modify this file.

TOKEN_KEY_SOURCE points at a secret containing either a plain key, or JSON for rotation:
  {"active": "k2", "keys": {"k1": "<old secret>", "k2": "<new secret>"}}
The secret is re-read every TOKEN_KEY_RELOAD_SECONDS. A key removed from the secret is still
accepted for TOKEN_KEY_GRACE_SECONDS, then rejected.
"""
import json
import os
import threading
import time

import jwt
from fastapi import Header, Request
from fastapi.responses import JSONResponse

from platform_lib import SecretError, create_app, load_secret, log, now_iso

EMPLOYEES = {}
for i in range(30):
    EMPLOYEES[f"E-{101 + i}"] = {"empId": f"E-{101 + i}", "managerId": f"M-{10 + i % 4}", "role": "employee"}
for m in range(4):
    EMPLOYEES[f"M-{10 + m}"] = {"empId": f"M-{10 + m}", "managerId": "D-1", "role": "manager"}
EMPLOYEES["D-1"] = {"empId": "D-1", "managerId": None, "role": "manager"}
EMPLOYEES["A-1"] = {"empId": "A-1", "managerId": None, "role": "hr_auditor"}

KEYS = {"current": {}, "retired": {}, "error": None}
REQUESTS: dict[str, dict] = {}
LOCK = threading.Lock()


def _reload():
    try:
        raw = load_secret(os.getenv("TOKEN_KEY_SOURCE", ""))
        try:
            doc = json.loads(raw)
            new = dict(doc["keys"])
        except (ValueError, KeyError, TypeError):
            new = {"default": raw}
        now = time.time()
        grace = int(os.getenv("TOKEN_KEY_GRACE_SECONDS", "300"))
        for kid, sec in KEYS["current"].items():
            if kid not in new:
                KEYS["retired"][kid] = (sec, now + grace)
                log(event="token_key_retired", kid=kid, accepted_until=int(now + grace))
        for kid in new:
            if kid not in KEYS["current"]:
                log(event="token_key_loaded", kid=kid)
            KEYS["retired"].pop(kid, None)
        KEYS["current"], KEYS["error"] = new, None
    except SecretError as ex:
        if KEYS["error"] != str(ex):
            log("ERROR", event="KEY_UNAVAILABLE", detail=str(ex))
        KEYS["error"] = str(ex)
        KEYS["current"] = {}


def _loop():
    while True:
        time.sleep(int(os.getenv("TOKEN_KEY_RELOAD_SECONDS", "60")))
        _reload()


_reload()
threading.Thread(target=_loop, daemon=True).start()
app = create_app("peoplefirst-approvals", ready_check=lambda: (bool(KEYS["current"]), {"active_keys": sorted(KEYS["current"])}))


def _key_for(kid):
    if kid in KEYS["current"]:
        return KEYS["current"][kid]
    sec, until = KEYS["retired"].get(kid, (None, 0))
    return sec if time.time() < until else None


def auth(authorization):
    if not KEYS["current"]:
        return None, JSONResponse({"code": "KEY_UNAVAILABLE"}, status_code=503)
    if not authorization or not authorization.lower().startswith("bearer "):
        return None, JSONResponse({"code": "UNAUTHENTICATED"}, status_code=401)
    tok = authorization[7:]
    try:
        kid = jwt.get_unverified_header(tok).get("kid", "default")
        key = _key_for(kid)
        if key is None:
            return None, JSONResponse({"code": "INVALID_TOKEN", "detail": "unknown or retired key"}, status_code=401)
        claims = jwt.decode(tok, key, algorithms=["HS256"], options={"require": ["exp", "sub"]})
    except jwt.PyJWTError:
        return None, JSONResponse({"code": "INVALID_TOKEN"}, status_code=401)
    emp = EMPLOYEES.get(claims["sub"])
    if not emp:
        return None, JSONResponse({"code": "UNKNOWN_USER"}, status_code=401)
    return emp, None


def _visible(emp, r):
    if emp["role"] == "hr_auditor" or r["empId"] == emp["empId"]:
        return True
    return emp["role"] == "manager" and EMPLOYEES[r["empId"]]["managerId"] == emp["empId"]


@app.post("/requests")
async def raise_request(request: Request, authorization: str | None = Header(default=None)):
    emp, err = auth(authorization)
    if err:
        return err
    if emp["role"] == "hr_auditor":
        return JSONResponse({"code": "READ_ONLY_ROLE"}, status_code=403)
    body = await request.json()
    if body.get("type") not in ("LEAVE", "EQUIPMENT"):
        return JSONResponse({"code": "VALIDATION_FAILED", "fields": {"type": "LEAVE or EQUIPMENT"}}, status_code=422)
    with LOCK:
        rid = f"R-{len(REQUESTS) + 1:05d}"
        REQUESTS[rid] = {"requestId": rid, "empId": emp["empId"], "type": body["type"], "payload": body.get("payload", {}),
                         "status": "PENDING", "history": [{"action": "RAISED", "actor": emp["empId"], "at": now_iso()}]}
    request.state.log_extra = {"request_id": rid, "actor": emp["empId"]}
    return JSONResponse(REQUESTS[rid], status_code=201)


def _decide(rid, action, emp, request):
    r = REQUESTS.get(rid)
    if not r:
        return JSONResponse({"code": "NOT_FOUND"}, status_code=404)
    request.state.log_extra = {"request_id": rid, "actor": emp["empId"], "action": action}
    if emp["role"] != "manager":
        log("WARN", event="authz_denied", reason="NOT_A_MANAGER", actor=emp["empId"], request_id=rid)
        return JSONResponse({"code": "NOT_A_MANAGER"}, status_code=403)
    if r["empId"] == emp["empId"]:
        log("WARN", event="authz_denied", reason="SELF_APPROVAL", actor=emp["empId"], request_id=rid)
        return JSONResponse({"code": "SELF_APPROVAL"}, status_code=403)
    if EMPLOYEES[r["empId"]]["managerId"] != emp["empId"]:
        log("WARN", event="authz_denied", reason="NOT_YOUR_REPORT", actor=emp["empId"], request_id=rid)
        return JSONResponse({"code": "NOT_YOUR_REPORT"}, status_code=403)
    if r["status"] != "PENDING":
        return JSONResponse({"code": "ALREADY_DECIDED"}, status_code=409)
    r["status"] = "APPROVED" if action == "approve" else "REJECTED"
    r["history"].append({"action": r["status"], "actor": emp["empId"], "at": now_iso()})
    return r


@app.post("/requests/{rid}/approve")
def approve(rid: str, request: Request, authorization: str | None = Header(default=None)):
    emp, err = auth(authorization)
    return err or _decide(rid, "approve", emp, request)


@app.post("/requests/{rid}/reject")
def reject(rid: str, request: Request, authorization: str | None = Header(default=None)):
    emp, err = auth(authorization)
    return err or _decide(rid, "reject", emp, request)


@app.get("/requests")
def list_requests(status: str = "", authorization: str | None = Header(default=None)):
    emp, err = auth(authorization)
    if err:
        return err
    rows = [r for r in REQUESTS.values() if _visible(emp, r) and (not status or r["status"] == status)]
    return {"count": len(rows), "items": rows}


@app.get("/requests/{rid}/history")
def history(rid: str, authorization: str | None = Header(default=None)):
    emp, err = auth(authorization)
    if err:
        return err
    r = REQUESTS.get(rid)
    if not r:
        return JSONResponse({"code": "NOT_FOUND"}, status_code=404)
    if not _visible(emp, r):
        return JSONResponse({"code": "FORBIDDEN"}, status_code=403)
    return {"requestId": rid, "history": r["history"]}
