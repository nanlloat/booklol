# Booklol database

MySQL 8.0.16+, InnoDB, `utf8mb4_general_ci`. The `EXPLAIN ANALYZE` comparison needs MySQL 8.0.18+. Application startup, experiment commands and result paths are in the [project README](../../README.md).

| File | Purpose |
| --- | --- |
| `01_schema.sql` | Creates the 13 application tables and their constraints. Rebuilds the tables in the target schema. |
| `02_seed.sql`, `03_constraint_tests.sql`, `04_queries.sql` | Loads the `booklol` demo fixtures, runs 12 constraint tests and 8 business queries. |
| `05_generator.sql` | Rebuilds synthetic data in `booklol_bench` or `booklol_bench_*`. Defaults to S; run `SET @scale = 'M'` or `'L'` on the same connection first. |
| `06_benchmark.sql` | Compares the actual plan for one overdue query with and without the overdue index. |
| `07_health_check.sql` | Runs 14 cross-table consistency checks. |
| `08_storage_efficiency.sql` | Measures table and secondary-index footprint, and compares the normalized catalog with an equivalent flat table. |
| `09_load_test.py` | Runs multi-connection read and mixed workloads against a dedicated experiment schema. |
| `图/` | Conceptual ER diagram, relational model, module map, flow diagrams and screenshots. |

`works`, `editions` and `copies` hold the title, the ISBN-level edition and the physical copy. A copy is the unit of lending and sale; an edition carries the list price and cover URL. Generated columns with unique indexes enforce at most one open loan per copy and at most one waiting reservation per reader and work. Reviews use a composite unique key on work and member. Transactions maintain copy status and order totals; overdue days are computed from the due date at query time.
