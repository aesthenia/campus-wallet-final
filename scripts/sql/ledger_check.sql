-- B7: every transfer must have exactly one DEBIT and one CREDIT of equal amount.
-- Expected result: zero rows.
SELECT t.transfer_id,
       count(*) AS entries,
       count(*) FILTER (WHERE l.direction = 'DEBIT')  AS debits,
       count(*) FILTER (WHERE l.direction = 'CREDIT') AS credits,
       sum(CASE WHEN l.direction = 'DEBIT' THEN l.amount ELSE -l.amount END) AS net
FROM transfers t
JOIN ledger_entries l USING (transfer_id)
GROUP BY t.transfer_id
HAVING count(*) <> 2
    OR count(*) FILTER (WHERE l.direction = 'DEBIT')  <> 1
    OR count(*) FILTER (WHERE l.direction = 'CREDIT') <> 1
    OR sum(CASE WHEN l.direction = 'DEBIT' THEN l.amount ELSE -l.amount END) <> 0;
