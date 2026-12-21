#!/usr/bin/env bash
# Usage: ./scripts/smoke.sh BASE_URL KEY_FILE
DIR="$(cd "$(dirname "$0")" && pwd)"; source "$DIR/smoke_lib.sh"
KEY="${2:?KEY_FILE}"; TOK=$(python3 "$DIR/../tools/issue_token.py" --key-file "$KEY" --sub E-110)
check "health" 200 "$BASE/health"
check "version" 200 "$BASE/version"; contains "version has git_sha" git_sha
check "raise request" 201 -X POST -H 'Content-Type: application/json' -H "Authorization: Bearer $TOK" -d '{"type":"EQUIPMENT","payload":{"item":"monitor"}}' "$BASE/requests"
check "list own requests" 200 -H "Authorization: Bearer $TOK" "$BASE/requests"
check "bad type" 422 -X POST -H 'Content-Type: application/json' -H "Authorization: Bearer $TOK" -d '{"type":"BONUS"}' "$BASE/requests"
finish
