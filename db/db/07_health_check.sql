-- ---- booklol · Data health check       MySQL 8.0.16+ · InnoDB · utf8mb4 ----
--  Purpose: detect corrupted data
--  Read-only (SELECT + temporary table); changes no data and can run at any time
--  When: after each write endpoint (loan / return / renew / reserve / buy); before integration testing; before a demo
--  Output: 14 items PASS/FAIL → summary (verdict should be ALL PASS) → status distribution observations
--  FAIL: see the mapping table at the end of the file; ②⑤⑨ are the most common and all point to a missing step in a backend transaction
-- ----------------------------------------------------------------------

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;

DROP TEMPORARY TABLE IF EXISTS health_check;
CREATE TEMPORARY TABLE health_check (
    item VARCHAR(120) NOT NULL COMMENT 'Check item',
    bad  BIGINT       NOT NULL COMMENT 'Bad rows'
) ENGINE=InnoDB;

-- ---- 1. Hard checks: 14 items, all should be 0 ----

-- 1. Business rule ①: at most one open loan per copy
INSERT INTO health_check VALUES ('① Copy has multiple open loans',
    (SELECT COUNT(*) FROM (SELECT copy_id FROM loans
                           WHERE return_date IS NULL
                           GROUP BY copy_id HAVING COUNT(*) > 1) t));

-- 2. Business rule ③: an open loan exists but the copy status is not on_loan
INSERT INTO health_check VALUES ('② Open loan but status is not on_loan',
    (SELECT COUNT(*) FROM copies c
     WHERE c.status <> 'on_loan'
       AND EXISTS (SELECT 1 FROM loans l
                   WHERE l.copy_id = c.copy_id AND l.return_date IS NULL)));

-- 3. Business rule ③: status is on_loan but no open loan exists
INSERT INTO health_check VALUES ('③ Status is on_loan but no open loan',
    (SELECT COUNT(*) FROM copies c
     WHERE c.status = 'on_loan'
       AND NOT EXISTS (SELECT 1 FROM loans l
                       WHERE l.copy_id = c.copy_id AND l.return_date IS NULL)));

-- 4. Business rule ③: a sold copy cannot still be on loan
INSERT INTO health_check VALUES ('④ Sold copy still has an open loan',
    (SELECT COUNT(*) FROM copies c
     WHERE c.status = 'sold'
       AND EXISTS (SELECT 1 FROM loans l
                   WHERE l.copy_id = c.copy_id AND l.return_date IS NULL)));

-- 5. Business rule ②: order total must equal the sum of line items
INSERT INTO health_check VALUES ('⑤ Order total ≠ Σ line items',
    (SELECT COUNT(*) FROM orders o
     LEFT JOIN (SELECT order_id, SUM(unit_price) AS s
                FROM order_items GROUP BY order_id) i ON i.order_id = o.order_id
     WHERE o.total_amount <> COALESCE(i.s, 0)));

-- 6. Paid orders must have line items (typical symptom of a missed insert)
INSERT INTO health_check VALUES ('⑥ Paid order has no line items',
    (SELECT COUNT(*) FROM orders o
     WHERE o.status = 'paid'
       AND NOT EXISTS (SELECT 1 FROM order_items i WHERE i.order_id = o.order_id)));

-- 7. Business rule ④: at most one waiting reservation per member per work
INSERT INTO health_check VALUES ('⑦ Member has multiple waiting reservations for one work',
    (SELECT COUNT(*) FROM (SELECT work_id, member_id FROM reservations
                           WHERE status = 'waiting'
                           GROUP BY work_id, member_id HAVING COUNT(*) > 1) t));

-- 8. Business rule ⑤: at most one review per member per work
INSERT INTO health_check VALUES ('⑧ Member has multiple reviews for one work',
    (SELECT COUNT(*) FROM (SELECT work_id, member_id FROM reviews
                           GROUP BY work_id, member_id HAVING COUNT(*) > 1) t));

-- 9. A sold copy must have status sold (typical symptom of a missed status update)
INSERT INTO health_check VALUES ('⑨ Copy in an order line item is not sold',
    (SELECT COUNT(*) FROM order_items i
     JOIN copies c ON c.copy_id = i.copy_id
     WHERE c.status <> 'sold'));

-- 10. Reverse check: a copy with status sold must trace to an order line item
INSERT INTO health_check VALUES ('⑩ Copy is sold but has no order line item',
    (SELECT COUNT(*) FROM copies c
     WHERE c.status = 'sold'
       AND NOT EXISTS (SELECT 1 FROM order_items i WHERE i.copy_id = c.copy_id)));

-- 11. Return date must not precede loan date
INSERT INTO health_check VALUES ('⑪ Return date before loan date',
    (SELECT COUNT(*) FROM loans
     WHERE return_date IS NOT NULL AND return_date < loan_date));

-- 12. Due date must be later than loan date
INSERT INTO health_check VALUES ('⑫ Due date not later than loan date',
    (SELECT COUNT(*) FROM loans WHERE due_date <= loan_date));

-- 13. Amounts must be non-negative
INSERT INTO health_check VALUES ('⑬ Negative amount exists',
    (SELECT COUNT(*) FROM (
        SELECT list_price AS v FROM editions  WHERE list_price   < 0
        UNION ALL
        SELECT total_amount FROM orders       WHERE total_amount < 0
        UNION ALL
        SELECT unit_price  FROM order_items   WHERE unit_price   < 0
     ) t));

-- 14. Status values must be in the legal set (CHECK enforces this; recheck for bypasses)
INSERT INTO health_check VALUES ('⑭ Illegal copy status value',
    (SELECT COUNT(*) FROM copies
     WHERE status NOT IN ('available','for_sale','on_loan','sold','lost')));

-- ---- 2. Results: PASS / FAIL per item ----
SELECT item                                AS check_item,
       bad                                 AS bad_rows,
       CASE WHEN bad = 0 THEN 'PASS' ELSE 'FAIL' END AS verdict
FROM health_check;

-- ---- 3. Summary: expect checks=14 / failed=0 / ALL PASS ----
SELECT COUNT(*)                            AS checks,
       SUM(bad > 0)                        AS failed,
       CASE WHEN SUM(bad > 0) = 0 THEN 'ALL PASS' ELSE 'HAS FAILURE' END AS verdict
FROM health_check;

-- ---- 4. Observations (not errors; the current shape of the data) ----
SELECT 'copy status' AS item, status AS value, COUNT(*) AS row_count
FROM copies GROUP BY status
UNION ALL
SELECT 'order status', status, COUNT(*) FROM orders GROUP BY status
UNION ALL
SELECT 'reservation status', status, COUNT(*) FROM reservations GROUP BY status
UNION ALL
SELECT 'loans', IF(return_date IS NULL, 'open', 'returned'), COUNT(*) FROM loans
GROUP BY IF(return_date IS NULL, 'open', 'returned')
UNION ALL
SELECT 'overdue', 'open and past due', COUNT(*) FROM loans
WHERE return_date IS NULL AND due_date < CURDATE()
UNION ALL
SELECT 'scale', 'works', COUNT(*) FROM works
UNION ALL
SELECT 'scale', 'copies', COUNT(*) FROM copies
UNION ALL
SELECT 'scale', 'members', COUNT(*) FROM members;

DROP TEMPORARY TABLE IF EXISTS health_check;

-- ---- FAIL mapping ----
--  ② open loan but status is not on_loan   → the loan transaction missed the copies.status update
--  ⑤ order total ≠ Σ line items            → business rule ② broken: checkout did not backfill total_amount
--  ⑥ paid order without line items         → checkout steps out of order, or line items were deleted
--  ⑨ copy in a line item is not sold       → checkout missed the copy status update
--  ①③④⑦⑧⑩                                → unique index bypassed / state machine bypassed / manual data edits
--  ⑪⑫⑬⑭                                  → CHECK bypassed (server < 8.0.16?)
--  The most frequent failures are ②⑤⑨, each a missing step in a backend transaction; check the transaction steps in delivery doc §6.4.
