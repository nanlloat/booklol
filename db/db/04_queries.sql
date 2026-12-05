-- ---- booklol · 8 example queries         MySQL 8.0.16+ · InnoDB · utf8mb4 ----
-- ----------------------------------------------------------------------

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;

-- Query parameters (change these to switch scenarios; no need to edit the SQL)
SET @kw     = 'The Left Hand of Darkness';  -- Q1 search keyword
SET @cat    = 'Computing'; -- Q2 category
SET @pmin   = 0;           -- Q2 minimum price
SET @pmax   = 100;         -- Q2 maximum price
SET @work   = 1;           -- Q3 work id (1 = The Left Hand of Darkness)
SET @me     = 'alice';     -- Q5 my orders
SET @minrev = 2;           -- Q8 minimum review count to include


-- Q1  Search: keyword matches title / description / author, with rating and price
-- Scenario: home page search box | Topics: multi-table join + LIKE + aggregation (W4) | Reference: §5 example query | Index: idx_works_title (prefix only, see §6)
SELECT w.work_id,
       w.title,
       w.language,
       w.first_publish_year,
       GROUP_CONCAT(DISTINCT a.name ORDER BY a.name SEPARATOR ' / ') AS authors,
       ROUND(AVG(r.rating), 2)      AS avg_rating,
       COUNT(DISTINCT r.review_id)  AS review_cnt,
       MIN(e.list_price)            AS min_price,
       MIN(e.cover_url)             AS cover_url     -- any cover when several editions exist (NULLs are ignored)
FROM works w
LEFT JOIN work_authors wa ON wa.work_id = w.work_id
LEFT JOIN authors      a  ON a.author_id = wa.author_id
LEFT JOIN editions     e  ON e.work_id  = w.work_id
LEFT JOIN reviews      r  ON r.work_id  = w.work_id
WHERE w.title       LIKE CONCAT('%', @kw, '%')
   OR w.description LIKE CONCAT('%', @kw, '%')
   OR EXISTS (SELECT 1
              FROM work_authors wa2
              JOIN authors a2 ON a2.author_id = wa2.author_id
              WHERE wa2.work_id = w.work_id
                AND a2.name LIKE CONCAT('%', @kw, '%'))
GROUP BY w.work_id, w.title, w.language, w.first_publish_year
ORDER BY w.first_publish_year DESC
LIMIT 20;

-- After initialization: The Left Hand of Darkness | Ursula K. Le Guin | avg_rating=4.50 | review_cnt=2 | min_price=35.00
-- Note: authors uses DISTINCT because joining editions / reviews multiplies author rows;
--       in GROUP_CONCAT(DISTINCT x ORDER BY y) the ORDER BY may only reference the DISTINCT expression, hence ORDER BY a.name.


-- Q2  Filter: category + price range + at least one loanable or sellable copy
-- Scenario: category page filter | Topics: multiple predicates + EXISTS semi-join | Reference: §5 / §6
-- Index: idx_work_categories_cat + idx_copies_edition_status
SELECT w.work_id,
       w.title,
       MIN(e.list_price)      AS min_price,
       COUNT(DISTINCT e.edition_id) AS edition_cnt
FROM works w
JOIN work_categories wc ON wc.work_id = w.work_id
JOIN categories      ct ON ct.category_id = wc.category_id
JOIN editions        e  ON e.work_id = w.work_id
WHERE ct.name = @cat
  AND e.list_price BETWEEN @pmin AND @pmax
  AND EXISTS (SELECT 1
              FROM copies c
              WHERE c.edition_id = e.edition_id
                AND c.status IN ('available','for_sale'))
GROUP BY w.work_id, w.title
ORDER BY min_price;

-- After initialization: Clean Code (59.00) and Structure and Interpretation of Computer Programs (79.00) both qualify.
-- Designing Data-Intensive Applications is in Computing but priced at 128, above @pmax=100.
-- Note: EXISTS is a semi-join: it only tests whether a qualifying copy exists and does not multiply copy rows into the result.
--       A JOIN copies would return one row per copy, so a book with two available copies would appear twice.


-- Q3  Copies currently on shelf for one work (two formulations plus a consistency check)
-- Scenario: detail page available copies | Topics: anti-join / redundant column | Reference: §5 example query

-- ---- Formulation A (fast path): read the redundant copies.status column ----
SELECT c.copy_id, c.barcode, c.copy_condition, c.status,
       e.isbn, e.list_price
FROM copies c
JOIN editions e ON e.edition_id = c.edition_id
WHERE e.work_id = @work
  AND c.status = 'available';

-- ---- Formulation B ("pure"): derive availability from loan records with an anti-join ----
SELECT c.copy_id, c.barcode
FROM copies c
JOIN editions e ON e.edition_id = c.edition_id
WHERE e.work_id = @work
  AND NOT EXISTS (SELECT 1 FROM loans l
                  WHERE l.copy_id = c.copy_id AND l.return_date IS NULL);

-- ---- Consistency check: copy loan status matches open loans ----
-- Invariant: an open loan exists ⇔ copies.status = 'on_loan'
-- Expected: 0 rows. Any row means the redundant column and the loan records have diverged, the most serious class of data error.
SELECT c.copy_id, c.barcode, c.status,
       IF(COALESCE(l.open_cnt, 0) > 0, 'open loan', 'no open loan') AS loan_state,
       'status does not match loan records' AS problem
FROM copies c
LEFT JOIN (SELECT copy_id, COUNT(*) AS open_cnt
           FROM loans WHERE return_date IS NULL
           GROUP BY copy_id) l ON l.copy_id = c.copy_id
WHERE (COALESCE(l.open_cnt, 0) > 0 AND c.status <> 'on_loan')
   OR (COALESCE(l.open_cnt, 0) = 0 AND c.status  = 'on_loan');

-- After initialization The Left Hand of Darkness has two loanable copies. Formulation A returns CP-0002 and CP-0003.
-- Formulation B finds copies without an open loan, so it also returns the sellable CP-0004. The consistency check should return 0 rows.


-- Q4  Reservation queue: who is waiting for a work, in what position, for how long
-- Scenario: detail page queue | Topics: ROW_NUMBER window function | Reference: §5
-- Index: idx_reservations_queue (work_id, reserved_at)
SELECT w.title,
       ROW_NUMBER() OVER (PARTITION BY r.work_id ORDER BY r.reserved_at) AS queue_pos,
       m.display_name,
       r.reserved_at,
       TIMESTAMPDIFF(HOUR, r.reserved_at, NOW()) AS waiting_hours
FROM reservations r
JOIN works   w ON w.work_id   = r.work_id
JOIN members m ON m.member_id = r.member_id
WHERE r.status = 'waiting'
ORDER BY w.title, queue_pos;

-- After initialization there are 13 waiting reservations. Dave is first and Bob second in the queue for The Left Hand of Darkness; Carol is first for The Hobbit.
-- Note: ROW_NUMBER is a window function (MySQL 8.0+). On 5.7 it would need user variables,
--       one reason this project requires MySQL >= 8.0.


-- Q5  My orders: order history + item count + line item sum (also checks business rule ②)
-- Scenario: "My orders" page | Topics: join + aggregation + GROUP BY (W4) + transaction invariant (W12) | Reference: §5 example query | Index: idx_orders_member (member_id, created_at)
SELECT o.order_id,
       o.status,
       o.created_at,
       o.total_amount,
       COUNT(oi.copy_id)  AS item_cnt,
       SUM(oi.unit_price) AS items_sum,
       IF(COALESCE(SUM(oi.unit_price), 0) = o.total_amount, 'match', 'mismatch') AS total_check
FROM orders o
JOIN members m ON m.member_id = o.member_id
LEFT JOIN order_items oi ON oi.order_id = o.order_id
WHERE m.username = @me
GROUP BY o.order_id, o.status, o.created_at, o.total_amount
ORDER BY o.created_at DESC;

-- Expected: @me='alice' → 1 row: paid, 2 items, total_amount = 118.00 = items_sum, total_check='match'
-- Note: total_check is an online check of business rule ②; every view of the order list verifies total = Σ line items.
--       It also shows why total_amount is worth keeping: the list page does not aggregate line items every time.


-- Q6  Overdue list (clerk)
-- Scenario: clerk dashboard to-do | Topics: derived predicate + date arithmetic + multi-table join | Reference: §5 + §6 experiment + video demo
-- Index: idx_loans_overdue (return_date, due_date)
SELECT m.display_name,
       m.email,
       w.title,
       e.isbn,
       c.barcode,
       l.loan_date,
       l.due_date,
       DATEDIFF(CURDATE(), l.due_date)               AS overdue_days
FROM loans l
JOIN copies   c ON c.copy_id   = l.copy_id
JOIN editions e ON e.edition_id = c.edition_id
JOIN works    w ON w.work_id   = e.work_id
JOIN members  m ON m.member_id = l.member_id
WHERE l.return_date IS NULL
  AND l.due_date < CURDATE()
ORDER BY overdue_days DESC;

-- On seed day there should be 18 overdue loans; Alice's copy of The Left Hand of Darkness (CP-0001) is 10 days overdue.
-- Note: overdue_days is the derived attribute from the ER diagram, computed from due_date and the query date.


-- Q7  Top loans: which books were most in demand in the last 30 days
-- Scenario: clerk "popular" list | Topics: range filter + aggregation + sort + LIMIT (W4) | Reference: §5 example query | Index: idx_loans_loan_date
SELECT w.work_id,
       w.title,
       COUNT(*) AS borrow_cnt
FROM loans l
JOIN copies   c ON c.copy_id   = l.copy_id
JOIN editions e ON e.edition_id = c.edition_id
JOIN works    w ON w.work_id   = e.work_id
WHERE l.loan_date >= DATE_SUB(CURDATE(), INTERVAL 30 DAY)
GROUP BY w.work_id, w.title
ORDER BY borrow_cnt DESC, w.title
LIMIT 10;

-- On seed day A Wizard of Earthsea has two loans in the last 30 days (CP-0005 and CP-0007).
-- The ranking also includes extended demo records and returns only the 10 works with the most loans.


-- Q8  Category average rating: only categories with enough reviews
-- Scenario: category page "reputation" list | Topics: multi-table join + aggregation + HAVING (W4) | Reference: §5 example query | Index: uq_reviews_work_member
SELECT ct.name                     AS category,
       COUNT(DISTINCT w.work_id)   AS works_with_reviews,
       COUNT(*)                    AS review_cnt,
       ROUND(AVG(r.rating), 2)     AS avg_rating
FROM reviews r
JOIN works           w  ON w.work_id  = r.work_id
JOIN work_categories wc ON wc.work_id = w.work_id
JOIN categories      ct ON ct.category_id = wc.category_id
GROUP BY ct.name
HAVING review_cnt >= @minrev
ORDER BY avg_rating DESC, review_cnt DESC;

-- Note: HAVING filters after grouping and depends on COUNT, so it cannot go in WHERE; MySQL allows HAVING to reference SELECT aliases.
-- The Hobbit belongs to both Fantasy and Young Readers, so each of its reviews counts once in each category.


-- ---- §6 Execution plan demo ----
--  ① Inspect a plan with EXPLAIN <query>; watch the type / key / rows columns.
--     type: ALL full scan / range range scan / ref equality / eq_ref unique equality; key NULL means no index was used.
--  ② 06_benchmark.sql compares EXPLAIN ANALYZE plans for the same overdue query in a separate experiment database.
--     The comparison statement skips idx_loans_overdue with IGNORE INDEX, keeping the index definition and data identical.
--  ③ Compare prefix and infix match plans:
--       EXPLAIN SELECT work_id FROM works WHERE title LIKE 'The Left Hand%';
--       EXPLAIN SELECT work_id FROM works WHERE title LIKE '%The Left Hand%';
--     A B-tree can build an index range for a prefix. A leading wildcard cannot, so the query may still scan the covering index.
