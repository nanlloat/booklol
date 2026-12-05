"""Build the Track 1 PDF from the recorded Booklol experiments."""

import argparse
from collections import Counter, defaultdict
from html import escape
import json
import os
from pathlib import Path
import re
from statistics import median

from reportlab.graphics.shapes import Drawing, Line, Polygon, Rect, String
from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.platypus import Image, PageBreak, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle


ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "output" / "results"
FIGURES = ROOT / "db" / "db" / "图"
INK = colors.HexColor("#192D31")
TEXT = colors.HexColor("#25383B")
MUTED = colors.HexColor("#52686B")
TEAL = colors.HexColor("#18675C")
PALE = colors.HexColor("#EFF6F3")
LINE = colors.HexColor("#CADBD5")
WIDTH = 503


def register_fonts():
    directory = Path(os.environ.get("WINDIR", "C:/Windows")) / "Fonts"
    faces = {"Body": "arial.ttf", "Bold": "arialbd.ttf", "Italic": "ariali.ttf",
             "Display": "georgia.ttf", "Code": "consola.ttf"}
    defaults = {"Body": "Helvetica", "Bold": "Helvetica-Bold", "Italic": "Helvetica-Oblique",
                "Display": "Times-Roman", "Code": "Courier"}
    for name, file in faces.items():
        if (directory / file).is_file():
            pdfmetrics.registerFont(TTFont(name, directory / file))
            defaults[name] = name
    pdfmetrics.registerFontFamily(defaults["Body"], normal=defaults["Body"], bold=defaults["Bold"], italic=defaults["Italic"])
    return defaults


FONTS = register_fonts()
STYLES = {
    "title": ParagraphStyle("Title", fontName=FONTS["Display"], fontSize=35, leading=40, textColor=INK, spaceAfter=14),
    "h1": ParagraphStyle("Heading1", fontName=FONTS["Display"], fontSize=28, leading=33, textColor=INK, spaceAfter=15),
    "h2": ParagraphStyle("Heading2", fontName=FONTS["Bold"], fontSize=12.5, leading=16, textColor=TEAL, spaceBefore=13, spaceAfter=5),
    "body": ParagraphStyle("Body", fontName=FONTS["Body"], fontSize=10.5, leading=15, textColor=TEXT, spaceAfter=8),
    "small": ParagraphStyle("Small", fontName=FONTS["Body"], fontSize=9, leading=12, textColor=MUTED, spaceAfter=8),
    "tag": ParagraphStyle("Tag", fontName=FONTS["Bold"], fontSize=10, leading=13, textColor=TEAL, spaceAfter=12),
    "cell": ParagraphStyle("Cell", fontName=FONTS["Body"], fontSize=9, leading=12, textColor=TEXT),
    "head": ParagraphStyle("Table heading", fontName=FONTS["Bold"], fontSize=9, leading=11, textColor=colors.white),
    "code": ParagraphStyle("SQL", fontName=FONTS["Code"], fontSize=9.3, leading=14, textColor=INK,
                           leftIndent=10, rightIndent=8, spaceBefore=3, spaceAfter=8, alignment=TA_LEFT),
}


def p(value, style="body"):
    return Paragraph(value, STYLES[style])


def table(headers, rows, widths):
    data = [[p(escape(str(value)), "head") for value in headers]]
    data.extend([p(escape(str(value)), "cell") for value in row] for row in rows)
    result = Table(data, colWidths=widths, hAlign="LEFT", repeatRows=1)
    result.setStyle(TableStyle([
        ("BACKGROUND", (0, 0), (-1, 0), TEAL),
        ("ROWBACKGROUNDS", (0, 1), (-1, -1), [PALE, colors.white]),
        ("LINEBELOW", (0, -1), (-1, -1), 0.7, LINE),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LEFTPADDING", (0, 0), (-1, -1), 8),
        ("RIGHTPADDING", (0, 0), (-1, -1), 6),
        ("TOPPADDING", (0, 0), (-1, -1), 6),
        ("BOTTOMPADDING", (0, 0), (-1, -1), 6),
    ]))
    return result


def figure(path, width=WIDTH):
    item = Image(str(path))
    height = width * item.imageHeight / item.imageWidth
    item.drawWidth = width
    item.drawHeight = height
    item.hAlign = "LEFT"
    return item


def architecture():
    diagram = Drawing(WIDTH, 111)
    nodes = [
        (0, "Web browser", "Catalog, bag, staff views", "HTML forms + session cookie"),
        (179, "Flask / Jinja", "Validate role + form", "Parameterized SQL + transactions"),
        (358, "MySQL / InnoDB", "13 tables + indexes", "Row locks + constraints"),
    ]
    for x, title, first, second in nodes:
        diagram.add(Rect(x, 28, 145, 68, rx=6, ry=6, fillColor=PALE, strokeColor=LINE))
        for y, label, font, size, color in ((77, title, "Bold", 11, TEAL), (58, first, "Body", 8.5, INK),
                                            (44, second, "Body", 8.3, MUTED)):
            diagram.add(String(x + 10, y, label, fontName=FONTS[font], fontSize=size, fillColor=color))
    for x in (145, 324):
        diagram.add(Line(x + 4, 62, x + 28, 62, strokeColor=TEAL, strokeWidth=1.1))
        diagram.add(Polygon([x + 29, 62, x + 23, 65, x + 23, 59], fillColor=TEAL, strokeColor=None))
    diagram.add(String(0, 9, "Figure 1. Request path for the local Booklol application.",
                       fontName=FONTS["Body"], fontSize=9, fillColor=MUTED))
    return diagram


def read_tsv(path, column):
    lines = path.read_text(encoding="utf-8-sig").splitlines()
    for index, line in enumerate(lines):
        keys = line.split("\t")
        if keys[0] == column:
            values = lines[index + 1].split("\t")
            return dict(zip(keys, values, strict=True))
    raise ValueError(f"{column} missing in {path}")


def load_case(scale):
    folder = RESULTS / scale.lower()
    paths = [folder / name for name in ("load.json", "storage.tsv", "index.tsv")]
    if not all(path.exists() for path in paths):
        return None
    load = json.loads(paths[0].read_text(encoding="utf-8"))
    storage = read_tsv(paths[1], "covered_works")
    footprint = next(line.split("\t") for line in paths[1].read_text(encoding="utf-8-sig").splitlines()
                     if line.startswith("ALL_13_BUSINESS_TABLES\t"))
    index = paths[2].read_text(encoding="utf-8-sig")
    timings = re.findall(r"actual time=[\d.]+\.\.([\d.]+) rows=([\d.]+) loops=(\d+)", index)
    groups = defaultdict(list)
    for run in load["runs"]:
        groups[run["workload"], run["workers"]].append(run)
    return {"load": load, "storage": storage, "footprint": footprint, "plans": timings, "groups": groups}


def test_evidence():
    constraints = RESULTS / "demo_constraints.tsv"
    health = RESULTS / "demo_health.tsv"
    web = RESULTS / "demo_app.json"
    pending = "Verification result pending."
    statuses = [pending, pending, pending]
    if constraints.exists():
        outcome = read_tsv(constraints, "passed")
        statuses[0] = f"{outcome['passed']} of {outcome['total']} database constraint checks passed."
    if health.exists():
        outcome = read_tsv(health, "checks")
        statuses[1] = f"{outcome['checks']} business checks, with {outcome['failed']} failures in the demo database."
    if web.exists():
        outcome = json.loads(web.read_text(encoding="utf-8"))
        statuses[2] = f"{outcome['status']}: {len(outcome['verified'])} route checks, including single-winner borrow and checkout races."
    return list(zip(("Database constraints", "Data health", "Web workflows"), statuses, strict=True))


def safe_link(value, pending):
    if isinstance(value, str) and value.startswith(("https://", "http://")):
        encoded = escape(value, quote=True)
        return f'<link color="#18675C" href="{encoded}">{encoded}</link>'
    return pending


def chrome(canvas, doc):
    width, height = A4
    canvas.setTitle("Booklol | DSC5003 Database Systems Project")
    canvas.setAuthor("Booklol project group")
    canvas.setFillColor(TEAL)
    canvas.rect(46, height - 37, 18, 2, fill=1, stroke=0)
    canvas.setFont(FONTS["Bold"], 8)
    canvas.drawString(72, height - 39, "BOOKLOL  /  DSC5003")
    canvas.setStrokeColor(LINE)
    canvas.line(46, 42, width - 46, 42)
    canvas.setFillColor(MUTED)
    canvas.setFont(FONTS["Body"], 8.5)
    canvas.drawString(46, 28, "Database Application Development")
    canvas.drawRightString(width - 46, 28, str(doc.page))


def overview(story, metadata):
    story.extend([
        Spacer(1, 19), p("DSC5003  /  TRACK 1", "tag"), p("Booklol", "title"),
        p("Inventory, lending and sales for a shared book collection", "h2"),
        p("A physical book can be available to borrow, on loan, offered for sale, sold or lost. "
          "When a bookshop and lending desk share the same collection, tracking those states in separate lists can make the same copy appear available twice. "
          "Booklol gives each copy one barcode and uses MySQL transactions to update its status alongside the corresponding loan, reservation or order."),
        p("Readers search the illustrated catalog by title, description or author, filter by category and availability, and sort by rating. They can borrow, renew, return or reserve books, "
          "manage reviews, and buy multiple copies in one simulated checkout. Clerks manage stock and consult overdue loans, circulation records and sales."),
        p("The demonstration seed contains 60 English-language works in 10 categories, 76 editions and 292 copies, with 17 members, 213 loans, "
          "21 reservations, 39 orders and 86 reviews. The catalog uses real titles and author credits. Store activity, prices and identifiers prefixed with DEMO-ISBN are synthetic."),
        p("Group information and contribution statement", "h2"),
    ])
    members = metadata.get("members") or [
        {"name": "Li Nan", "student_id": "—", "major": "—", "contribution": "—"},
        {"name": "Jia Honghao", "student_id": "—", "major": "—", "contribution": "—"},
        {"name": "Xiong Xinyue", "student_id": "—", "major": "—", "contribution": "—"},
        {"name": "Bai Yuanning", "student_id": "—", "major": "—", "contribution": "—"},
        {"name": "Feng Junyan", "student_id": "—", "major": "—", "contribution": "—"},
    ]
    story.append(table(["Name", "Student ID"],
                       [(member.get("name", "—"), member.get("student_id", "—")) for member in members],
                       [260, 180]))
    story.extend([p("Evaluation goals", "h2"),
                  p("Verify inventory rules under competing requests, measure throughput and tail latency as the number of concurrent clients grows, "
                    "and quantify the storage cost of both the deployed indexes and repeated catalog metadata."), PageBreak()])


def technical(story):
    story.extend([
        p("Technical design", "h1"),
        p("The application uses server-rendered Flask routes and Jinja templates, with HTML/CSS in the browser and PyMySQL connecting to MySQL 8.0. "
          "GET routes show the catalog, account and staff records. POST routes validate the session and request, execute a transaction and redirect to a fresh view. "
          "Staff can filter circulation and sales, inspect order details, and export the current filtered page as CSV."),
    ])
    architecture_png = FIGURES / "System-architecture.png"
    if architecture_png.exists():
        story.extend([figure(architecture_png),
                      p("Figure 1. System architecture: browser, Flask / Jinja application and MySQL / InnoDB storage.", "small")])
    else:
        story.append(architecture())
    story.extend([
        p("Inventory writes", "h2"),
        table(["Operation", "Atomic changes in MySQL"], [
            ("Borrow", "Lock work, then copy. Check available status, insert the loan and set the copy to on_loan."),
            ("Return", "Lock the same rows, close the exact active loan and transfer the copy to the first waiting member, or restore available status."),
            ("Renew", "Lock the work and copy. Extend by 30 days when the loan is current, below two renewals and no other member is waiting."),
            ("Reserve / cancel", "Lock the work. Create a unique waiting reservation when no copy is available. The owner can cancel a waiting reservation."),
            ("Bag checkout", "Lock the selected works and copies in order. Recheck for_sale, write one order with a price snapshot per copy, and mark all copies sold in one commit."),
            ("Staff inventory", "Register a barcode under an edition or edit a copy’s eligible status, condition and note. Newly borrowable stock can serve the queue head."),
        ], [105, 398]),
        p("Consistency and access", "h2"),
        p("All inventory routes acquire the work lock first. This serializes decisions about the same work and makes a FIFO transfer consistent with simultaneous reservations. "
          "Row locks and the generated unique key address different failure modes: the transaction coordinates changes across tables, and the unique key rejects a second open loan even when an insert bypasses the route."),
        p("The local identity selector uses seeded accounts. The application checks each role against the members table and validates CSRF tokens on POST requests. "
          "The bag stores selected copy IDs in the session. The receipt query checks the buyer’s member ID, and a conflict on any item rolls back the entire simulated sale."),
        PageBreak(),
    ])


def database(story):
    er = FIGURES / "ER-Chen.png"
    relational = FIGURES / "关系模型.png"
    story.extend([
        p("Database design", "h1"),
        p("A work can have multiple ISBN editions, and an edition can have multiple individually tracked copies. Authors and categories each have a many-to-many relationship with works. "
          "Loans and order items reference physical copies, whereas reservations and reviews reference works."),
    ])
    if er.exists():
        story.extend([figure(er),
                      p("Figure 2. Conceptual ER diagram in Chen notation. Underlined attributes are keys; the dashed attribute is derived.", "small")])
    if relational.exists():
        story.extend([figure(relational),
                      p("Figure 3. Relational schema with all 13 tables, all columns and crow's-foot cardinality.", "small")])
    story.extend([
        p("Normalization and stored state", "h2"),
        p("Core catalog relations follow third normal form for their modeled dependencies. The work owns the title and description, the edition owns ISBN, format, price and cover URL, "
          "and the copy owns the barcode, condition and state. Authors and categories are represented by keys in bridge tables. "
          "Order totals and copy status are stored operational values maintained with their dependent writes. The order-item price is a transaction snapshot. "
          "Overdue days are computed at query time."),
        p("Indexes and constraints", "h2"),
        p("The composite indexes on copies (edition_id, status), loans (return_date, due_date) and reservations (work_id, reserved_at) support availability, overdue filtering and queue access. "
          "Primary keys, foreign keys and CHECK constraints enforce structural and domain rules. Generated columns map closed loans and non-waiting reservations to NULL so unique secondary indexes can constrain only active keys."),
        PageBreak(),
    ])


def correctness(story, cases):
    story.extend([
        p("Correctness and query efficiency", "h1"),
        p("The seed covers all five copy states. The database tests exercise duplicate active loans and waiting reservations, invalid foreign keys and ranges, and the ability to reborrow a returned copy."),
        table(["Validation", "Evidence"], test_evidence(), [120, 383]),
        p("Example query and access path", "h2"),
        p("SELECT loan_id, copy_id, member_id, due_date<br/>FROM loans<br/>WHERE return_date IS NULL AND due_date &lt; @as_of;", "code"),
        p("The clerk view extends this predicate with joins to retrieve readers and works. For the access-path experiment, both statements select the same loan fields and use the same cutoff. "
          "The comparison uses IGNORE INDEX on the overdue index for one statement. EXPLAIN ANALYZE executes the query and reports the operator timing and observed rows."),
    ])
    observed = []
    for scale, case in cases.items():
        if case and len(case["plans"]) == 3:
            indexed, filtered, scan = case["plans"]
            observed.append((scale, indexed[1], f"{float(indexed[0]):.3f}", scan[1], f"{float(filtered[0]):.3f}"))
    if observed:
        story.extend([table(["Scale", "Result rows", "Indexed root ms", "Scan input rows", "Scan root ms"],
                            observed, [66, 96, 108, 116, 117]),
                      Spacer(1, 7), p("Root time to the last row, from one plan execution per condition. Raw operator trees and the cutoff date are in each index.tsv.", "small")])
    else:
        story.append(p("See index.tsv for raw plans and actual execution times when the experiments are run.", "small"))
    index_png = FIGURES / "Index-experiment.png"
    if index_png.exists():
        story.extend([Spacer(1, 7), figure(index_png),
                      p("Figure 4. Matched index experiment: index range scan versus full table scan on the same overdue predicate.", "small")])
    story.append(PageBreak())


def pressure(story, cases):
    story.append(p("Concurrent pressure test", "h1"))
    reference = cases.get("M") or cases.get("S")
    if reference:
        load = reference["load"]
        parameters = load["parameters"]
        server = load["server"]
        buffer_mib = int(server["innodb_buffer_pool_size"]) // 1048576
        story.append(p(f"MySQL {server['version']} and the PyMySQL load client ran on the same Windows machine over loopback. "
                       f"The host exposed {load['client']['logical_cpus']} logical CPUs and MySQL used a {buffer_mib} MiB buffer pool. "
                       f"Binary logging was {server['log_bin'].lower()} and innodb_flush_log_at_trx_commit was {server['innodb_flush_log_at_trx_commit']}. "
                       f"Each condition used {parameters['warmup_seconds']:g} s of warm-up and {parameters['duration_seconds']:g} s of measurement, "
                       f"repeated {parameters['repeats']} times in shuffled order. Each active worker owned one pre-established connection."))
    story.append(p("The read workload mixes copy availability and order history at 67:33. The mixed workload uses 60% availability, 30% order history and 10% synthetic borrow-return transactions. "
                   "Each write locks a copy and exercises both state changes, then removes its temporary loan before committing. "
                   "Latency includes driver execution, fetching and applicable commit time. The p95 is the 95th percentile among successful operations."))
    if (RESULTS / "pressure.png").exists():
        story.extend([figure(RESULTS / "pressure.png"), p("Figure 5. Median throughput and p95 across repeats. Shading shows the observed range.", "small")])
    if reference:
        observed = []
        for (workload, workers), runs in sorted(reference["groups"].items(), key=lambda group: (group[0][0] != "read", group[0][1])):
            if workers not in (1, 4, 16, 32):
                continue
            metrics = [f"{median(run[key] for run in runs if run[key] is not None):,.2f}" if any(run[key] is not None for run in runs) else "n/a"
                       for key in ("successful_ops_per_sec", "p95_ms", "p99_ms")]
            observed.append((workload.title(), workers, *metrics, sum(run["errors"] for run in runs)))
        if observed:
            story.extend([table(["Workload", "Clients", "Successes/s", "p95 ms", "p99 ms", "Errors"], observed,
                                [100, 65, 102, 78, 78, 80]), Spacer(1, 6)])
        completed = [case for case in cases.values() if case]
        runs = [run for case in completed for run in case["load"]["runs"]]
        attempts = sum(run["attempted"] for run in runs)
        errors = sum(run["errors"] for run in runs)
        warmup_errors = sum(run["warmup_errors"] for run in runs)
        error_codes = sum((Counter(run["error_codes"]) for run in runs), Counter())
        checked = all(case["load"]["integrity_before"] == case["load"]["integrity_after"] for case in completed)
        sizing = ", ".join(f"{label} {case['load']['dataset_rows']['works']:,} works / {case['load']['dataset_rows']['loans']:,} loans"
                           for label, case in cases.items() if case)
        error_labels = {"checkout_return:1213": "borrow/return deadlock 1213"}
        error_detail = ", ".join(f"{error_labels.get(code, code)} ({count})" for code, count in sorted(error_codes.items()))
        story.append(p(f"Table shows scale {'M' if cases.get('M') else 'S'}. The datasets contain {sizing}. "
                       f"The measured runs recorded {attempts:,} attempts, {errors:,} errors" + (f" ({error_detail})" if errors else "")
                       + f". The warm-up error count was {warmup_errors:,}. "
                       f"The before/after loan count and write-pool checks {'matched' if checked else 'differed'}.", "small"))
        grouped = reference["groups"]
        by_workload = {workload: {n: median(run["successful_ops_per_sec"] for run in runs)
                                  for (label, n), runs in grouped.items() if label == workload}
                       for workload in ("read", "mixed")}
        if all(by_workload.values()):
            read_peak = max(by_workload["read"], key=by_workload["read"].get)
            mixed_peak = max(by_workload["mixed"], key=by_workload["mixed"].get)
            story.append(p(f"The highest median throughput occurred at {read_peak} read clients and {mixed_peak} mixed clients. "
                           "The throughput and tail-latency curves should be read together when choosing a worker count.", "small"))
    else:
        story.append(p("Live throughput and tail latency measurements are pending.", "small"))
    story.append(PageBreak())


def storage(story, cases):
    story.extend([
        p("InnoDB storage efficiency", "h1"),
        p("The footprint experiment counts rows in all 13 application tables and reads fresh InnoDB metadata. DATA_LENGTH estimates clustered index allocation, which holds table rows and the primary key. "
          "INDEX_LENGTH estimates secondary index allocation. The totals exclude free tablespace and server log files [1]."),
        p("The design comparison loads identical work, edition and copy fields into three normalized tables and one flat per-copy table. All four use DYNAMIC row format and primary keys only. "
          "The generator creates two editions per work and three copies per edition. The flat table repeats metadata six times per work and three times per edition. "
          "The script checks coverage and field equality before measuring pages."),
    ])
    if (RESULTS / "storage.png").exists():
        story.extend([figure(RESULTS / "storage.png"), p("Figure 6. Deployed table allocation and equivalent catalog-only storage comparison.", "small")])
    rows = []
    for label, case in cases.items():
        if case:
            data = case["storage"]
            rows.append((label, f"{int(data['flat_copies']):,}", data["normalized_mib"], data["flat_mib"],
                         data["normalization_savings_pct"] + "%", data["mismatched_copy_rows"]))
    if rows:
        story.append(table(["Scale", "Copies", "Normalized MiB", "Flat MiB", "Savings", "Mismatches"],
                           rows, [53, 79, 103, 86, 90, 92]))
    if cases.get("M"):
        footprint = cases["M"]["footprint"]
        story.extend([Spacer(1, 7), p(f"The 13 scale-M application tables held {int(footprint[1]):,} rows and occupied "
                                     f"{footprint[5]} MiB of allocated pages. Secondary indexes accounted for {footprint[7]}%.", "small")])
    story.extend([
        p("What the comparison measures", "h2"),
        p("The normalized catalog stores repeated bibliographic fields once per work or edition and uses keys from each physical copy. "
          "Page allocation and fill vary with data size. The reported percentage applies to the generated catalog, whose cover URLs and copy notes are NULL. "
          "Application table totals separately include uniqueness and query-support indexes."),
        PageBreak(),
    ])


def finish(story, metadata):
    story.extend([
        p("Challenges and lessons learned", "h1"),
        p("Checking a status in the browser leaves a race between simultaneous readers. The server repeats the check while holding the inventory lock [3], and MySQL enforces the one-open-loan rule independently. "
          "The work-level lock simplifies the reservation workflow and also serializes writes to different copies of the same title."),
        p("The original single-session procedure wrapped queries in counts and used NOW() inside stored procedure calls. MySQL evaluates NOW() at statement start [2]. "
          "The pressure test uses a monotonic client timer and fetches results. After connection setup timed out in a pilot run, the final runs established the connection pool before starting the timed workload."),
        p("The same machine hosted the generator, client and server. The generated catalog has regular fan-out, and the workloads use brief warm-cache windows. "
          "The measured throughput reflects SQL operations on loopback, and the mixed test uses a synthetic transaction that restores logical state. HTTP latency and long-term growth would require additional measurement."),
        p("References", "h2"),
    ])
    refs = [
        ("MySQL 8.0 Reference Manual, INFORMATION_SCHEMA TABLES", "https://dev.mysql.com/doc/refman/8.0/en/information-schema-tables-table.html"),
        ("MySQL 8.0 Reference Manual, Date and Time Functions", "https://dev.mysql.com/doc/refman/8.0/en/date-and-time-functions.html"),
        ("MySQL 8.0 Reference Manual, InnoDB Locking Reads", "https://dev.mysql.com/doc/refman/8.0/en/innodb-locking-reads.html"),
    ]
    for index, (label, url) in enumerate(refs, 1):
        story.append(p(f'[{index}] <link href="{url}" color="#18675C">{label}</link>.', "small"))
    story.extend([
        p("Links to deliverables", "h2"),
        p("Source code repository &nbsp; " + safe_link(metadata.get("repository_url"), "Repository URL pending.")),
        p("Video demonstration &nbsp; " + safe_link(metadata.get("video_url"), "Accessible video URL pending.")),
        p("The clerk-only Database Experiments page reads recorded S and M results. Clerks can switch workload, compare throughput, p95 latency and storage, and download the load CSV and storage TSV.", "small"),
        p("The project folder includes source code, setup instructions, raw results and the demo walkthrough. "
          "Update the group roster, majors, contribution statement and accessible URLs in the report metadata before final submission.", "small"),
    ])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--metadata", type=Path, default=ROOT / "scripts" / "report_metadata.json")
    parser.add_argument("--output", type=Path, default=ROOT / "output" / "pdf" / "Booklol-report.pdf")
    args = parser.parse_args()
    metadata_path = args.metadata
    local_metadata = ROOT / "scripts" / "report_metadata.local.json"
    if metadata_path == parser.get_default("metadata") and local_metadata.exists():
        metadata_path = local_metadata
    metadata = json.loads(metadata_path.read_text(encoding="utf-8-sig")) if metadata_path.exists() else {}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    cases = {scale: load_case(scale) for scale in ("S", "M")}
    story = []
    overview(story, metadata)
    technical(story)
    database(story)
    correctness(story, cases)
    pressure(story, cases)
    storage(story, cases)
    finish(story, metadata)
    doc = SimpleDocTemplate(str(args.output), pagesize=A4, leftMargin=40, rightMargin=40, topMargin=57, bottomMargin=51)
    doc.build(story, onFirstPage=chrome, onLaterPages=chrome)


if __name__ == "__main__":
    main()
