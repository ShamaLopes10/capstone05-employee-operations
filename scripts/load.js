// k6 run -e BASE_URL=http://HOST -e TOKEN=<token> -e RATE=10 -e DURATION=5m scripts/load.js
// Mint TOKEN with tools/issue_token.py; during rotation mint one token per key and pass TOKEN2 too.
import http from 'k6/http';
import { check } from 'k6';
export const options = { scenarios: { steady: { executor: 'constant-arrival-rate', rate: Number(__ENV.RATE || 10),
  timeUnit: '1s', duration: __ENV.DURATION || '5m', preAllocatedVUs: 20, maxVUs: 100 } },
  thresholds: { http_req_failed: ['rate<0.001'] } };
export default function () {
  const tok = (__ENV.TOKEN2 && Math.random() < 0.5) ? __ENV.TOKEN2 : __ENV.TOKEN;
  const r = http.get(`${__ENV.BASE_URL}/requests`, { headers: { Authorization: `Bearer ${tok}` } });
  check(r, { 'status 200': (x) => x.status === 200 });
}
