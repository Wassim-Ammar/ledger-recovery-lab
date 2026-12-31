SELECT settle_on, currency, count(*) AS tickets, sum(cents) AS total_cents
FROM trades
WHERE book_id = 42 AND status = 'PENDING'
  AND settle_on >= date '2026-02-01' AND settle_on < date '2026-03-01'
GROUP BY settle_on, currency
ORDER BY settle_on, currency;
