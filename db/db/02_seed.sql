-- Booklol English demo data for an empty schema created by 01_schema.sql.
-- Real works and author credits, with original descriptions. Store prices, inventory,
-- accounts, activity, and DEMO-ISBN identifiers are synthetic. Verified ISBNs link
-- to the Open Library cover service. Unknown publication details are left NULL.
-- Catalog references
-- https://www.ursulakleguin.com/bibliography
-- https://prhcomics.com/book/?isbn=9780441478125
-- https://penguinrandomhouselibrary.com/book/?isbn=9780143111597
-- https://catalog.libraries.vsc.edu/cgi-bin/koha/opac-detail.pl?biblionumber=404469
-- https://catalog.wake.gov/Record/97634
-- https://www.oreilly.com/library/view/designing-data-intensive-applications/9781491903063/copyright-page01.html
-- https://www.pearson.com/en-us/subject-catalog/p/redirected-product/P200000009044/9780132350884
-- https://mitpress.mit.edu/9780262011532/structure-and-interpretation-of-computer-programs/
-- https://www.tolkienestate.com/writing/the-lord-of-the-rings/
-- https://www.conception.edu/wp-content/uploads/2016/12/textbooklist_spring2017.pdf
-- https://janeaustens.house/jane-austen/novels/
-- https://agathachristie.imgix.net/image-store/Read-Christie-2024/ACL_CompleteList_2024.pdf
-- https://www.octaviabutler.com/work
-- https://pragprog.com/titles/tpp20/
-- https://www.martinfowler.com/eaaCatalog/
-- https://stevemcconnell.com/books/
-- https://www.pearson.com/en-us/subject-catalog/p/working-effectively-with-legacy-code/P200000008984

SET NAMES utf8mb4 COLLATE utf8mb4_general_ci;
SET @seed_today = CURRENT_DATE, @seed_now = CURRENT_TIMESTAMP;
START TRANSACTION;

INSERT INTO categories (category_id, name) VALUES
    (1, 'Literary Fiction'), (2, 'Fantasy'), (3, 'Science Fiction'),
    (4, 'Computing'), (5, 'Historical Fiction'), (6, 'Science and Nature'),
    (7, 'Mystery'), (8, 'Memoir'), (9, 'Young Readers'), (10, 'Essays');

CREATE TEMPORARY TABLE seed_catalog (
    work_id BIGINT PRIMARY KEY,
    title VARCHAR(300) NOT NULL,
    author_name VARCHAR(100) NOT NULL,
    category_id BIGINT NOT NULL,
    description TEXT NOT NULL
) DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;

INSERT INTO seed_catalog VALUES
    (1, 'The Left Hand of Darkness', 'Ursula K. Le Guin', 3, 'An envoy tries to build trust on a frozen planet whose people challenge his assumptions about gender and loyalty.'),
    (2, 'A Wizard of Earthsea', 'Ursula K. Le Guin', 2, 'A gifted young wizard must face the shadow his own ambition has set loose.'),
    (3, 'The Dispossessed', 'Ursula K. Le Guin', 3, 'A physicist travels between two worlds divided by rival ideas about freedom and ownership.'),
    (4, 'Designing Data-Intensive Applications', 'Martin Kleppmann', 4, 'The first edition surveys how databases, distributed systems, and data pipelines handle failure and growth.'),
    (5, 'Clean Code', 'Robert C. Martin', 4, 'Examples of how naming, functions, and tests affect the clarity of software.'),
    (6, 'Structure and Interpretation of Computer Programs', 'Harold Abelson', 4, 'Programming concepts developed through Scheme examples, interpreters, and models of computation.'),
    (7, 'The Hobbit', 'J. R. R. Tolkien', 2, 'Bilbo Baggins joins a company of dwarves on a journey to reclaim a mountain and its treasure.'),
    (8, 'The Fellowship of the Ring', 'J. R. R. Tolkien', 2, 'Frodo leaves the Shire with a ring whose power threatens everyone who comes near it.'),
    (9, 'The Two Towers', 'J. R. R. Tolkien', 2, 'The companions split up as war reaches Rohan and the ring-bearers head toward Mordor.'),
    (10, 'The Return of the King', 'J. R. R. Tolkien', 2, 'As armies converge on Gondor, Frodo and Sam make the final journey toward Mount Doom.'),
    (11, 'The Lathe of Heaven', 'Ursula K. Le Guin', 3, 'A man discovers that his dreams can change reality, and a psychiatrist tries to direct their effects.'),
    (12, 'The Tombs of Atuan', 'Ursula K. Le Guin', 2, 'A young priestess guards an underground labyrinth until a stranger gives her a reason to question her role.'),
    (13, 'Tehanu', 'Ursula K. Le Guin', 2, 'Tenar cares for an injured child and confronts the limits of power and protection on Gont.'),
    (14, 'Pride and Prejudice', 'Jane Austen', 1, 'Elizabeth Bennet and Mr. Darcy reconsider the first impressions they made of each other.'),
    (15, 'Sense and Sensibility', 'Jane Austen', 1, 'The Dashwood sisters respond differently to financial uncertainty and the risks of falling in love.'),
    (16, 'Emma', 'Jane Austen', 1, 'A confident matchmaker discovers how easily she can misread her friends and herself.'),
    (17, 'Persuasion', 'Jane Austen', 1, 'Anne Elliot encounters the naval officer she once turned down and revisits that decision.'),
    (18, 'Northanger Abbey', 'Jane Austen', 1, 'A young reader brings her taste for Gothic novels into a new social circle.'),
    (19, 'Mansfield Park', 'Jane Austen', 1, 'Fanny Price grows up among wealthy relatives whose expectations test her judgment.'),
    (20, 'Great Expectations', 'Charles Dickens', 1, 'An unexpected inheritance draws Pip away from his childhood and changes how he sees his place in society.'),
    (21, 'A Tale of Two Cities', 'Charles Dickens', 5, 'Lives in London and Paris become entangled in the upheaval of the French Revolution.'),
    (22, 'Oliver Twist', 'Charles Dickens', 1, 'An orphan escapes a workhouse and struggles to survive in London.'),
    (23, 'David Copperfield', 'Charles Dickens', 1, 'David looks back on the friendships, hardships, and mistakes that shaped his life.'),
    (24, 'Bleak House', 'Charles Dickens', 1, 'A long-running inheritance suit reaches into the lives of families across London.'),
    (25, 'Hard Times', 'Charles Dickens', 1, 'An industrial town shows the human consequences of treating facts and profit as the only measures that matter.'),
    (26, 'Mrs Dalloway', 'Virginia Woolf', 1, 'A day in London follows a woman preparing a party and a veteran carrying the effects of war.'),
    (27, 'To the Lighthouse', 'Virginia Woolf', 1, 'A family holiday and a later return to the same house mark the passage of time and loss.'),
    (28, 'Orlando', 'Virginia Woolf', 1, 'A poet lives across centuries in a playful fictional biography that questions fixed ideas about identity.'),
    (29, 'The Waves', 'Virginia Woolf', 1, 'Six voices trace intertwined lives from childhood through adulthood.'),
    (30, 'A Room of One''s Own', 'Virginia Woolf', 10, 'An essay on the money, education, and private space that make a writing life possible.'),
    (31, 'And Then There Were None', 'Agatha Christie', 7, 'Ten guests on an isolated island discover that someone knows their pasts.'),
    (32, 'Murder on the Orient Express', 'Agatha Christie', 7, 'Poirot investigates a death aboard a train stranded in the snow.'),
    (33, 'The Murder of Roger Ackroyd', 'Agatha Christie', 7, 'A murder interrupts Poirot''s retirement in an English village.'),
    (34, 'Death on the Nile', 'Agatha Christie', 7, 'A river cruise turns into a murder investigation among passengers with tangled relationships.'),
    (35, 'The Mysterious Affair at Styles', 'Agatha Christie', 7, 'Poirot investigates a poisoning at an English country house.'),
    (36, 'The ABC Murders', 'Agatha Christie', 7, 'A series of letters challenges Poirot to stop a killer who appears to work through the alphabet.'),
    (37, 'Kindred', 'Octavia E. Butler', 3, 'A writer is repeatedly pulled from her own time into a slaveholding Maryland household.'),
    (38, 'Parable of the Sower', 'Octavia E. Butler', 3, 'A teenager leaves a collapsing community and tries to build a new one on the road.'),
    (39, 'Parable of the Talents', 'Octavia E. Butler', 3, 'Lauren Olamina''s project survives political repression and a painful family separation.'),
    (40, 'Dawn', 'Octavia E. Butler', 3, 'A survivor wakes aboard an alien ship and faces a difficult choice about humanity''s future.'),
    (41, 'Adulthood Rites', 'Octavia E. Butler', 3, 'A child of human and alien parents witnesses human resistance from both sides.'),
    (42, 'Imago', 'Octavia E. Butler', 3, 'A young ooloi tests the limits of coexistence among humans and the Oankali.'),
    (43, 'The Pragmatic Programmer', 'Andrew Hunt', 4, 'Practical habits for debugging, testing, learning, and adapting software over its lifetime.'),
    (44, 'Refactoring', 'Martin Fowler', 4, 'A collection of disciplined ways to improve existing code while preserving its behavior.'),
    (45, 'Patterns of Enterprise Application Architecture', 'Martin Fowler', 4, 'Patterns for organizing business logic, data access, and presentation in enterprise software.'),
    (46, 'Code Complete', 'Steve McConnell', 4, 'A guide to constructing software, from naming and control flow to reviews and debugging.'),
    (47, 'Working Effectively with Legacy Code', 'Michael Feathers', 4, 'Techniques for placing tests around existing code so that teams can change it more safely.'),
    (48, 'Domain-Driven Design', 'Eric Evans', 4, 'An approach to modeling software around the language and rules of the business domain.'),
    (49, 'A Brief History of Time', 'Stephen Hawking', 6, 'An introduction to cosmology, black holes, and questions about the beginning of the universe.'),
    (50, 'The Selfish Gene', 'Richard Dawkins', 6, 'Evolution explained from the perspective of genes and their replication.'),
    (51, 'The Blind Watchmaker', 'Richard Dawkins', 6, 'An account of how cumulative natural selection produces complex structures over time.'),
    (52, 'The Double Helix', 'James D. Watson', 8, 'One participant''s account of the race to determine the structure of DNA.'),
    (53, 'Silent Spring', 'Rachel Carson', 6, 'An investigation of how pesticides affect ecosystems and the people who depend on them.'),
    (54, 'The Sea Around Us', 'Rachel Carson', 6, 'A survey of how oceans form, move, and sustain life.'),
    (55, 'The Story of My Life', 'Helen Keller', 8, 'Keller recalls her early education, the experience of learning language, and the people who taught her.'),
    (56, 'Walden', 'Henry David Thoreau', 10, 'Thoreau reflects on work, attention, and everyday life beside a Massachusetts pond.'),
    (57, 'The Autobiography of Benjamin Franklin', 'Benjamin Franklin', 8, 'Franklin recounts his early life, work as a printer, and experiments in self-improvement.'),
    (58, 'The Wonderful Wizard of Oz', 'L. Frank Baum', 9, 'Dorothy and her companions travel to the Emerald City in search of help.'),
    (59, 'The Wind in the Willows', 'Kenneth Grahame', 9, 'Riverside friends contend with the trouble caused by Mr. Toad''s latest obsessions.'),
    (60, 'Anne of Green Gables', 'L. M. Montgomery', 9, 'An imaginative orphan finds a home and makes her own place in an island community.');

INSERT INTO works (work_id, title, description, language)
SELECT work_id, title, description, 'en' FROM seed_catalog;

INSERT INTO authors (name)
SELECT author_name FROM seed_catalog
UNION SELECT 'Gerald Jay Sussman'
UNION SELECT 'Julie Sussman'
UNION SELECT 'David Thomas'
ORDER BY author_name;

INSERT INTO work_authors (work_id, author_id, author_order)
SELECT s.work_id, a.author_id, 1 FROM seed_catalog s JOIN authors a ON a.name = s.author_name;
INSERT INTO work_authors (work_id, author_id, author_order)
SELECT 6, author_id, 2 FROM authors WHERE name = 'Gerald Jay Sussman'
UNION ALL SELECT 6, author_id, 3 FROM authors WHERE name = 'Julie Sussman'
UNION ALL SELECT 43, author_id, 2 FROM authors WHERE name = 'David Thomas';

INSERT INTO work_categories (work_id, category_id)
SELECT work_id, category_id FROM seed_catalog;
INSERT INTO work_categories (work_id, category_id) VALUES
    (1, 1), (2, 9), (3, 1), (7, 9), (12, 9), (13, 9), (18, 7),
    (21, 1), (28, 2), (37, 5), (52, 6), (53, 10), (56, 6), (60, 1);
DROP TEMPORARY TABLE seed_catalog;

-- Selected print editions with sourced ISBNs. Prices are local demo prices.
INSERT INTO editions (edition_id, work_id, isbn, publisher, list_price, format) VALUES
    (1,  1, '9780441478125', 'Ace Books', 35.00, 'paperback'),
    (2,  1, '9780143111597', 'Penguin Classics', 45.00, 'hardcover'),
    (3,  2, '9780547773742', 'Graphia / Houghton Mifflin Harcourt', 32.00, 'paperback'),
    (4,  3, '9780061054884', 'Harper Voyager', 39.00, 'paperback'),
    (5,  4, '9781449373320', 'O''Reilly Media', 128.00, 'paperback'),
    (6,  5, '9780132350884', 'Pearson', 59.00, 'paperback'),
    (7,  6, '9780262011532', 'The MIT Press', 79.00, 'hardcover'),
    (8,  7, '9780547928227', 'Mariner Books', 22.00, 'paperback'),
    (9,  7, 'DEMO-ISBN-0007-2', NULL, 39.00, 'hardcover'),
    (10, 8, '9780547928210', 'Mariner Books', 42.00, 'paperback'),
    (11, 9, '9780547928203', 'Mariner Books', 42.00, 'paperback'),
    (12, 10, '9780547928197', 'Mariner Books', 42.00, 'paperback');

UPDATE editions
SET cover_url = CONCAT('https://covers.openlibrary.org/b/isbn/', isbn, '-M.jpg?default=false')
WHERE edition_id BETWEEN 1 AND 12 AND isbn NOT LIKE 'DEMO-%';

-- Covers shipped with the repository (app/static/covers). Regenerate with scripts/cache_covers.py.
UPDATE editions SET cover_url = CONCAT('/static/covers/', isbn, '.jpg')
WHERE isbn IN ('9780441478125', '9780547773742', '9780061054884', '9781449373320', '9780132350884',
               '9780262011532', '9780547928227', '9780547928210', '9780547928203', '9780547928197');

INSERT INTO editions (edition_id, work_id, isbn, list_price, format)
SELECT 100 + work_id, work_id, CONCAT('DEMO-ISBN-', LPAD(work_id, 4, '0'), '-1'),
       24.50 + MOD(work_id * 7, 33), 'paperback'
FROM works WHERE work_id BETWEEN 11 AND 60;

INSERT INTO editions (edition_id, work_id, isbn, list_price, format)
SELECT 200 + work_id, work_id, CONCAT('DEMO-ISBN-', LPAD(work_id, 4, '0'), '-2'),
       38.50 + MOD(work_id * 11, 45), 'hardcover'
FROM works WHERE work_id BETWEEN 8 AND 60 AND MOD(work_id, 4) = 0;

-- The first five actors and first 24 copy IDs retain their integration-test roles.
SET @seed_demo_hash = '$2b$12$demoHashPlaceholder0000000000000000000000000000000000';
INSERT INTO members (member_id, username, password_hash, email, display_name, role, joined_at)
SELECT n, username, @seed_demo_hash, CONCAT(username, '@example.com'), display_name,
       IF(n = 1, 'clerk', 'reader'), DATE_SUB(@seed_today, INTERVAL 720 DAY)
FROM (
    SELECT 1 AS n, 'shop_clerk' AS username, 'Clerk Alex' AS display_name
    UNION ALL SELECT 2, 'alice', 'Alice'
    UNION ALL SELECT 3, 'bob', 'Bob'
    UNION ALL SELECT 4, 'carol', 'Carol'
    UNION ALL SELECT 5, 'dave', 'Dave'
    UNION ALL SELECT 6, 'nora', 'Nora'
    UNION ALL SELECT 7, 'miles', 'Miles'
    UNION ALL SELECT 8, 'leah', 'Leah'
    UNION ALL SELECT 9, 'isaac', 'Isaac'
    UNION ALL SELECT 10, 'maya', 'Maya'
    UNION ALL SELECT 11, 'owen', 'Owen'
    UNION ALL SELECT 12, 'priya', 'Priya'
    UNION ALL SELECT 13, 'felix', 'Felix'
    UNION ALL SELECT 14, 'iris', 'Iris'
    UNION ALL SELECT 15, 'jonah', 'Jonah'
    UNION ALL SELECT 16, 'nia', 'Nia'
    UNION ALL SELECT 17, 'sam', 'Sam'
) AS demo_members;

INSERT INTO copies (copy_id, edition_id, barcode, copy_condition, status, acquired_at) VALUES
    (1, 1, 'CP-0001', 'good', 'on_loan',   DATE_SUB(@seed_today, INTERVAL 300 DAY)),
    (2, 1, 'CP-0002', 'good', 'available', DATE_SUB(@seed_today, INTERVAL 300 DAY)),
    (3, 1, 'CP-0003', 'fair', 'available', DATE_SUB(@seed_today, INTERVAL 300 DAY)),
    (4, 2, 'CP-0004', 'new',  'for_sale',  DATE_SUB(@seed_today, INTERVAL 240 DAY)),
    (5, 3, 'CP-0005', 'good', 'on_loan',   DATE_SUB(@seed_today, INTERVAL 290 DAY)),
    (6, 3, 'CP-0006', 'good', 'available', DATE_SUB(@seed_today, INTERVAL 290 DAY)),
    (7, 3, 'CP-0007', 'fair', 'available', DATE_SUB(@seed_today, INTERVAL 290 DAY)),
    (8, 4, 'CP-0008', 'new',  'available', DATE_SUB(@seed_today, INTERVAL 260 DAY)),
    (9, 4, 'CP-0009', 'good', 'on_loan',   DATE_SUB(@seed_today, INTERVAL 260 DAY)),
    (10,4, 'CP-0010', 'good', 'available', DATE_SUB(@seed_today, INTERVAL 260 DAY)),
    (11,5, 'CP-0011', 'new',  'for_sale',  DATE_SUB(@seed_today, INTERVAL 225 DAY)),
    (12,5, 'CP-0012', 'new',  'for_sale',  DATE_SUB(@seed_today, INTERVAL 225 DAY)),
    (13,5, 'CP-0013', 'good', 'available', DATE_SUB(@seed_today, INTERVAL 225 DAY)),
    (14,5, 'CP-0014', 'good', 'available', DATE_SUB(@seed_today, INTERVAL 225 DAY)),
    (15,6, 'CP-0015', 'new',  'sold',      DATE_SUB(@seed_today, INTERVAL 270 DAY)),
    (16,6, 'CP-0016', 'new',  'sold',      DATE_SUB(@seed_today, INTERVAL 270 DAY)),
    (17,6, 'CP-0017', 'good', 'sold',      DATE_SUB(@seed_today, INTERVAL 270 DAY)),
    (18,6, 'CP-0018', 'good', 'for_sale',  DATE_SUB(@seed_today, INTERVAL 270 DAY)),
    (19,7, 'CP-0019', 'new',  'for_sale',  DATE_SUB(@seed_today, INTERVAL 250 DAY)),
    (20,7, 'CP-0020', 'new',  'for_sale',  DATE_SUB(@seed_today, INTERVAL 250 DAY)),
    (21,8, 'CP-0021', 'fair', 'available', DATE_SUB(@seed_today, INTERVAL 380 DAY)),
    (22,8, 'CP-0022', 'fair', 'lost',      DATE_SUB(@seed_today, INTERVAL 380 DAY)),
    (23,9, 'CP-0023', 'new',  'for_sale',  DATE_SUB(@seed_today, INTERVAL 210 DAY)),
    (24,9, 'CP-0024', 'good', 'available', DATE_SUB(@seed_today, INTERVAL 210 DAY));

INSERT INTO copies (copy_id, edition_id, barcode, copy_condition, status, acquired_at)
SELECT 1000 + 10 * e.edition_id + slots.n, e.edition_id,
       CONCAT('CP-', LPAD(1000 + 10 * e.edition_id + slots.n, 4, '0')),
       ELT(1 + MOD(e.edition_id + slots.n, 3), 'new', 'good', 'fair'),
       CASE
           WHEN MOD(e.work_id, 11) = 0 THEN ELT(slots.n, 'on_loan', 'for_sale', 'lost', 'sold')
           WHEN slots.n = 1 THEN 'available'
           WHEN slots.n = 2 THEN IF(MOD(e.edition_id, 2) = 0, 'for_sale', 'available')
           WHEN slots.n = 3 THEN IF(MOD(e.edition_id, 3) = 0, 'on_loan', 'available')
           WHEN MOD(e.edition_id, 4) = 0 THEN 'sold'
           WHEN MOD(e.edition_id, 5) = 0 THEN 'lost'
           ELSE 'for_sale'
       END,
       DATE_SUB(@seed_today, INTERVAL (180 + MOD(e.edition_id, 200)) DAY)
FROM editions e
CROSS JOIN (SELECT 1 AS n UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4) AS slots
WHERE e.edition_id >= 10;

INSERT INTO loans (copy_id, member_id, loan_date, due_date, return_date, renew_count) VALUES
    (1, 2, DATE_SUB(@seed_today, INTERVAL 40 DAY), DATE_SUB(@seed_today, INTERVAL 10 DAY), NULL, 1),
    (5, 3, DATE_SUB(@seed_today, INTERVAL 20 DAY), DATE_ADD(@seed_today, INTERVAL 10 DAY), NULL, 0),
    (9, 4, DATE_SUB(@seed_today, INTERVAL 5 DAY), DATE_ADD(@seed_today, INTERVAL 25 DAY), NULL, 0),
    (2, 2, DATE_SUB(@seed_today, INTERVAL 150 DAY), DATE_SUB(@seed_today, INTERVAL 120 DAY), DATE_SUB(@seed_today, INTERVAL 125 DAY), 0),
    (3, 3, DATE_SUB(@seed_today, INTERVAL 100 DAY), DATE_SUB(@seed_today, INTERVAL 70 DAY), DATE_SUB(@seed_today, INTERVAL 72 DAY), 1),
    (6, 4, DATE_SUB(@seed_today, INTERVAL 80 DAY), DATE_SUB(@seed_today, INTERVAL 50 DAY), DATE_SUB(@seed_today, INTERVAL 55 DAY), 0),
    (10, 5, DATE_SUB(@seed_today, INTERVAL 60 DAY), DATE_SUB(@seed_today, INTERVAL 30 DAY), DATE_SUB(@seed_today, INTERVAL 31 DAY), 0),
    (7, 2, DATE_SUB(@seed_today, INTERVAL 25 DAY), DATE_ADD(@seed_today, INTERVAL 5 DAY), DATE_SUB(@seed_today, INTERVAL 20 DAY), 2);

INSERT INTO loans (copy_id, member_id, loan_date, due_date, renew_count)
SELECT c.copy_id, 6 + MOD(c.copy_id, 12),
       DATE_SUB(@seed_today, INTERVAL (5 + MOD(c.copy_id, 45)) DAY),
       DATE_ADD(DATE_SUB(@seed_today, INTERVAL (5 + MOD(c.copy_id, 45)) DAY), INTERVAL 30 DAY),
       MOD(c.copy_id, 3)
FROM copies c WHERE c.copy_id >= 1000 AND c.status = 'on_loan';

INSERT INTO loans (copy_id, member_id, loan_date, due_date, return_date, renew_count)
SELECT h.copy_id, h.member_id, h.loan_date, DATE_ADD(h.loan_date, INTERVAL 30 DAY),
       DATE_ADD(h.loan_date, INTERVAL (5 + MOD(h.copy_id, 15)) DAY), 0
FROM (
    SELECT c.copy_id, 6 + MOD(c.copy_id + 5 * history.n, 12) AS member_id,
           DATE_SUB(@seed_today, INTERVAL (72 + MOD(c.copy_id, 24) + 37 * history.n) DAY) AS loan_date
    FROM copies c CROSS JOIN (SELECT 0 AS n UNION ALL SELECT 1) AS history
    WHERE c.copy_id >= 1000 AND MOD(c.copy_id, 2) = 0
      AND (history.n = 0 OR MOD(c.copy_id, 3) = 0)
) h;

-- Dave is the first waiting reader for work 1, followed by Bob.
INSERT INTO reservations (work_id, member_id, reserved_at, status) VALUES
    (1, 5, DATE_SUB(@seed_now, INTERVAL 30 HOUR), 'waiting'),
    (1, 3, DATE_SUB(@seed_now, INTERVAL 11 HOUR), 'waiting'),
    (7, 4, DATE_SUB(@seed_now, INTERVAL 10 HOUR), 'waiting'),
    (2, 2, DATE_SUB(@seed_now, INTERVAL 400 HOUR), 'converted');

INSERT INTO reservations (work_id, member_id, reserved_at, status)
SELECT w.work_id, 6 + MOD(w.work_id + 3 * queue.n, 12),
       DATE_SUB(@seed_now, INTERVAL (72 - 19 * queue.n + MOD(w.work_id, 7)) HOUR), 'waiting'
FROM works w CROSS JOIN (SELECT 1 AS n UNION ALL SELECT 2) AS queue
WHERE w.work_id >= 8 AND MOD(w.work_id, 11) = 0;

INSERT INTO reservations (work_id, member_id, reserved_at, status)
SELECT work_id, 6 + MOD(work_id, 12), DATE_SUB(@seed_now, INTERVAL (20 + work_id) DAY),
       IF(MOD(work_id, 2) = 0, 'converted', 'cancelled')
FROM works WHERE work_id >= 8 AND MOD(work_id, 7) = 0;

-- Sold copies have a paid order with a matching price snapshot. Pending and
-- cancelled fixtures have zero totals and no items.
INSERT INTO orders (order_id, member_id, status, total_amount, created_at, paid_at) VALUES
    (1, 2, 'paid', 118.00, DATE_SUB(@seed_now, INTERVAL 50 DAY), DATE_SUB(@seed_now, INTERVAL 50 DAY)),
    (2, 3, 'paid', 59.00,  DATE_SUB(@seed_now, INTERVAL 20 DAY), DATE_SUB(@seed_now, INTERVAL 20 DAY)),
    (3, 4, 'cancelled', 0, DATE_SUB(@seed_now, INTERVAL 5 DAY), NULL),
    (4, 6, 'pending', 0,   DATE_SUB(@seed_now, INTERVAL 2 DAY), NULL),
    (5, 7, 'pending', 0,   DATE_SUB(@seed_now, INTERVAL 3 DAY), NULL),
    (6, 8, 'cancelled', 0, DATE_SUB(@seed_now, INTERVAL 6 DAY), NULL),
    (7, 9, 'cancelled', 0, DATE_SUB(@seed_now, INTERVAL 8 DAY), NULL);
INSERT INTO order_items (order_id, copy_id, unit_price) VALUES
    (1, 15, 59.00), (1, 16, 59.00), (2, 17, 59.00);

INSERT INTO orders (order_id, member_id, status, total_amount, created_at, paid_at)
SELECT c.copy_id, 6 + MOD(c.copy_id, 12), 'paid',
       e.list_price - IF(MOD(c.copy_id, 3) = 0, 2.50, 0.00),
       DATE_SUB(@seed_now, INTERVAL (1 + MOD(c.copy_id, 45)) DAY),
       DATE_SUB(@seed_now, INTERVAL (1 + MOD(c.copy_id, 45)) DAY)
FROM copies c JOIN editions e USING (edition_id)
WHERE c.copy_id >= 1000 AND c.status = 'sold';

INSERT INTO order_items (order_id, copy_id, unit_price)
SELECT o.order_id, c.copy_id, o.total_amount
FROM orders o JOIN copies c ON c.copy_id = o.order_id
WHERE c.copy_id >= 1000 AND c.status = 'sold';

INSERT INTO reviews (work_id, member_id, rating, comment) VALUES
    (1, 2, 5, 'I kept thinking about the crossing after I finished.'),
    (1, 3, 4, 'The political setting took time to learn, and it was worth it.'),
    (4, 4, 5, 'A useful guide to the questions I ask when designing a system.'),
    (4, 5, 5, 'The replication chapter is the one I return to most often.'),
    (7, 2, 4, 'I enjoyed meeting Bilbo again after years away from the story.'),
    (5, 5, 3, 'The early chapters on naming were the most useful for me.');

INSERT INTO reviews (work_id, member_id, rating, comment, created_at)
SELECT w.work_id, 6 + MOD(w.work_id + 5 * sample.n, 12),
       3 + MOD(w.work_id * 7 + sample.n, 3),
       ELT(1 + MOD(w.work_id + 2 * sample.n, 7),
           'I would recommend this for a discussion group.',
           'The opening was slow for me, but the book found its rhythm.',
           'I bookmarked several passages to come back to.',
           'An engaging read with a few challenging sections.',
           'I found myself thinking about it long after I finished.',
           'I appreciated the care that went into the details.',
           'This was a rewarding second read.'),
       DATE_SUB(@seed_now, INTERVAL (w.work_id + sample.n * 7) DAY)
FROM works w CROSS JOIN (SELECT 0 AS n UNION ALL SELECT 1) AS sample
WHERE w.work_id >= 8 AND (sample.n = 0 OR MOD(w.work_id, 2) = 0);

COMMIT;

SELECT 'works' AS item, COUNT(*) AS n FROM works
UNION ALL SELECT 'authors', COUNT(*) FROM authors
UNION ALL SELECT 'categories', COUNT(*) FROM categories
UNION ALL SELECT 'editions', COUNT(*) FROM editions
UNION ALL SELECT 'copies', COUNT(*) FROM copies
UNION ALL SELECT 'members', COUNT(*) FROM members
UNION ALL SELECT 'loans', COUNT(*) FROM loans
UNION ALL SELECT 'open_loans', COUNT(*) FROM loans WHERE return_date IS NULL
UNION ALL SELECT 'overdue_loans', COUNT(*) FROM loans WHERE return_date IS NULL AND due_date < @seed_today
UNION ALL SELECT 'reservations', COUNT(*) FROM reservations
UNION ALL SELECT 'waiting_reservations', COUNT(*) FROM reservations WHERE status = 'waiting'
UNION ALL SELECT 'orders', COUNT(*) FROM orders
UNION ALL SELECT 'order_items', COUNT(*) FROM order_items
UNION ALL SELECT 'reviews', COUNT(*) FROM reviews;
