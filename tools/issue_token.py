#!/usr/bin/env python3
"""Mint a test JWT for PeopleFirst.

Usage: python3 tools/issue_token.py --key-file token-key.json --sub E-101 [--kid k1] [--minutes 30]
--key-file may hold a plain key or the rotation JSON {"active": "k2", "keys": {...}}; the active kid is used by default.
People: employees E-101..E-130 (E-101+i reports to M-(10 + i%4)); managers M-10..M-13 (report to D-1); auditor A-1.
"""
import argparse, json, time
import jwt
p = argparse.ArgumentParser()
p.add_argument("--key-file", required=True); p.add_argument("--sub", required=True)
p.add_argument("--kid"); p.add_argument("--minutes", type=int, default=30)
a = p.parse_args()
raw = open(a.key_file).read().strip()
try:
    doc = json.loads(raw); kid = a.kid or doc["active"]; key = doc["keys"][kid]
except (ValueError, KeyError, TypeError):
    kid, key = a.kid or "default", raw
print(jwt.encode({"sub": a.sub, "exp": int(time.time()) + a.minutes * 60}, key, algorithm="HS256", headers={"kid": kid}))
