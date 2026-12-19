-- B7: transfers move money, they never create or destroy it.
-- The total must be the same before and after every failure test.
SELECT run_id, count(*) AS accounts, sum(balance) AS total_balance
FROM accounts
GROUP BY run_id;
