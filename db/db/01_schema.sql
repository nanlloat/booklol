-- =====================================================================
--  booklol · Database schema              MySQL 8.0.16+ · InnoDB · utf8mb4
-- ---------------------------------------------------------------------
--  Usage: create the database (charset utf8mb4 / collation utf8mb4_general_ci), then run this file.
--         Navicat: right-click the database, then "Run SQL File"; CLI: mysql -u root -p booklol < 01_schema.sql
--         Database, table, and connection collations must match, or string comparison raises error 1267.
--
--  [Version] MySQL >= 8.0.16. CHECK constraints are enforced from 8.0.16; 5.7 parses them but silently ignores them.
--
--  [Note] MySQL has no partial unique index, so business rules ① and ④ use a virtual generated column plus a unique index:
--      open_copy_id = IF(return_date IS NULL, copy_id, NULL)  NULL once returned
--      UNIQUE KEY (open_copy_id)                              NULLs do not conflict
--
--  Rule placement
--    ① At most one open loan per copy   ④ At most one waiting reservation per member per work   ⑤ At most one review per member per work
--       → database constraints (this file)
--    ② Order total = Σ line items   ③ Copy status only changes through legal transitions
--       → application transactions (CHECK constraints reject illegal values)
--
--  Constraint naming  ck_ check / uq_ unique / fk_ foreign key / idx_ index
-- =====================================================================

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;

-- ---- Development reset: drop in dependency order (do not run in production) ----
SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS reviews, order_items, orders, reservations, loans,
                     work_categories, work_authors, categories, authors,
                     copies, editions, works, members;
SET FOREIGN_KEY_CHECKS = 1;


-- ---- ① Core: work → edition → copy (three-level book model) + members ----

CREATE TABLE works (
    work_id            BIGINT       NOT NULL AUTO_INCREMENT,
    title              VARCHAR(300) NOT NULL                COMMENT 'Title (work level)',
    description        TEXT         NULL                    COMMENT 'Description; the field searched by keyword',
    language           VARCHAR(10)  NOT NULL DEFAULT 'zh'   COMMENT 'zh Chinese | en English | other',
    first_publish_year INT          NULL                    COMMENT 'First publication year',
    created_at         DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (work_id),
    KEY idx_works_title (title),
    CONSTRAINT ck_works_language CHECK (language IN ('zh','en','other')),
    CONSTRAINT ck_works_year     CHECK (first_publish_year IS NULL
                                        OR first_publish_year BETWEEN 1000 AND 2100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Work: attributes shared across editions (title, description, language)';

CREATE TABLE editions (
    edition_id   BIGINT        NOT NULL AUTO_INCREMENT,
    work_id      BIGINT        NOT NULL                  COMMENT 'Owning work',
    isbn         VARCHAR(17)   NOT NULL                  COMMENT 'Unique edition identifier',
    publisher    VARCHAR(120)  NULL,
    publish_date DATE          NULL,
    list_price   DECIMAL(10,2) NOT NULL                  COMMENT 'List price (may change; orders store a snapshot)',
    format       VARCHAR(10)   NOT NULL DEFAULT 'paperback' COMMENT 'paperback | hardcover',
    cover_url    VARCHAR(500)  NULL                      COMMENT 'Cover image URL (remote or local); front end uses a placeholder when NULL',
    PRIMARY KEY (edition_id),
    UNIQUE KEY uq_editions_isbn (isbn),
    KEY idx_editions_work (work_id),
    CONSTRAINT fk_editions_work   FOREIGN KEY (work_id) REFERENCES works(work_id),
    CONSTRAINT ck_editions_price  CHECK (list_price >= 0),
    CONSTRAINT ck_editions_format CHECK (format IN ('paperback','hardcover'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Edition: one row per ISBN (publisher, price, format)';

CREATE TABLE copies (
    copy_id        BIGINT      NOT NULL AUTO_INCREMENT,
    edition_id     BIGINT      NOT NULL,
    barcode        VARCHAR(32) NOT NULL              COMMENT 'Physical copy barcode (unique)',
    copy_condition VARCHAR(6)  NOT NULL DEFAULT 'good' COMMENT 'Condition: new | good | fair',
    status         VARCHAR(10) NOT NULL DEFAULT 'available'
                   COMMENT 'available on shelf, loanable | for_sale on shelf, sellable | on_loan out on loan | sold | lost',
    acquired_at    DATE        NOT NULL              COMMENT 'Acquisition date',
    note           VARCHAR(200) NULL,
    PRIMARY KEY (copy_id),
    UNIQUE KEY uq_copies_barcode (barcode),
    KEY idx_copies_edition_status (edition_id, status),
    CONSTRAINT fk_copies_edition FOREIGN KEY (edition_id) REFERENCES editions(edition_id),
    CONSTRAINT ck_copies_condition CHECK (copy_condition IN ('new','good','fair')),
    CONSTRAINT ck_copies_status    CHECK (status IN
        ('available','for_sale','on_loan','sold','lost'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Copy: the unit of inventory, both loanable and sellable';

-- Note: the column was originally named condition, but CONDITION is a MySQL reserved word
--       and requires backticks. Renamed to copy_condition so the team never has to escape it.

CREATE TABLE members (
    member_id     BIGINT       NOT NULL AUTO_INCREMENT,
    username      VARCHAR(50)  NOT NULL,
    password_hash VARCHAR(128) NOT NULL             COMMENT 'Stores a hash only, never the plaintext',
    email         VARCHAR(120) NULL,
    display_name  VARCHAR(50)  NOT NULL,
    role          VARCHAR(6)   NOT NULL DEFAULT 'reader' COMMENT 'reader | clerk',
    joined_at     DATE         NOT NULL             COMMENT 'Registration date',
    PRIMARY KEY (member_id),
    UNIQUE KEY uq_members_username (username),
    UNIQUE KEY uq_members_email (email),
    CONSTRAINT ck_members_role CHECK (role IN ('reader','clerk'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Member: one table with a role column (no separate permission system by design)';


-- ---- ② Catalog: authors and categories (two M:N join tables) ----

CREATE TABLE authors (
    author_id  BIGINT       NOT NULL AUTO_INCREMENT,
    name       VARCHAR(100) NOT NULL,
    birth_year INT          NULL,
    PRIMARY KEY (author_id),
    CONSTRAINT ck_authors_year CHECK (birth_year IS NULL
                                      OR birth_year BETWEEN 1000 AND 2100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Author';

CREATE TABLE work_authors (
    work_id      BIGINT   NOT NULL,
    author_id    BIGINT   NOT NULL,
    author_order SMALLINT NOT NULL DEFAULT 1 COMMENT 'Credit order: 1 is the first author',
    PRIMARY KEY (work_id, author_id),
    KEY idx_work_authors_author (author_id),
    CONSTRAINT fk_work_authors_work   FOREIGN KEY (work_id)   REFERENCES works(work_id),
    CONSTRAINT fk_work_authors_author FOREIGN KEY (author_id) REFERENCES authors(author_id),
    CONSTRAINT ck_work_authors_order  CHECK (author_order >= 1)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='M:N work–author with credit order';

CREATE TABLE categories (
    category_id BIGINT      NOT NULL AUTO_INCREMENT,
    name        VARCHAR(50) NOT NULL,
    PRIMARY KEY (category_id),
    UNIQUE KEY uq_categories_name (name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Category (single level, no category tree by design)';

CREATE TABLE work_categories (
    work_id     BIGINT NOT NULL,
    category_id BIGINT NOT NULL,
    PRIMARY KEY (work_id, category_id),
    KEY idx_work_categories_cat (category_id),
    CONSTRAINT fk_work_categories_work FOREIGN KEY (work_id)     REFERENCES works(work_id),
    CONSTRAINT fk_work_categories_cat  FOREIGN KEY (category_id) REFERENCES categories(category_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='M:N work–category';


-- ---- ③ Business: loans / reservations / orders / reviews ----

CREATE TABLE loans (
    loan_id      BIGINT   NOT NULL AUTO_INCREMENT,
    copy_id      BIGINT   NOT NULL,
    member_id    BIGINT   NOT NULL,
    loan_date    DATE     NOT NULL              COMMENT 'Loan date',
    due_date     DATE     NOT NULL              COMMENT 'Due date = loan date + 30 days',
    return_date  DATE     NULL                  COMMENT 'Return date; NULL = open (key semantic across the system)',
    renew_count  SMALLINT NOT NULL DEFAULT 0    COMMENT 'Renew count, maximum 2',
    -- ↓↓↓ Carries business rule ①: equals copy_id while open, NULL once returned
    open_copy_id BIGINT GENERATED ALWAYS AS (IF(return_date IS NULL, copy_id, NULL)) VIRTUAL
                 COMMENT 'Business rule ①: with the unique index, allows at most one open loan per copy',
    PRIMARY KEY (loan_id),
    UNIQUE KEY uq_loans_one_open_per_copy (open_copy_id),
    KEY idx_loans_member (member_id, return_date),
    KEY idx_loans_loan_date (loan_date),
    KEY idx_loans_overdue (return_date, due_date),
    CONSTRAINT fk_loans_copy   FOREIGN KEY (copy_id)   REFERENCES copies(copy_id),
    CONSTRAINT fk_loans_member FOREIGN KEY (member_id) REFERENCES members(member_id),
    CONSTRAINT ck_loans_period CHECK (due_date > loan_date),
    CONSTRAINT ck_loans_return CHECK (return_date IS NULL OR return_date >= loan_date),
    CONSTRAINT ck_loans_renew  CHECK (renew_count BETWEEN 0 AND 2)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Loan: return_date IS NULL = open';

CREATE TABLE reservations (
    reservation_id    BIGINT      NOT NULL AUTO_INCREMENT,
    work_id           BIGINT      NOT NULL                COMMENT 'Queue is per work (copies are interchangeable)',
    member_id         BIGINT      NOT NULL,
    reserved_at       DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'Defines queue order',
    status            VARCHAR(10) NOT NULL DEFAULT 'waiting'
                      COMMENT 'waiting | converted to loan | cancelled',
    -- ↓↓↓ Carries business rule ④: only waiting rows take part in the uniqueness check
    waiting_work_id   BIGINT GENERATED ALWAYS AS (IF(status = 'waiting', work_id,   NULL)) VIRTUAL,
    waiting_member_id BIGINT GENERATED ALWAYS AS (IF(status = 'waiting', member_id, NULL)) VIRTUAL,
    PRIMARY KEY (reservation_id),
    UNIQUE KEY uq_reservations_one_waiting (waiting_work_id, waiting_member_id),
    KEY idx_reservations_queue (work_id, reserved_at),
    CONSTRAINT fk_reservations_work   FOREIGN KEY (work_id)   REFERENCES works(work_id),
    CONSTRAINT fk_reservations_member FOREIGN KEY (member_id) REFERENCES members(member_id),
    CONSTRAINT ck_reservations_status CHECK (status IN ('waiting','converted','cancelled'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Reservation: queue per work; a return converts the head of the queue to a loan';

CREATE TABLE orders (
    order_id     BIGINT        NOT NULL AUTO_INCREMENT,
    member_id    BIGINT        NOT NULL,
    status       VARCHAR(10)   NOT NULL DEFAULT 'pending'
                 COMMENT 'pending | paid | cancelled',
    total_amount DECIMAL(10,2) NOT NULL DEFAULT 0.00 COMMENT 'Business rule ②: must equal the sum of line items',
    created_at   DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    paid_at      DATETIME      NULL,
    PRIMARY KEY (order_id),
    KEY idx_orders_member (member_id, created_at),
    CONSTRAINT fk_orders_member FOREIGN KEY (member_id) REFERENCES members(member_id),
    CONSTRAINT ck_orders_status  CHECK (status IN ('pending','paid','cancelled')),
    CONSTRAINT ck_orders_total   CHECK (total_amount >= 0),
    CONSTRAINT ck_orders_paid_at CHECK (status <> 'paid' OR paid_at IS NOT NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Order: total_amount = sum of line items';

CREATE TABLE order_items (
    order_id   BIGINT        NOT NULL,
    copy_id    BIGINT        NOT NULL,
    unit_price DECIMAL(10,2) NOT NULL COMMENT 'Unit price snapshot (list price changes; historical orders must not)',
    PRIMARY KEY (order_id, copy_id),
    KEY idx_order_items_copy (copy_id),
    CONSTRAINT fk_order_items_order FOREIGN KEY (order_id) REFERENCES orders(order_id) ON DELETE CASCADE,
    CONSTRAINT fk_order_items_copy  FOREIGN KEY (copy_id)  REFERENCES copies(copy_id),
    CONSTRAINT ck_order_items_price CHECK (unit_price >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Order line item: unit_price is the sale price snapshot';

CREATE TABLE reviews (
    review_id  BIGINT       NOT NULL AUTO_INCREMENT,
    work_id    BIGINT       NOT NULL COMMENT 'Attached to the work, not the edition',
    member_id  BIGINT       NOT NULL,
    rating     SMALLINT     NOT NULL COMMENT '1–5 stars',
    comment    VARCHAR(300) NULL,
    created_at DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (review_id),
    UNIQUE KEY uq_reviews_work_member (work_id, member_id),
    KEY idx_reviews_member (member_id),
    CONSTRAINT fk_reviews_work   FOREIGN KEY (work_id)   REFERENCES works(work_id),
    CONSTRAINT fk_reviews_member FOREIGN KEY (member_id) REFERENCES members(member_id),
    CONSTRAINT ck_reviews_rating CHECK (rating BETWEEN 1 AND 5)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci
 COMMENT='Review: attached to the work, one per member per work';


-- ---- Index notes ----
--  Business rules  uq_loans_one_open_per_copy (①), uq_reservations_one_waiting (④), uq_reviews_work_member (⑤)
--  Query support   idx_works_title (Q1; prefix only, infix %kw% cannot use it)
--                  idx_reservations_queue (Q4), idx_orders_member (Q5)
--                  idx_loans_overdue (Q6; MySQL has no partial index, hence the composite return_date+due_date index)
--                  idx_loans_loan_date (Q7), idx_reviews_work (Q8), idx_copies_edition_status (Q2/Q3)
--  Foreign keys    InnoDB indexes foreign key columns automatically; single-column keys need no manual index
--  Known redundancy  idx_reviews_work duplicates the left prefix of uq_reviews_work_member (recorded in report §5)

-- ---- Next ----
--  02_seed.sql → 03_constraint_tests.sql (12 cases) → 04_queries.sql (8 queries)
