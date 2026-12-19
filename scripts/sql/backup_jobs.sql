-- B5: latest backup jobs, to watch a job move from worker-1 to worker-2
SELECT job_id, status, worker_id, attempts, lease_until, last_error
FROM backup_jobs
ORDER BY created_at DESC
LIMIT 5;
