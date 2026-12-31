-- An interrupted batch either commits in full or rolls back.
BEGIN;
CREATE TEMP TABLE inbox (LIKE trades INCLUDING ALL) ON COMMIT DROP;
\copy inbox FROM PSTDIN WITH (FORMAT csv)
DO $$
BEGIN
    IF EXISTS (
        SELECT FROM inbox i JOIN trades t USING (trade_id)
        WHERE i IS DISTINCT FROM t
    ) THEN
        RAISE EXCEPTION 'Conflicting payload for an existing trade ID';
    END IF;
END;
$$;
INSERT INTO trades SELECT * FROM inbox ON CONFLICT (trade_id) DO NOTHING;
COMMIT;
