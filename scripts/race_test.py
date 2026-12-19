"""B3: two transfers of 80.00 from an account holding 100.00, sent at the same moment.

Usage (inside the api container):
    python scripts/race_test.py <poor_account_id> <receiver_1_id> <receiver_2_id>

Exactly one request may succeed (201); the other must get 409 Insufficient balance.
The poor account must end at 20.00, never at -60.00.
"""
import os
import sys
import threading
import uuid

import httpx

BASE = os.getenv("API_URL", "http://localhost:8000")
TOKEN = os.environ["ADMIN_TOKEN"]
RUN_ID = os.environ["RUN_ID"]

poor, receiver_1, receiver_2 = sys.argv[1:4]
start_together = threading.Barrier(2)
results = {}


def send(name, receiver):
    key = f"race-{name}-{RUN_ID}-{uuid.uuid4().hex[:8]}"
    with httpx.Client(base_url=BASE, timeout=30) as client:
        start_together.wait()  # both threads release at the same instant
        response = client.post(
            "/transfers",
            json={"from_account": poor, "to_account": receiver, "amount": "80.00"},
            headers={"X-Admin-Token": TOKEN, "Idempotency-Key": key},
        )
    results[name] = (key, response.status_code, response.text[:200])


threads = [threading.Thread(target=send, args=("A", receiver_1)),
           threading.Thread(target=send, args=("B", receiver_2))]
for t in threads:
    t.start()
for t in threads:
    t.join()

for name in sorted(results):
    key, status, text = results[name]
    print(f"request {name} key={key} -> HTTP {status} {text}")

accounts = httpx.get(f"{BASE}/accounts", timeout=30).json()
final = next(a["balance"] for a in accounts if a["account_id"] == poor)
codes = sorted(r[1] for r in results.values())
print(f"status codes: {codes}")
print(f"poor account final balance: {final}")
print("RACE TEST PASSED" if codes == [201, 409] and final == "20.00" else "RACE TEST: CHECK RESULT")
