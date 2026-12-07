#!/usr/bin/env bash
# Endterm pre-defense walkthrough (lab steps A1-A5) in one script.
# Runs from the repository root in bash / Git Bash. Every command's output is
# also saved under evidence/ so the report uses numbers from this run only.
# Uses the api container (boto3) as the S3 client, so the AWS CLI is optional.
set -euo pipefail

cd "$(dirname "$0")/.."
[ -f .env ] || { echo "Create .env first: cp .env.example .env, then edit it"; exit 1; }
set -a; source <(tr -d '\r' < .env); set +a
case "$RUN_ID$S3_BUCKET$ADMIN_TOKEN" in
  *STUDENT01*|*your-unique*|*replace-with*) echo "Edit .env: RUN_ID, S3_BUCKET and ADMIN_TOKEN still have example values"; exit 1;;
esac

EV="evidence/$RUN_ID"
mkdir -p "$EV"
LOG="$EV/endterm_run.log"
: > "$LOG"
say() { printf '\n=== %s ===\n' "$*" | tee -a "$LOG"; }
# The admin token is masked so it never lands in evidence or screenshots.
run() { local line="$*"; echo "\$ ${line//$ADMIN_TOKEN/***}" | tee -a "$LOG"; "$@" 2>&1 | tee -a "$LOG"; }
s3py() { docker compose exec -T api python -c "$1"; }

say "A1. Start MinIO and YugabyteDB node yb1"
run docker compose up -d minio yb1
until docker compose exec -T yb1 postgres/bin/pg_isready -U yugabyte -h yb1 >/dev/null 2>&1; do
  echo "waiting for yb1..."; sleep 3
done
run docker compose exec -T yb1 postgres/bin/pg_isready -U yugabyte -h yb1

say "A2. Build and start api + backup-worker-1"
run docker compose up --build -d api backup-worker-1
until curl -s http://localhost:8000/docs >/dev/null 2>&1; do echo "waiting for api..."; sleep 2; done

say "A1. Create the private bucket (and enable versioning)"
s3py "
import botocore
from app.storage import s3
from app.config import settings
try:
    s3.create_bucket(Bucket=settings.s3_bucket); print('created bucket', settings.s3_bucket)
except botocore.exceptions.ClientError as e:
    print('bucket:', e.response['Error']['Code'])
s3.put_bucket_versioning(Bucket=settings.s3_bucket, VersioningConfiguration={'Status':'Enabled'})
print('versioning:', s3.get_bucket_versioning(Bucket=settings.s3_bucket).get('Status'))
" 2>&1 | tee -a "$LOG"

say "A2. Health check and containers"
run docker compose ps
run curl -s http://localhost:8000/health
echo | tee -a "$LOG"

say "Security: anonymous (unsigned) request to the bucket must be denied"
run curl -s -o /dev/null -w "anonymous GET http://localhost:9000/$S3_BUCKET -> HTTP %{http_code}\n" "http://localhost:9000/$S3_BUCKET"

say "Validation: upload without a token must fail clearly"
run curl -s -w "\nHTTP %{http_code}\n" -X POST 'http://localhost:8000/files?owner_name=student-a' -F 'file=@README.md'

say "A3. Upload a sample file"
printf 'Campus recovery evidence for %s\n' "$RUN_ID" > sample.txt
UPLOAD=$(curl -s -X POST 'http://localhost:8000/files?owner_name=student-a' \
  -H "X-Admin-Token: $ADMIN_TOKEN" -F 'file=@sample.txt')
echo "$UPLOAD" | tee -a "$LOG"
FILE_ID=$(echo "$UPLOAD" | sed -n 's/.*"file_id":"\([^"]*\)".*/\1/p')
[ -n "$FILE_ID" ] || { echo "Upload failed" | tee -a "$LOG"; exit 1; }
echo "FILE_ID=$FILE_ID" | tee -a "$LOG"

say "A3. Wait for file.status=BACKED_UP and backup_job.status=VERIFIED"
for i in $(seq 1 30); do
  CAT=$(curl -s "http://localhost:8000/files/$FILE_ID")
  echo "$CAT" | grep -q '"BACKED_UP"' && echo "$CAT" | grep -q '"VERIFIED"' && break
  sleep 2
done
echo "$CAT" | tee -a "$LOG"; echo | tee -a "$LOG"
run docker compose logs --tail=20 backup-worker-1

say "A3. Independent check of S3 objects and hashes"
s3py "
from app.storage import s3
from app.config import settings
for p in ('originals','backups'):
    r = s3.list_objects_v2(Bucket=settings.s3_bucket, Prefix=f'{p}/$RUN_ID/$FILE_ID/')
    for o in r.get('Contents', []): print(p.ljust(9), o['Key'], o['Size'], 'bytes')
" 2>&1 | tee -a "$LOG"
curl -s -L "http://localhost:8000/files/$FILE_ID/download/backup" -o backup-copy.txt
run sha256sum sample.txt backup-copy.txt

say "A4. Simulate loss: delete ONLY the original"
ORIGINAL_KEY=$(s3py "
from app.storage import s3
from app.config import settings
r = s3.list_objects_v2(Bucket=settings.s3_bucket, Prefix='originals/$RUN_ID/$FILE_ID/')
print(r['Contents'][0]['Key'])" | tr -d '\r')
echo "ORIGINAL_KEY=$ORIGINAL_KEY" | tee -a "$LOG"
run docker compose exec -T api python scripts/simulate_loss.py "$ORIGINAL_KEY"
s3py "
import botocore
from app.storage import s3
from app.config import settings
try:
    s3.head_object(Bucket=settings.s3_bucket, Key='$ORIGINAL_KEY'); print('original STILL EXISTS')
except botocore.exceptions.ClientError as e:
    print('head-object original ->', e.response['Error']['Code'], '(original is gone)')
" 2>&1 | tee -a "$LOG"

say "A4. Restore from the verified backup"
run curl -s -X POST "http://localhost:8000/files/$FILE_ID/restore" -H "X-Admin-Token: $ADMIN_TOKEN"
echo | tee -a "$LOG"
curl -s -L "http://localhost:8000/files/$FILE_ID/download/restored" -o restored-copy.txt
run sha256sum sample.txt restored-copy.txt
if cmp sample.txt restored-copy.txt; then echo 'RESTORE TEST PASSED' | tee -a "$LOG"; else echo 'RESTORE TEST FAILED' | tee -a "$LOG"; fi
run curl -s "http://localhost:8000/files/$FILE_ID"
echo | tee -a "$LOG"

say "A5. Endterm integration test"
run docker compose exec -T api pytest -q tests/test_integration.py::test_upload_backup_loss_and_restore || true

say "Versions"
run docker --version
run docker compose version
run git rev-parse --short HEAD || true

echo
echo "Done. Evidence saved to $LOG"
