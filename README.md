# Booklol

A database application for a small bookstore that both lends and sells physical books. Readers search an illustrated catalog, borrow, renew and return copies, join reservation queues, write reviews, and buy several sellable copies in one checkout. Clerks manage inventory and read circulation and sales records. Server-rendered Flask, MySQL 8 and InnoDB.

The demo seed holds 60 works in 10 categories, 76 editions, 292 barcoded copies, 17 members, 213 loans, 21 reservations, 39 orders and 86 reviews. Titles and author credits are real; inventory, accounts, prices and `DEMO-ISBN-` identifiers are synthetic. Pressure and storage experiments use separate generated datasets.

`output/demo/Booklol-Team-Preview.html` is a self-contained offline snapshot of the catalog, detail pages, reader and clerk views, and the recorded benchmark dashboard. It is read-only; the running app supports checkout, circulation and inventory updates.

## Run the local demo

Requires Python 3.10+, a MySQL 8 server (8.0.18+ for `EXPLAIN ANALYZE`) and the `mysql` client. Run from the repository root. Adjust `$mysqlCli` if `mysql` is not on `PATH`, and the connection settings to match your server.

```powershell
python -m pip install -r app/requirements.txt

$mysqlCli = 'mysql'
$mysqlOptions = @('--no-defaults', '--protocol=TCP', '--host=127.0.0.1', '--port=3306', '--user=root', '--password', '--default-character-set=utf8mb4')
& $mysqlCli @mysqlOptions -e 'CREATE DATABASE IF NOT EXISTS booklol CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci'
& $mysqlCli @mysqlOptions -e 'source db/db/01_schema.sql' booklol
& $mysqlCli @mysqlOptions -e 'source db/db/02_seed.sql' booklol
```

`01_schema.sql` drops and recreates the 13 tables, so run it and `02_seed.sql` in that order whenever the fixtures need restoring.

```powershell
$env:BOOKLOL_DB_HOST = '127.0.0.1'
$env:BOOKLOL_DB_PORT = '3306'
$env:BOOKLOL_DB_USER = 'root'
$env:BOOKLOL_DB_NAME = 'booklol'
$env:BOOKLOL_DB_PASSWORD = Read-Host 'Local MySQL password (Enter if blank)'
python app/app.py
```

Open <http://127.0.0.1:5000/>. The server binds to loopback; set `BOOKLOL_HTTP_PORT` to change the port. The header selector switches between `alice`, `bob`, `carol`, `dave` and `shop_clerk`; it exists for the seeded demo only, and checkout records a simulated sale.

**Reader flow.** As Alice, borrow `CP-0008` in *The Dispossessed*, renew it for 30 days from the account page, then return it. A loan can be renewed twice while it is current and no other reader is waiting. *Clean Code* demonstrates joining and cancelling a queue.

**Checkout.** Add `CP-0011` (*Designing Data-Intensive Applications*) and `CP-0018` (*Clean Code*) to the bag. The bag keeps copy IDs in the session; checkout locks every copy, rechecks `for_sale`, and commits one order with per-copy price snapshots and the stock changes. The receipt reopens from the account page.

**Clerk flow.** Look up a barcode, register a copy against an existing edition, or edit its condition, note and eligible status. A copy that becomes borrowable is offered to the first waiting reader. The [activity ledger](http://127.0.0.1:5000/staff/activity) filters loans and sales by date, status and keyword, shows totals, opens individual orders, and exports the current page as CSV.

### Verify the database

```powershell
& $mysqlCli @mysqlOptions -e 'source db/db/03_constraint_tests.sql' booklol
& $mysqlCli @mysqlOptions -e 'source db/db/07_health_check.sql' booklol
```

Expect `12 / 12 ALL PASS` and `14 checks, 0 failures`. `04_queries.sql` runs the eight catalog, inventory, order and reporting queries.

The integration suite exercises reader and staff HTTP flows, concurrent inventory updates and queue handoff. It writes `output/results/demo_app.json` and changes the demo data, so restore the seed afterwards.

```powershell
python -B scripts/verify_app.py --confirm-demo-data
```

## Reproduce the experiments

Switch to `shop_clerk` and open [Database Experiments](http://127.0.0.1:5000/benchmarks). The dashboard and its CSV/TSV downloads are clerk-only; guests and readers receive 403. It reads the recorded results and offers throughput, p95, errors, index allocation and the normalized-versus-flat comparison for each scale.

The runner creates or resets `booklol_bench_*` schemas and writes to `output/results`. The standard run covers 1,000 and 10,000 works; add `L` to `--scales` for 100,000.

```powershell
$env:MYSQL_PWD = $env:BOOKLOL_DB_PASSWORD
python scripts/run_experiments.py --mysql $mysqlCli --host 127.0.0.1 --port 3306 --user root --scales S,M --workers 1,4,8,16,32 --duration 3 --warmup 1 --repeats 3 --output-dir output/results
```

Add `--setup-demo` to reset and reseed `booklol` as well. The runner needs privileges to create databases, tables and routines.

```powershell
python -m pip install matplotlib
python scripts/plot_results.py --results output/results
```

Each scale directory holds `dataset.tsv`, `index.tsv`, `load.csv`, `load.json`, `storage.tsv` and the pre- and post-run health checks. Charts are written to `output/results/pressure.png` and `output/results/storage.png`.

| Experiment | Method and evidence |
| --- | --- |
| Query efficiency | `06_benchmark.sql` runs `EXPLAIN ANALYZE` on one overdue query with and without `idx_loans_overdue`. Compare access path, actual rows and timing. |
| Concurrent pressure | `09_load_test.py` runs read-only and mixed workloads with one pre-established connection per worker. Compare successes per second, p50/p95/p99 and errors across concurrency levels. The mixed workload commits borrow-and-return DML and checks the loan count and test copies before and after. |
| Storage efficiency | `08_storage_efficiency.sql` counts rows in all 13 tables and reads InnoDB page allocation. It also compares primary-key-only normalized and flat catalog representations using the same row format. |

InnoDB page allocation estimates clustered and secondary index footprint. The catalog comparison uses the generated fan-out of two editions per work and three copies per edition. Results reflect this dataset, server configuration and workload. See the [MySQL INFORMATION_SCHEMA reference](https://dev.mysql.com/doc/refman/8.0/en/information-schema-tables-table.html).

## Project structure

| Path | Contents |
| --- | --- |
| [`app/`](app/) | Flask application, Jinja templates, styling and dependencies |
| [`db/db/`](db/db/) | Schema, seed, constraint and health checks, queries, generator, experiment scripts and source diagrams |
| [`scripts/`](scripts/) | Integration checks, experiment runner, plotting and report build |
| [`output/results/`](output/results/) | Recorded experiment outputs |
| [`output/demo/Booklol-demo.md`](output/demo/Booklol-demo.md) | Recording script and demo cues |
| [`output/pdf/`](output/pdf/) | Report PDF (not tracked; submitted separately) |

The schema separates a **work**, an ISBN-level **edition** and a barcoded **copy**. Authors and categories attach through junction tables. Generated columns and unique indexes enforce one open loan per copy and one waiting reservation per reader and work. Return and staff intake share one queue handoff: they hold the work lock and offer an eligible copy to the earliest waiting reader.

The homepage photograph in `app/static/images/bookshop-hero-library.jpg` was supplied by the project owner and is displayed at 55% vertical position so the shelves stay visible behind the featured card.

## Build the report

`scripts/report_metadata.json` is the tracked template: it carries member names, majors, contributions and the deliverable URLs, but deliberately leaves student IDs blank. Copy it to `scripts/report_metadata.local.json`, fill in the student IDs there, and keep that file out of version control — it is already listed in `.gitignore`, and `build_report.py` picks it up automatically when `--metadata` is not given. Use the assigned group identifier in the PDF filename.

```powershell
python -m pip install reportlab
python scripts/build_report.py --output 'output/pdf/XXXX-report.pdf'
```
