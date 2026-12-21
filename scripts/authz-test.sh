#!/usr/bin/env bash
# Runs the 8-case authorisation matrix. Usage: ./scripts/authz-test.sh BASE_URL KEY_FILE
DIR="$(cd "$(dirname "$0")" && pwd)"; source "$DIR/smoke_lib.sh"
KEY="${2:?KEY_FILE}"; T() { python3 "$DIR/../tools/issue_token.py" --key-file "$KEY" --sub "$1"; }
E101=$(T E-101); E102=$(T E-102); M10=$(T M-10); A1=$(T A-1); J='Content-Type: application/json'
mk() { curl -s -X POST -H "$J" -H "Authorization: Bearer $1" -d '{"type":"LEAVE","payload":{"days":2}}' "$BASE/requests" | grep -o '"requestId":"[^"]*"' | cut -d'"' -f4; }
check "1 employee raises request"           201 -X POST -H "$J" -H "Authorization: Bearer $E101" -d '{"type":"LEAVE"}' "$BASE/requests"
R1=$(mk "$E101"); R2=$(mk "$E102"); RM=$(mk "$M10")
check "2 manager approves own report"        200 -X POST -H "Authorization: Bearer $M10" "$BASE/requests/$R1/approve"
check "3 manager blocked on other team"      403 -X POST -H "Authorization: Bearer $M10" "$BASE/requests/$R2/approve"; contains "  reason NOT_YOUR_REPORT" NOT_YOUR_REPORT
check "4 self-approval blocked"              403 -X POST -H "Authorization: Bearer $M10" "$BASE/requests/$RM/approve"; contains "  reason SELF_APPROVAL" SELF_APPROVAL
check "5 auditor can list all"               200 -H "Authorization: Bearer $A1" "$BASE/requests"
check "6 auditor cannot write"               403 -X POST -H "$J" -H "Authorization: Bearer $A1" -d '{"type":"LEAVE"}' "$BASE/requests"
check "7 employee cannot approve"            403 -X POST -H "Authorization: Bearer $E102" "$BASE/requests/$R2/approve"
check "8 employee cannot read others' history" 403 -H "Authorization: Bearer $E102" "$BASE/requests/$R1/history"
check "no token rejected"                    401 "$BASE/requests"
finish
