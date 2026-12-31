CREATE TABLE trades (
    trade_id bigint PRIMARY KEY,
    book_id integer NOT NULL,
    settle_on date NOT NULL,
    currency text NOT NULL CHECK (currency IN ('EUR', 'USD', 'GBP')),
    cents bigint NOT NULL CHECK (cents > 0),
    status text NOT NULL CHECK (status IN ('PENDING', 'SETTLED'))
);

-- Deterministic data. Select the same book and window on every run.
CREATE FUNCTION batch(lo bigint, hi bigint) RETURNS SETOF trades
LANGUAGE sql IMMUTABLE AS $$
    SELECT n, (n % 100)::int, date '2026-01-01' + ((n / 100) % 90)::int,
           (ARRAY['EUR', 'USD', 'GBP'])[1 + n % 3],
           100 + (n * 7919) % 2000000,
           CASE WHEN (n / 100) % 7 = 0 THEN 'PENDING' ELSE 'SETTLED' END
    FROM generate_series(lo, hi) AS n;
$$;
INSERT INTO trades SELECT * FROM batch(1, 250000);
VACUUM ANALYZE trades;
