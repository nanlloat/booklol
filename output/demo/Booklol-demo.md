# Booklol screencast

**Target runtime** 8 minutes 55 seconds (the rubric requires 8–10 minutes). Read the English narration while following the screen cues. Read the measured values shown on screen.

Before recording, restore the demo fixtures with `01_schema.sql` and `02_seed.sql` in `booklol` and start Flask. Prepare the catalog, the [ER diagram](../../db/db/图/ER-Chen.png), `output/results/m/index.tsv` and the [experiment dashboard](http://127.0.0.1:5000/benchmarks) in separate tabs, and open a MySQL client on the left. Switch to `shop_clerk` before opening the dashboard; it returns 403 for guests and readers. Run the S and M experiments ahead of time if the saved outputs are missing. Keep database credentials outside the recording frame.

## 0:00–0:30 · Application and data model

*Screen*　Open the Booklol home page and show the shelf and collection summary. Switch to the ER diagram and point at `works`, `editions`, `copies`.

“Booklol helps a small bookstore lend and sell books from one inventory. The demo has 60 English-language works, 76 editions and 292 barcoded copies. The database separates a work, an ISBN-level edition and a physical copy. A paperback and a hardcover can share one work, and each copy keeps its own barcode and status. Flask connects the browser to the MySQL database.”

## 0:30–1:05 · Catalog and SQL joins

*Screen*　Select the `Alice` identity. Choose `Science Fiction`, `Available` and `Top rated`, then apply the filters. Search for `The Dispossessed` and open the detail page. Point at the authors, the ISBN and the copy list.

“I’m acting as Alice using the local demo selector. I can filter by category and current availability and sort by reader rating. Here is The Dispossessed by Ursula K. Le Guin. The catalog draws author names from the work–author relationship. The detail page joins editions to physical copies, and the availability badges come from the latest committed copy statuses.”

## 1:05–1:45 · Borrow, renew, and return

*Screen*　Borrow `CP-0008` of `The Dispossessed`. On the account page choose `Renew 30 days`, show the later due date, then return the same copy.

“Flask locks the work and copy before checking availability. The transaction creates a loan and updates the copy. I can extend the due date by 30 days if the loan is current, has fewer than two renewals, and nobody else is waiting. Returning this copy closes the loan and releases the copy because its queue is empty.”

## 1:45–2:45 · Shopping bag and receipt

*Screen*　Open `Designing Data-Intensive Applications` and add `CP-0011` to the bag. Open `Clean Code` and add `CP-0018`. In the bag, check the two barcodes and the ¥187.00 total, choose `Check out`, and show the two unit prices on one order. Restore the seed before re-recording.

“The bag holds these two physical copies for Alice’s session. At checkout, the server locks each work and copy in a consistent order, and checks that every copy is still for sale. One transaction records the order, saves the price of each copy, and marks both copies sold. If a copy becomes unavailable, the whole checkout fails and Alice can remove the unavailable item. The receipt opens from Alice’s account and keeps the prices from the moment of sale.”

## 2:45–3:10 · Reservations and reviews

*Screen*　Return to `Clean Code`, join the queue and show the position. Cancel the reservation from the account page. If time allows, show the review rating and the edit entry on the work page.

“Clean Code has no borrowable copies, so Alice can join its work-level queue and cancel from her account. When an eligible copy becomes available, the transaction can lend it to the queue head. A reader can also save one review per work.”

## 3:10–4:15 · Staff records and database checks

*Screen*　Switch to the `shop_clerk` identity and show inventory and sales totals. In `Activity`, choose `Sales`, date `Today`, status `Paid`, and search for `Alice`. Open the order and check the two barcodes, go back and show `Export this page as CSV`. Then open `Overdue` and find `CP-0001`. Have the SQL below and the constraint results ready in the terminal.

```sql
SELECT m.username, c.barcode, l.loan_date, l.due_date, l.renew_count, l.return_date, c.status
FROM loans l JOIN members m USING (member_id) JOIN copies c USING (copy_id)
WHERE m.username = 'alice' AND c.barcode = 'CP-0008'
ORDER BY l.loan_id DESC;
```

“Staff can register and edit inventory and filter circulation or sales by date, status and keyword. The sales ledger shows Alice’s order with two copies and lets me export the current page. The overdue list shows open loans with past due dates. The SQL result shows Alice’s earlier renewal and return. A generated column holds the copy ID while its loan is open, and a unique index prevents a second open loan. Here are the database constraint results: 12 of 12 pass.”

## 4:15–5:45 · Data flow: one click, one transaction, two tables

*Screen*　Split the screen: browser on the left, MySQL client on the right. Run the query below before borrowing, borrow `CP-0008` in the browser, then run the same query again.

```sql
SELECT c.barcode, c.status, COUNT(l.loan_id) AS open_loans
FROM copies c
LEFT JOIN loans l ON l.copy_id = c.copy_id AND l.return_date IS NULL
WHERE c.barcode = 'CP-0008'
GROUP BY c.copy_id, c.barcode, c.status;
```

“This is the data flow behind one click. Before the click, the copy is available and has no open loan. After the click, the same row shows on loan with one open loan, and a new row exists in loans. The page did not compute that; the transaction did. The borrow route locked the work row, then the copy row, rechecked the status inside the transaction, inserted the loan and updated the copy. The browser only sent a form post and received a redirect.”

## 5:45–6:20 · Matched index experiment

*Screen*　Open `output/results/m/index.tsv`. Point at the number of qualifying loans first, then compare the access path, actual rows and time of the two `EXPLAIN ANALYZE` runs.

“The overdue filter is also our index experiment. Both statements request the same four columns with the same conditions and reference date. The comparison query uses `IGNORE INDEX` for the overdue index, so we can compare access paths on the same data. The indexed plan reads 2,568 rows in 4.53 milliseconds; the scan reads 125,137 rows in 27.2 milliseconds. The index combines return date and due date so the engine can locate overdue open records by range.”

## 6:20–7:40 · Concurrent pressure test

*Screen*　Switch to `shop_clerk`, open `Database experiments`, switch between S and M, then compare `Read only` and `Mixed`. Point at throughput, p95 and errors at 1, 16 and 32 clients, and at `Download load CSV`. Open the raw `load.json` and show `integrity_before` and `integrity_after`. For a short live run, use the command below against a dedicated experiment schema.

```bash
MYSQL_PWD="$BOOKLOL_DB_PASSWORD" python db/db/09_load_test.py \
  --host 127.0.0.1 --port 3306 --user root --database booklol_bench_s \
  --workers 1,4 --duration 1 --warmup 0.5 --repeats 1 --output output/demo/load_preview.json
```

“The dashboard reads the recorded MySQL results. Each worker owns a connection. The read-only workload requests copy availability and order history. The mixed workload adds a committed borrow-and-return transaction. Each condition was warmed up and measured repeatedly. The dashboard shows median successful operations per second and the median of the runs’ p95 latencies. Throughput peaks at four clients and then flattens while p95 keeps rising: the client and the loopback queue saturate before the database does. The errors are shown separately, and the raw output includes before-and-after consistency checks.”

## 7:40–8:55 · Storage efficiency and close

*Screen*　In `Database experiments`, show the M storage section and `Download storage TSV`. Read the total for the 13 tables, the secondary-index share, and the MiB and saving for normalized versus flat. Switch to S to show the scale effect, then show the mismatched-row check.

“For storage, we paired exact row counts with InnoDB’s page allocation estimates. The 13 tables hold 266,931 rows in 60.3 MiB, and secondary indexes are 62.4 percent of that. Next, we compared two fresh catalog representations. The normalized version stores work and edition attributes once; the flat version repeats both sets of attributes in each copy’s row. Both use the same InnoDB row format and only their primary keys. Every flattened row was checked against the normalized tables, with zero mismatches. Normalization saves 41.2 percent at scale M. These measurements show the cost of secondary indexes and of repeated catalog metadata.”

*Close*　Confirm the video is between 8 and 10 minutes. Upload it to a file-sharing service the course allows, open the link in a private window to confirm it works without signing in, and put the link in the final report and in `scripts/report_metadata.json`.
