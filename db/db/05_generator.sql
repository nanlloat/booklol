-- ---- booklol · Data generator   MySQL 8.0.16+ · InnoDB · utf8mb4 ----
--  Warning: run only in a dedicated experiment database, never in the demo database booklol.
--  Prerequisite: 01_schema.sql has been run in the booklol_bench database.
--  Scale: in the same session SET @scale = 'S' / 'M' / 'L' (default S); generates 1k / 10k / 100k works.
--  Validation: the script verifies three invariants at the end (copy status matches open loans, no duplicate
--         open loans, order total = Σ line items); output must be 0 / 0 / 0, otherwise the performance data is invalid.
--  Method: a numbers table tally as the row source plus INSERT ... SELECT batch inserts (a row-by-row loop for
--         1.2M rows takes tens of minutes); tally doubles by self-join (1 → 2 → 4 … → 2^20).
-- ----------------------------------------------------------------------

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;

DROP PROCEDURE IF EXISTS sp_generate_benchmark;
DELIMITER $$
CREATE PROCEDURE sp_generate_benchmark(IN requested_scale VARCHAR(8))
BEGIN
DECLARE tally_width INT DEFAULT 1;
DECLARE tally_target INT;
DECLARE original_fk_checks BOOL DEFAULT @@SESSION.foreign_key_checks;
DECLARE EXIT HANDLER FOR SQLEXCEPTION
BEGIN
    SET SESSION FOREIGN_KEY_CHECKS = original_fk_checks;
    RESIGNAL;
END;

IF DATABASE() <> 'booklol_bench' AND LEFT(DATABASE(), 14) <> 'booklol_bench_' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Select a dedicated booklol_bench or booklol_bench_* schema';
END IF;
IF requested_scale NOT IN ('S', 'M', 'L') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Choose scale S, M or L';
END IF;

-- ---- 1. Scale configuration table (tune the ratios here) ----
CREATE TABLE IF NOT EXISTS gen_config (
    scale              VARCHAR(2)  PRIMARY KEY,
    n_works            INT NOT NULL COMMENT 'Number of works',
    n_members          INT NOT NULL COMMENT 'Number of members',
    editions_per_work  INT NOT NULL COMMENT 'Editions per work',
    copies_per_edition INT NOT NULL COMMENT 'Copies per edition',
    loans_per_copy     INT NOT NULL COMMENT 'Historical loans per copy',
    n_orders           INT NOT NULL COMMENT 'Number of orders',
    n_reservations     INT NOT NULL COMMENT 'Number of reservations',
    review_mod         INT NOT NULL COMMENT 'One review every N works',
    open_loan_mod      INT NOT NULL COMMENT 'One open loan every N copies'
) ENGINE=InnoDB COMMENT='Data generation scale configuration';

INSERT IGNORE INTO gen_config VALUES
    ('S',   1000,   1000, 2, 3, 2,    500,   200, 37, 10),
    ('M',  10000,  10000, 2, 3, 2,   5000,  2000, 37, 10),
    ('L', 100000, 100000, 2, 3, 2,  50000, 20000, 37, 10);

SELECT n_works, n_members, editions_per_work, copies_per_edition,
       loans_per_copy, n_orders, n_reservations, review_mod
INTO @n_works, @n_members, @epw, @cpe, @lpc, @n_orders, @n_res, @rmod
FROM gen_config WHERE scale = requested_scale;

SELECT open_loan_mod INTO @olmod FROM gen_config WHERE scale = requested_scale;

SELECT requested_scale AS scale, @n_works AS works, @n_members AS members,
       @n_works * @epw AS editions, @n_works * @epw * @cpe AS copies,
       @n_works * @epw * @cpe * @lpc AS expected_loans;


-- ---- 2. Clear old data (reverse dependency order, disable foreign key checks first) ----
SET FOREIGN_KEY_CHECKS = 0;
TRUNCATE TABLE reviews;
TRUNCATE TABLE order_items;
TRUNCATE TABLE orders;
TRUNCATE TABLE reservations;
TRUNCATE TABLE loans;
TRUNCATE TABLE work_categories;
TRUNCATE TABLE work_authors;
TRUNCATE TABLE categories;
TRUNCATE TABLE authors;
TRUNCATE TABLE copies;
TRUNCATE TABLE editions;
TRUNCATE TABLE works;
TRUNCATE TABLE members;
SET SESSION FOREIGN_KEY_CHECKS = original_fk_checks;

-- ---- 3. Generation helper: numbers table tally (doubling self-join builds 1..N) ----
CREATE TABLE IF NOT EXISTS tally (n INT PRIMARY KEY) ENGINE=InnoDB COMMENT='Numbers table used as a row source';

SET tally_target = GREATEST(@n_works, @n_members, @n_orders, @n_res);
TRUNCATE TABLE tally;
INSERT INTO tally (n) VALUES (1);
WHILE tally_width < tally_target DO
    INSERT INTO tally (n) SELECT n + tally_width FROM tally;
    SET tally_width = tally_width * 2;
END WHILE;
DELETE FROM tally WHERE n > tally_target;
SELECT COUNT(*) AS tally_rows FROM tally;


-- ---- 4. Reference data: authors / categories / works / editions / members ----
INSERT INTO authors (name, birth_year)
SELECT CONCAT('作者', LPAD(n, 7, '0')), 1900 + (n % 100)
FROM tally WHERE n <= (@n_works DIV 3) + 1;

INSERT INTO categories (name)
SELECT CONCAT('分类', LPAD(n, 3, '0'))
FROM tally WHERE n <= 40;

INSERT INTO works (title, description, language, first_publish_year)
SELECT CONCAT('作品-', LPAD(n, 7, '0')),
       CONCAT('第 ', n, ' 部作品的简介文本，用于验证关键词搜索与全文检索。'),
       ELT(1 + (n % 3), 'zh', 'en', 'other'),
       1900 + (n % 120)
FROM tally WHERE n <= @n_works;

-- 1–2 authors per work (co-authorship): a second author only every 5 works, to exercise author_order
INSERT IGNORE INTO work_authors (work_id, author_id, author_order)
SELECT w.work_id, 1 + (w.work_id % ((@n_works DIV 3) + 1)), 1 FROM works w;

INSERT IGNORE INTO work_authors (work_id, author_id, author_order)
SELECT w.work_id, 1 + ((w.work_id * 3 + 7) % ((@n_works DIV 3) + 1)), 2
FROM works w WHERE w.work_id % 5 = 0;

-- 1–2 categories per work
INSERT IGNORE INTO work_categories (work_id, category_id)
SELECT w.work_id, 1 + (w.work_id % 40) FROM works w;

INSERT IGNORE INTO work_categories (work_id, category_id)
SELECT w.work_id, 1 + ((w.work_id * 7 + 3) % 40) FROM works w WHERE w.work_id % 3 = 0;

-- Editions: @epw per work, ISBN built from work_id so it stays unique
INSERT INTO editions (work_id, isbn, publisher, publish_date, list_price, format)
SELECT w.work_id,
       CONCAT('978', LPAD(w.work_id * 10 + k.n, 10, '0')),
       CONCAT('出版社', LPAD(1 + (w.work_id % 50), 2, '0')),
       DATE_ADD(DATE '2000-01-01', INTERVAL (w.work_id * 3 % 9000) DAY),
       ROUND(15 + (w.work_id % 200) + 0.90, 2),
       IF(k.n = 1, 'paperback', 'hardcover')
FROM works w
JOIN tally k ON k.n <= @epw
ORDER BY w.work_id, k.n;

-- Members: one in 50 is a clerk
INSERT INTO members (username, password_hash, email, display_name, role, joined_at)
SELECT CONCAT('user_', LPAD(n, 8, '0')),
       REPEAT('x', 60),
       CONCAT('user', n, '@example.com'),
       CONCAT('读者', LPAD(n, 6, '0')),
       IF(n % 50 = 0, 'clerk', 'reader'),
       DATE_SUB(CURDATE(), INTERVAL (n % 1000) DAY)
FROM tally WHERE n <= @n_members;


-- ---- 5. Copies: @cpe per edition; start as available, then split off for_sale / lost ----
INSERT INTO copies (edition_id, barcode, copy_condition, status, acquired_at)
SELECT e.edition_id,
       CONCAT('BC', LPAD(e.edition_id * 10 + k.n, 14, '0')),
       ELT(1 + ((e.edition_id + k.n) % 3), 'new', 'good', 'fair'),
       'available',
       DATE_SUB(CURDATE(), INTERVAL (e.edition_id % 900) DAY)
FROM editions e
JOIN tally k ON k.n <= @cpe
ORDER BY e.edition_id, k.n;

-- One copy in seven becomes for_sale (sold later)
UPDATE copies SET status = 'for_sale' WHERE status = 'available' AND copy_id % 7 = 0;
-- A very small number are marked lost
UPDATE copies SET status = 'lost'     WHERE status = 'available' AND copy_id % 997 = 0;

SELECT status AS copy_status, COUNT(*) AS copies FROM copies GROUP BY status ORDER BY copies DESC;


-- ---- 6. Loans: historical loans (returned, the majority) + open loans (one per @olmod copies) ----

-- 6.1 Historical loans (return_date not NULL, so rule ① does not dedupe them; a copy may have many)
INSERT INTO loans (copy_id, member_id, loan_date, due_date, return_date, renew_count)
SELECT x.copy_id,
       x.member_id,
       x.loan_date,
       DATE_ADD(x.loan_date, INTERVAL 30 DAY),                 -- due = loan + 30 days
       DATE_ADD(x.loan_date, INTERVAL x.keep_days DAY),        -- actual return (before today)
       x.renew
FROM (
    SELECT c.copy_id,
           1 + ((c.copy_id * 7 + t.n * 13) % @n_members)                        AS member_id,
           DATE_SUB(CURDATE(), INTERVAL (40 + ((c.copy_id * 3 + t.n * 17) % 700)) DAY) AS loan_date,
           5 + ((c.copy_id + t.n * 7) % 25)                                     AS keep_days,
           (c.copy_id + t.n) % 3                                                AS renew
    FROM copies c
    JOIN tally t ON t.n <= @lpc
    WHERE c.status <> 'sold'                                     -- sold copies have no loan history
) x;

-- 6.2 Open loans: pick one available copy every @olmod copies, so each copy has at most one (rule ①)
--     loan_date is 1–60 days ago and due = loan + 30 days, so loans older than 30 days are overdue
INSERT INTO loans (copy_id, member_id, loan_date, due_date, return_date, renew_count)
SELECT x.copy_id,
       x.member_id,
       x.loan_date,
       DATE_ADD(x.loan_date, INTERVAL 30 DAY),
       NULL,
       0
FROM (
    SELECT c.copy_id,
           1 + ((c.copy_id * 11) % @n_members)                      AS member_id,
           DATE_SUB(CURDATE(), INTERVAL (1 + (c.copy_id % 60)) DAY) AS loan_date
    FROM copies c
    WHERE c.status = 'available'
      AND c.copy_id % @olmod = 0
) x;

-- 6.3 Sync copy status: copies with an open loan become on_loan (business rule ③)
UPDATE copies
SET status = 'on_loan'
WHERE status = 'available'
  AND copy_id IN (SELECT copy_id FROM loans WHERE return_date IS NULL);


-- ---- 7. Reservations (business rule ④: at most one waiting per member per work) ----
INSERT IGNORE INTO reservations (work_id, member_id, reserved_at, status)
SELECT w.work_id,
       1 + ((w.work_id * 13) % @n_members),
       DATE_SUB(NOW(), INTERVAL (w.work_id % 720) HOUR),
       'waiting'
FROM works w
-- pick 1 work every (@n_works DIV @n_res) works, so the total is about @n_res
WHERE w.work_id % GREATEST(1, @n_works DIV @n_res) = 0;

-- Add a small batch of converted historical reservations (excluded from rule ④ dedupe)
INSERT INTO reservations (work_id, member_id, reserved_at, status)
SELECT w.work_id, 1 + ((w.work_id * 29) % @n_members),
       DATE_SUB(NOW(), INTERVAL (1000 + (w.work_id % 5000)) HOUR), 'converted'
FROM works w
WHERE w.work_id % 97 = 0;


-- ---- 8. Orders: sell the for_sale copies (business rule ②: total = Σ line items) ----
-- 8.1 Create orders (status paid first, total_amount backfilled later)
--     member assignment uses (t.n - 1) % @n_members so member 1 also has orders (otherwise Q5 returns 0 rows)
INSERT INTO orders (member_id, status, total_amount, created_at, paid_at)
SELECT 1 + ((t.n - 1) % @n_members),
       'paid',
       0.00,
       DATE_SUB(NOW(), INTERVAL (1 + (t.n % 365)) DAY),
       DATE_SUB(NOW(), INTERVAL (1 + (t.n % 365)) DAY)
FROM tally t WHERE t.n <= @n_orders;

-- 8.2 Line items: assign about two thirds of the for_sale copies to orders; the rest stay in stock.
INSERT INTO order_items (order_id, copy_id, unit_price)
SELECT 1 + (c.copy_id % @n_orders), c.copy_id, e.list_price
FROM copies c
JOIN editions e ON e.edition_id = c.edition_id
WHERE c.status = 'for_sale' AND c.copy_id % 3 <> 0;

-- 8.3 Backfill order total = Σ line items (business rule ②)
UPDATE orders o
SET o.total_amount = COALESCE(
        (SELECT SUM(oi.unit_price) FROM order_items oi WHERE oi.order_id = o.order_id), 0);

-- 8.4 Orders without line items become pending (paid_at must be NULL or ck_orders_paid_at fails)
UPDATE orders
SET status = 'pending', paid_at = NULL
WHERE order_id NOT IN (SELECT order_id FROM order_items);

-- 8.5 Copies that were sold become sold
UPDATE copies
SET status = 'sold'
WHERE copy_id IN (SELECT copy_id FROM order_items);


-- ---- 9. Reviews (business rule ⑤: at most one per member per work) ----
INSERT IGNORE INTO reviews (work_id, member_id, rating, comment, created_at)
SELECT w.work_id,
       1 + ((w.work_id * 17) % @n_members),
       1 + ((w.work_id * 7) % 5),
       CONCAT('自动生成的评论 #', w.work_id),
       DATE_SUB(NOW(), INTERVAL (w.work_id % 500) DAY)
FROM works w
WHERE w.work_id % @rmod = 0;


-- ---- 10. Wrap-up: refresh statistics + three consistency checks + row count report ----
-- ANALYZE is required after bulk inserts, otherwise optimizer row estimates are wrong and EXPLAIN numbers are unreliable
ANALYZE TABLE works, editions, copies, members, authors, categories,
              work_authors, work_categories, loans, reservations,
              orders, order_items, reviews;

-- Check 1: business rule ③ copy status ⇔ open loans (expected 0)
SELECT 'Rule ③ status does not match loans' AS check_item, COUNT(*) AS bad_rows
FROM copies c
LEFT JOIN (SELECT copy_id, COUNT(*) AS open_cnt FROM loans
           WHERE return_date IS NULL GROUP BY copy_id) l ON l.copy_id = c.copy_id
WHERE (COALESCE(l.open_cnt, 0) > 0 AND c.status <> 'on_loan')
   OR (COALESCE(l.open_cnt, 0) = 0 AND c.status  = 'on_loan')

UNION ALL
-- Check 2: business rule ① copy with multiple open loans (expected 0; the unique index makes this impossible)
SELECT 'Rule ① copy has multiple open loans', COUNT(*) FROM (
    SELECT copy_id FROM loans WHERE return_date IS NULL
    GROUP BY copy_id HAVING COUNT(*) > 1) x

UNION ALL
-- Check 3: business rule ② order total ≠ Σ line items (expected 0)
SELECT 'Rule ② order total does not match line items', COUNT(*) FROM orders o
LEFT JOIN (SELECT order_id, SUM(unit_price) AS s FROM order_items
           GROUP BY order_id) i ON i.order_id = o.order_id
WHERE o.total_amount <> COALESCE(i.s, 0);

-- Row count report (the "experiment scale" column in report §6 takes these numbers)
SELECT 'works'         AS table_name, COUNT(*) AS row_count FROM works
UNION ALL SELECT 'editions',        COUNT(*) FROM editions
UNION ALL SELECT 'copies',          COUNT(*) FROM copies
UNION ALL SELECT 'members',         COUNT(*) FROM members
UNION ALL SELECT 'authors',         COUNT(*) FROM authors
UNION ALL SELECT 'categories',      COUNT(*) FROM categories
UNION ALL SELECT 'work_authors',    COUNT(*) FROM work_authors
UNION ALL SELECT 'work_categories', COUNT(*) FROM work_categories
UNION ALL SELECT 'loans_total',     COUNT(*) FROM loans
UNION ALL SELECT 'loans_open',      COUNT(*) FROM loans WHERE return_date IS NULL
UNION ALL SELECT 'loans_overdue',   COUNT(*) FROM loans
                                    WHERE return_date IS NULL AND due_date < CURDATE()
UNION ALL SELECT 'reservations',    COUNT(*) FROM reservations
UNION ALL SELECT 'orders',          COUNT(*) FROM orders
UNION ALL SELECT 'order_items',     COUNT(*) FROM order_items
UNION ALL SELECT 'reviews',         COUNT(*) FROM reviews;

END$$
DELIMITER ;
CALL sp_generate_benchmark(COALESCE(@scale, 'S'));
DROP PROCEDURE sp_generate_benchmark;
