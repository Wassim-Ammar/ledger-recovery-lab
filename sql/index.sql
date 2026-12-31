CREATE INDEX pending_by_book_date ON trades(book_id, settle_on, currency)
    INCLUDE (cents) WHERE status = 'PENDING';
ANALYZE trades;
