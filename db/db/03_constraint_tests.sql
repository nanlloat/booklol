
-- ---- booklol · Constraint tests      MySQL 8.0.16+ · InnoDB · utf8mb4 ----
-- ----------------------------------------------------------------------

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;

-- ---- Result log table (temporary: dropped at session end) ----
DROP TEMPORARY TABLE IF EXISTS test_log;
CREATE TEMPORARY TABLE test_log (
    no     INT          NOT NULL,
    name   VARCHAR(120) NOT NULL,
    ok     TINYINT      NOT NULL,   -- 1 = PASS, 0 = FAIL
    detail VARCHAR(200) NOT NULL
) ENGINE=InnoDB;

-- ---- Test procedures: create all of them first (DDL commits implicitly, so this runs outside a transaction) ----
DROP PROCEDURE IF EXISTS t01_open_loan;
DROP PROCEDURE IF EXISTS t02_waiting_reservation;
DROP PROCEDURE IF EXISTS t03_dup_review;
DROP PROCEDURE IF EXISTS t04_bad_status;
DROP PROCEDURE IF EXISTS t05_bad_period;
DROP PROCEDURE IF EXISTS t06_negative_price;
DROP PROCEDURE IF EXISTS t07_bad_rating;
DROP PROCEDURE IF EXISTS t08_paid_without_time;
DROP PROCEDURE IF EXISTS t09_dup_isbn;
DROP PROCEDURE IF EXISTS t10_delete_referenced_copy;
DROP PROCEDURE IF EXISTS t11_renew_over_limit;
DROP PROCEDURE IF EXISTS t12_reborrow_after_return;

DELIMITER $$

-- Test 1 — business rule ①: at most one open loan per copy
CREATE PROCEDURE t01_open_loan()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO loans (copy_id, member_id, loan_date, due_date)
    SELECT c.copy_id, m.member_id, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 30 DAY)
    FROM copies c, members m
    WHERE c.barcode = 'TEST-CP-0001' AND m.username = 't_reader2';

    INSERT INTO test_log VALUES (1, 'Rule ① at most one open loan per copy',
        IF(v_code = 1062, 1, 0),
        CASE WHEN v_code = 1062 THEN 'Second open loan rejected (1062 duplicate key)'
             WHEN v_code = 0    THEN 'Insert unexpectedly succeeded: rule ① not enforced'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 2 — business rule ④: at most one waiting reservation per member per work
CREATE PROCEDURE t02_waiting_reservation()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO reservations (work_id, member_id)
    SELECT w.work_id, m.member_id FROM works w, members m
    WHERE w.title = '测试用书' AND m.username = 't_reader';

    INSERT INTO test_log VALUES (2, 'Rule ④ at most one waiting reservation per member per work',
        IF(v_code = 1062, 1, 0),
        CASE WHEN v_code = 1062 THEN 'Second waiting reservation rejected (1062 duplicate key)'
             WHEN v_code = 0    THEN 'Insert unexpectedly succeeded: rule ④ not enforced'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 3 — business rule ⑤: at most one review per member per work
CREATE PROCEDURE t03_dup_review()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO reviews (work_id, member_id, rating)
    SELECT w.work_id, m.member_id, 4 FROM works w, members m
    WHERE w.title = '测试用书' AND m.username = 't_reader';

    INSERT INTO test_log VALUES (3, 'Rule ⑤ at most one review per member per work',
        IF(v_code = 1062, 1, 0),
        CASE WHEN v_code = 1062 THEN 'Second review rejected (1062 duplicate key)'
             WHEN v_code = 0    THEN 'Insert unexpectedly succeeded: rule ⑤ not enforced'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 4 — illegal copy status value (value domain of business rule ③)
CREATE PROCEDURE t04_bad_status()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO copies (edition_id, barcode, status, acquired_at)
    SELECT edition_id, 'TEST-CP-0003', 'unknown', CURDATE()
    FROM editions WHERE isbn = 'TEST-ISBN-0001';

    INSERT INTO test_log VALUES (4, 'Copy status domain: only five legal values',
        IF(v_code = 3819, 1, 0),
        CASE WHEN v_code = 3819 THEN 'Illegal status rejected (3819 CHECK violation)'
             WHEN v_code = 0    THEN 'Illegal status unexpectedly accepted (MySQL < 8.0.16?)'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 5 — illegal loan period: due_date must be later than loan_date
CREATE PROCEDURE t05_bad_period()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE v_rows INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO loans (copy_id, member_id, loan_date, due_date)
    SELECT c.copy_id, m.member_id, CURDATE(), CURDATE()
    FROM copies c, members m
    WHERE c.barcode = 'TEST-CP-0002' AND m.username = 't_reader';
    SET v_rows = ROW_COUNT();   -- Distinguishes "0 rows inserted (missing fixture)" from "row actually inserted"

    INSERT INTO test_log VALUES (5, 'Loan period: due_date must be later than loan_date',
        IF(v_code = 3819, 1, 0),
        CASE WHEN v_code = 3819 THEN 'Illegal loan period rejected (3819 CHECK violation)'
             WHEN v_code = 0 AND v_rows = 0 THEN 'Invalid test: 0 rows inserted (fixture copy TEST-CP-0002 missing?)'
             WHEN v_code = 0    THEN 'due_date = loan_date unexpectedly accepted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 6 — amounts must be non-negative
CREATE PROCEDURE t06_negative_price()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO editions (work_id, isbn, list_price)
    SELECT work_id, 'TEST-ISBN-0002', -1.00 FROM works WHERE title = '测试用书';

    INSERT INTO test_log VALUES (6, 'Amount: list_price must be non-negative (DECIMAL, not FLOAT)',
        IF(v_code = 3819, 1, 0),
        CASE WHEN v_code = 3819 THEN 'Negative price rejected (3819 CHECK violation)'
             WHEN v_code = 0    THEN 'Negative price unexpectedly accepted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 7 — rating out of range (6)
CREATE PROCEDURE t07_bad_rating()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO reviews (work_id, member_id, rating)
    SELECT w.work_id, m.member_id, 6 FROM works w, members m
    WHERE w.title = '测试用书' AND m.username = 't_reader2';

    INSERT INTO test_log VALUES (7, 'Rating domain: 1–5',
        IF(v_code = 3819, 1, 0),
        CASE WHEN v_code = 3819 THEN 'Out-of-range rating rejected (3819 CHECK violation)'
             WHEN v_code = 0    THEN 'Rating 6 unexpectedly accepted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 8 — order status contradicts payment time
CREATE PROCEDURE t08_paid_without_time()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO orders (member_id, status, total_amount, paid_at)
    SELECT member_id, 'paid', 10.00, NULL FROM members WHERE username = 't_reader2';

    INSERT INTO test_log VALUES (8, 'Order: paid_at must not be NULL when status is paid',
        IF(v_code = 3819, 1, 0),
        CASE WHEN v_code = 3819 THEN 'Contradictory order rejected (3819 CHECK violation)'
             WHEN v_code = 0    THEN 'status=paid with NULL paid_at unexpectedly accepted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 9 — duplicate ISBN
CREATE PROCEDURE t09_dup_isbn()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    INSERT INTO editions (work_id, isbn, list_price)
    SELECT work_id, 'TEST-ISBN-0001', 60.00 FROM works WHERE title = '测试用书';

    INSERT INTO test_log VALUES (9, 'Edition: ISBN is globally unique',
        IF(v_code = 1062, 1, 0),
        CASE WHEN v_code = 1062 THEN 'Duplicate ISBN rejected (1062 duplicate key)'
             WHEN v_code = 0    THEN 'Duplicate ISBN unexpectedly accepted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 10 — delete a copy that still has loan history (foreign key protection)
CREATE PROCEDURE t10_delete_referenced_copy()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    DELETE FROM copies WHERE barcode = 'TEST-CP-0001';

    INSERT INTO test_log VALUES (10, 'Copy: deletion blocked while loan history exists (preserves history)',
        IF(v_code = 1451, 1, 0),
        CASE WHEN v_code = 1451 THEN 'Blocked by foreign key (1451 foreign key prevents delete)'
             WHEN v_code = 0    THEN 'Deleted a copy with loan records: history corrupted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 11 — renew count out of range
CREATE PROCEDURE t11_renew_over_limit()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    UPDATE loans SET renew_count = 3
    WHERE copy_id = (SELECT copy_id FROM copies WHERE barcode = 'TEST-CP-0001')
      AND return_date IS NULL;

    INSERT INTO test_log VALUES (11, 'Renew: maximum 2 times',
        IF(v_code = 3819, 1, 0),
        CASE WHEN v_code = 3819 THEN 'Out-of-range renew count rejected (3819 CHECK violation)'
             WHEN v_code = 0    THEN 'Renew count 3 unexpectedly accepted'
             ELSE CONCAT('Rejected for an unexpected reason, error ', v_code) END);
END$$

-- Test 12 (negative control) — after a return, the same copy must be loanable again
-- Guards against an over-strict constraint: the open-loan unique index must only cover open rows
CREATE PROCEDURE t12_reborrow_after_return()
BEGIN
    DECLARE v_code INT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        GET DIAGNOSTICS CONDITION 1 v_code = MYSQL_ERRNO;

    UPDATE loans SET return_date = CURDATE()
    WHERE copy_id = (SELECT copy_id FROM copies WHERE barcode = 'TEST-CP-0001')
      AND return_date IS NULL;
    UPDATE copies SET status = 'available' WHERE barcode = 'TEST-CP-0001';

    INSERT INTO loans (copy_id, member_id, loan_date, due_date)
    SELECT c.copy_id, m.member_id, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 30 DAY)
    FROM copies c, members m
    WHERE c.barcode = 'TEST-CP-0001' AND m.username = 't_reader2';

    INSERT INTO test_log VALUES (12, 'Negative control: the same copy can be loaned again after return',
        IF(v_code = 0, 1, 0),
        CASE WHEN v_code = 0    THEN 'Re-loan succeeded after return: the unique index covers open rows only'
             ELSE CONCAT('Still rejected after return (constraint too strict), error ', v_code) END);
END$$

DELIMITER ;

-- ---- Run: fixtures + 12 tests (all inside a transaction, rolled back at the end) ----
START TRANSACTION;

-- ---- Fixtures: one test work + one open loan + one waiting reservation + one review + one paid order ----
INSERT INTO works (title, language) VALUES ('测试用书', 'zh');

INSERT INTO editions (work_id, isbn, list_price)
SELECT work_id, 'TEST-ISBN-0001', 50.00 FROM works WHERE title = '测试用书';

INSERT INTO copies (edition_id, barcode, acquired_at)
SELECT edition_id, 'TEST-CP-0001', CURDATE()
FROM editions WHERE isbn = 'TEST-ISBN-0001';

-- Second copy: no loan attached. Test 5 needs an existing copy with no open loan to exercise ck_loans_period;
-- with TEST-CP-0001 it would hit the rule ① unique index (1062) first, so the error would not be 3819.
INSERT INTO copies (edition_id, barcode, acquired_at)
SELECT edition_id, 'TEST-CP-0002', CURDATE()
FROM editions WHERE isbn = 'TEST-ISBN-0001';

INSERT INTO members (username, password_hash, display_name, role, joined_at) VALUES
    ('t_reader',  'x', '测试读者',   'reader', CURDATE()),
    ('t_reader2', 'x', '测试读者二', 'reader', CURDATE());

INSERT INTO loans (copy_id, member_id, loan_date, due_date)
SELECT c.copy_id, m.member_id,
       DATE_SUB(CURDATE(), INTERVAL 10 DAY), DATE_ADD(CURDATE(), INTERVAL 20 DAY)
FROM copies c, members m
WHERE c.barcode = 'TEST-CP-0001' AND m.username = 't_reader';

UPDATE copies SET status = 'on_loan' WHERE barcode = 'TEST-CP-0001';

INSERT INTO reservations (work_id, member_id)
SELECT w.work_id, m.member_id FROM works w, members m
WHERE w.title = '测试用书' AND m.username = 't_reader';

INSERT INTO reviews (work_id, member_id, rating)
SELECT w.work_id, m.member_id, 5 FROM works w, members m
WHERE w.title = '测试用书' AND m.username = 't_reader';

INSERT INTO orders (member_id, status, total_amount, paid_at)
SELECT member_id, 'paid', 50.00, NOW() FROM members WHERE username = 't_reader';

-- ---- Fixture self-check ----
-- A missing fixture makes the following INSERT ... SELECT insert 0 rows, raise no error, and produce a false
-- "constraint not enforced" result. This row must show "5 present / 5 expected / OK".
SELECT 'fixture_check' AS check_item, SUM(v) AS present, 5 AS expected,
       IF(SUM(v) = 5, 'OK', 'Fixture missing; later tests will be invalid') AS verdict
FROM (
    SELECT (SELECT COUNT(*) FROM copies  WHERE barcode  = 'TEST-CP-0001') AS v
    UNION ALL SELECT (SELECT COUNT(*) FROM copies  WHERE barcode  = 'TEST-CP-0002')
    UNION ALL SELECT (SELECT COUNT(*) FROM works   WHERE title    = '测试用书')
    UNION ALL SELECT (SELECT COUNT(*) FROM members WHERE username = 't_reader')
    UNION ALL SELECT (SELECT COUNT(*) FROM members WHERE username = 't_reader2')
) x;

-- ---- Run tests ----
CALL t01_open_loan();
CALL t02_waiting_reservation();
CALL t03_dup_review();
CALL t04_bad_status();
CALL t05_bad_period();
CALL t06_negative_price();
CALL t07_bad_rating();
CALL t08_paid_without_time();
CALL t09_dup_isbn();
CALL t10_delete_referenced_copy();
CALL t11_renew_over_limit();
CALL t12_reborrow_after_return();

-- ---- Summary ----
SELECT no,
       IF(ok = 1, 'PASS', 'FAIL') AS result,
       name,
       detail
FROM test_log
ORDER BY no;

SELECT SUM(ok) AS passed,
       COUNT(*) AS total,
       IF(SUM(ok) = COUNT(*), 'ALL PASS', 'HAS FAILURE') AS verdict
FROM test_log;

ROLLBACK;

-- Temporary tables and procedures are not transactional; clean up manually (they are recreated on the next run)
DROP TEMPORARY TABLE IF EXISTS test_log;
DROP PROCEDURE IF EXISTS t01_open_loan;
DROP PROCEDURE IF EXISTS t02_waiting_reservation;
DROP PROCEDURE IF EXISTS t03_dup_review;
DROP PROCEDURE IF EXISTS t04_bad_status;
DROP PROCEDURE IF EXISTS t05_bad_period;
DROP PROCEDURE IF EXISTS t06_negative_price;
DROP PROCEDURE IF EXISTS t07_bad_rating;
DROP PROCEDURE IF EXISTS t08_paid_without_time;
DROP PROCEDURE IF EXISTS t09_dup_isbn;
DROP PROCEDURE IF EXISTS t10_delete_referenced_copy;
DROP PROCEDURE IF EXISTS t11_renew_over_limit;
DROP PROCEDURE IF EXISTS t12_reborrow_after_return;

-- The transaction is rolled back, so the database is unchanged. Expected: 12 / 12 PASS.
-- A FAIL means the constraint is not enforced; fix it and record the outcome in report §6.
