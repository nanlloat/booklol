import os
import secrets
from contextlib import contextmanager
from functools import wraps
from pathlib import Path
from urllib.parse import urlsplit

import pymysql
from flask import (
    Flask,
    abort,
    flash,
    g,
    redirect,
    render_template,
    request,
    session,
    url_for,
)
from pymysql.cursors import DictCursor


DEMO_USERS = ("alice", "bob", "carol", "dave", "shop_clerk")
PAGE_SIZE = 12
CATALOG_SORTS = {
    "": "w.work_id",
    "featured": "w.work_id",
    "title": "w.title, w.work_id",
    "newest": "w.created_at DESC, w.work_id DESC",
    "rating": "rating DESC, w.title, w.work_id",
}
CATALOG_AVAILABILITY = {
    "": ("", ()),
    "borrowable": ("EXISTS", ("available",)),
    "sellable": ("EXISTS", ("for_sale",)),
    "unavailable": ("NOT EXISTS", ("available",)),
}


class StockConflict(Exception):
    pass


def connection():
    if "db" not in g:
        g.db = pymysql.connect(
            host=os.environ.get("BOOKLOL_DB_HOST", "127.0.0.1"),
            port=int(os.environ.get("BOOKLOL_DB_PORT", "3306")),
            user=os.environ.get("BOOKLOL_DB_USER", "root"),
            password=os.environ.get("BOOKLOL_DB_PASSWORD", ""),
            database=os.environ.get("BOOKLOL_DB_NAME", "booklol"),
            charset="utf8mb4",
            collation="utf8mb4_general_ci",
            cursorclass=DictCursor,
            autocommit=True,
            connect_timeout=5,
        )
    return g.db


def rows(query, params=()):
    with connection().cursor() as cursor:
        cursor.execute(query, params)
        return cursor.fetchall()


@contextmanager
def transaction():
    db = connection()
    db.begin()
    try:
        with db.cursor() as cursor:
            yield cursor
        db.commit()
    except BaseException:
        db.rollback()
        raise


def require_role(role):
    def decorate(view):
        @wraps(view)
        def restricted(*args, **kwargs):
            if g.viewer is None or g.viewer["role"] != role:
                abort(403)
            return view(*args, **kwargs)

        return restricted

    return decorate


def lock_work(cursor, work_id):
    # A work is the shared lock for both inventory and its reservation queue.
    cursor.execute("SELECT work_id FROM works WHERE work_id = %s FOR UPDATE", (work_id,))
    if cursor.fetchone() is None:
        abort(404)


def lock_copy(cursor, work_id, copy_id):
    lock_work(cursor, work_id)
    cursor.execute(
        """
        SELECT c.copy_id, c.status, e.list_price
        FROM copies c JOIN editions e ON e.edition_id = c.edition_id
        WHERE c.copy_id = %s AND e.work_id = %s
        FOR UPDATE OF c
        """,
        (copy_id, work_id),
    )
    copy = cursor.fetchone()
    if copy is None:
        abort(404)
    return copy


def open_loan(cursor, copy_id, member_id):
    cursor.execute(
        """
        INSERT INTO loans (copy_id, member_id, loan_date, due_date)
        VALUES (%s, %s, CURRENT_DATE, CURRENT_DATE + INTERVAL 30 DAY)
        """,
        (copy_id, member_id),
    )
    cursor.execute("UPDATE copies SET status = 'on_loan' WHERE copy_id = %s", (copy_id,))


def offer_to_queue(cursor, work_id, copy_id):
    cursor.execute(
        """
        SELECT reservation_id, member_id FROM reservations
        WHERE work_id = %s AND status = 'waiting'
        ORDER BY reserved_at, reservation_id LIMIT 1 FOR UPDATE
        """,
        (work_id,),
    )
    waiting = cursor.fetchone()
    if waiting is None:
        return False
    open_loan(cursor, copy_id, waiting["member_id"])
    cursor.execute("UPDATE reservations SET status = 'converted' WHERE reservation_id = %s", (waiting["reservation_id"],))
    return True


def cover_image(value):
    if value:
        # Local files are produced by scripts/cache_covers.py so the demo works offline.
        if value.startswith("/static/covers/"):
            return value
        try:
            url = urlsplit(value)
        except ValueError:
            return ""
        if url.scheme == "https" and url.netloc == "covers.openlibrary.org":
            return value
    return ""


def create_app():
    if __package__:
        from .benchmarks import benchmarks
        from .commerce import create_paid_order, forget_purchased_copies, register_commerce
        from .staff import register_staff
    else:
        from benchmarks import benchmarks
        from commerce import create_paid_order, forget_purchased_copies, register_commerce
        from staff import register_staff

    app = Flask(__name__)
    app.config.update(
        SECRET_KEY=os.environ.get("BOOKLOL_SECRET_KEY") or secrets.token_hex(32),
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Lax",
        MAX_CONTENT_LENGTH=8 * 1024,
    )
    app.jinja_env.filters["cover_image"] = cover_image

    stylesheet = Path(app.static_folder) / "style.css"

    @app.context_processor
    def stylesheet_version():
        return {"stylesheet_version": stylesheet.stat().st_mtime_ns}

    @app.teardown_appcontext
    def close_connection(_error):
        db = g.pop("db", None)
        if db is not None:
            db.close()

    @app.before_request
    def load_viewer():
        if request.endpoint == "static":
            return
        if "csrf" not in session:
            session["csrf"] = secrets.token_urlsafe(32)
        if request.method == "POST" and not secrets.compare_digest(
            request.form.get("csrf", "").encode(), session["csrf"].encode()
        ):
            abort(400)
        g.viewer = None
        username = session.get("demo_user")
        if username in DEMO_USERS:
            result = rows(
                "SELECT member_id, username, display_name, role FROM members WHERE username = %s",
                (username,),
            )
            if result:
                g.viewer = result[0]

    @app.get("/")
    def catalog():
        term = request.args.get("q", "").strip()[:100]
        category = request.args.get("category", type=int)
        sort = request.args.get("sort", "")
        if sort not in CATALOG_SORTS:
            sort = ""
        availability = request.args.get("availability", "")
        if availability not in CATALOG_AVAILABILITY:
            availability = ""
        pattern = "%" + term.replace("!", "!!").replace("%", "!%").replace("_", "!_") + "%"
        filters = """
            FROM works w
            WHERE (%s = '' OR w.title LIKE %s ESCAPE '!' OR w.description LIKE %s ESCAPE '!'
                   OR EXISTS (
                       SELECT 1 FROM work_authors wa JOIN authors a USING (author_id)
                       WHERE wa.work_id = w.work_id AND a.name LIKE %s ESCAPE '!'))
              AND (%s IS NULL OR EXISTS (
                  SELECT 1 FROM work_categories wc
                  WHERE wc.work_id = w.work_id AND wc.category_id = %s))
        """
        exists, status_params = CATALOG_AVAILABILITY[availability]
        if exists:
            filters += f""" AND {exists} (
                SELECT 1 FROM editions e JOIN copies c USING (edition_id)
                WHERE e.work_id = w.work_id AND c.status = %s)
            """
        params = (term, pattern, pattern, pattern, category, category, *status_params)
        result_count = rows("SELECT COUNT(*) AS count " + filters, params)[0]["count"]
        last_page = max(1, (result_count + PAGE_SIZE - 1) // PAGE_SIZE)
        page = min(last_page, max(1, request.args.get("page", 1, type=int)))
        books = rows(
            f"""
            SELECT w.work_id, w.title, w.description, w.first_publish_year,
                   (SELECT GROUP_CONCAT(a.name ORDER BY wa.author_order, a.author_id SEPARATOR ' / ')
                    FROM work_authors wa JOIN authors a USING (author_id)
                    WHERE wa.work_id = w.work_id) AS authors,
                   (SELECT e.cover_url FROM editions e WHERE e.work_id = w.work_id
                    AND e.cover_url IS NOT NULL ORDER BY e.edition_id LIMIT 1) AS cover_url,
                   (SELECT COUNT(*) FROM editions e JOIN copies c USING (edition_id)
                    WHERE e.work_id = w.work_id AND c.status = 'available') AS borrowable,
                   (SELECT COUNT(*) FROM editions e JOIN copies c USING (edition_id)
                    WHERE e.work_id = w.work_id AND c.status = 'for_sale') AS sellable,
                   (SELECT MIN(e.list_price) FROM editions e JOIN copies c USING (edition_id)
                    WHERE e.work_id = w.work_id AND c.status = 'for_sale') AS min_price,
                   (SELECT ROUND(AVG(r.rating), 2) FROM reviews r WHERE r.work_id = w.work_id) AS rating
            {filters}
            ORDER BY {CATALOG_SORTS[sort]} LIMIT %s OFFSET %s
            """,
            (*params, PAGE_SIZE, (page - 1) * PAGE_SIZE),
        )
        categories = rows("""
            SELECT cat.category_id, cat.name, COUNT(wc.work_id) AS work_count
            FROM categories cat LEFT JOIN work_categories wc USING (category_id)
            GROUP BY cat.category_id, cat.name ORDER BY cat.name
        """)
        show_featured = not (term or category is not None or availability or sort not in {"", "featured"} or page != 1)
        inventory = rows("""
            SELECT COUNT(CASE WHEN status = 'available' THEN 1 END) AS borrowable,
                   COUNT(CASE WHEN status = 'for_sale' THEN 1 END) AS sellable
            FROM copies
        """)[0] if show_featured else {}
        return render_template(
            "catalog.html", books=books, categories=categories, term=term,
            selected_category=category, page=page, has_next=page < last_page,
            total_pages=last_page, featured=books[:3] if show_featured else (),
            total_books=result_count if show_featured else None, inventory=inventory,
            availability=availability, sort=sort, result_count=result_count,
        )

    @app.get("/works/<int:work_id>")
    def work(work_id):
        result = rows(
            """
            SELECT w.*,
                   (SELECT GROUP_CONCAT(a.name ORDER BY wa.author_order, a.author_id SEPARATOR ' / ')
                    FROM work_authors wa JOIN authors a USING (author_id)
                    WHERE wa.work_id = w.work_id) AS authors,
                   (SELECT GROUP_CONCAT(ct.name ORDER BY ct.name SEPARATOR ' / ')
                    FROM work_categories wc JOIN categories ct USING (category_id)
                    WHERE wc.work_id = w.work_id) AS categories,
                   (SELECT ROUND(AVG(r.rating), 2) FROM reviews r WHERE r.work_id = w.work_id) AS rating,
                   (SELECT COUNT(*) FROM reviews r WHERE r.work_id = w.work_id) AS review_count
            FROM works w WHERE w.work_id = %s
            """,
            (work_id,),
        )
        if not result:
            abort(404)
        copies = rows(
            """
            SELECT c.copy_id, c.barcode, c.copy_condition, c.status, e.isbn,
                   e.publisher, e.format, e.list_price, e.cover_url
            FROM editions e JOIN copies c USING (edition_id)
            WHERE e.work_id = %s ORDER BY e.edition_id, c.copy_id
            """,
            (work_id,),
        )
        queue = rows(
            """
            SELECT ROW_NUMBER() OVER (ORDER BY r.reserved_at, r.reservation_id) AS position,
                   r.member_id, r.reserved_at
            FROM reservations r WHERE r.work_id = %s AND r.status = 'waiting'
            ORDER BY r.reserved_at, r.reservation_id
            """,
            (work_id,),
        )
        reviews = rows(
            """
            SELECT r.rating, r.comment, r.created_at, m.display_name
            FROM reviews r JOIN members m USING (member_id)
            WHERE r.work_id = %s ORDER BY r.created_at DESC, r.review_id DESC LIMIT 12
            """,
            (work_id,),
        )
        viewer_review = None
        if g.viewer and g.viewer["role"] == "reader":
            own = rows(
                "SELECT rating, comment FROM reviews WHERE work_id = %s AND member_id = %s",
                (work_id, g.viewer["member_id"]),
            )
            viewer_review = own[0] if own else None
        return render_template(
            "work.html", book=result[0], copies=copies, queue=queue,
            reviews=reviews, viewer_review=viewer_review,
        )

    @app.post("/demo-session")
    def demo_session():
        username = request.form.get("username", "")
        if username and username not in DEMO_USERS:
            abort(400)
        session.clear()
        if username:
            session["demo_user"] = username
        work_id = request.form.get("work_id", type=int)
        if work_id and username != "shop_clerk":
            return redirect(url_for("work", work_id=work_id), code=303)
        if username == "shop_clerk":
            return redirect(url_for("staff.dashboard"), code=303)
        return redirect(url_for("catalog"), code=303)

    @app.post("/works/<int:work_id>/copies/<int:copy_id>/borrow")
    @require_role("reader")
    def borrow(work_id, copy_id):
        with transaction() as cursor:
            copy = lock_copy(cursor, work_id, copy_id)
            if copy["status"] != "available":
                raise StockConflict("This copy cannot be borrowed right now.")
            open_loan(cursor, copy_id, g.viewer["member_id"])
        flash("Borrowed. Due in 30 days.", "success")
        return redirect(url_for("account"), code=303)

    @app.post("/works/<int:work_id>/copies/<int:copy_id>/checkout")
    @require_role("reader")
    def checkout(work_id, copy_id):
        with transaction() as cursor:
            copy = lock_copy(cursor, work_id, copy_id)
            if copy["status"] != "for_sale":
                raise StockConflict("This copy is not for sale right now.")
            create_paid_order(cursor, g.viewer["member_id"], [copy])
        forget_purchased_copies({copy_id})
        flash("Checkout complete. Sale prices recorded.", "success")
        return redirect(url_for("account"), code=303)

    @app.post("/works/<int:work_id>/reserve")
    @require_role("reader")
    def reserve(work_id):
        with transaction() as cursor:
            lock_work(cursor, work_id)
            cursor.execute(
                """
                SELECT c.copy_id FROM editions e JOIN copies c USING (edition_id)
                WHERE e.work_id = %s AND c.status = 'available' LIMIT 1
                """,
                (work_id,),
            )
            if cursor.fetchone() is not None:
                raise StockConflict("This title already has borrowable copies.")
            cursor.execute(
                "INSERT INTO reservations (work_id, member_id) VALUES (%s, %s)",
                (work_id, g.viewer["member_id"]),
            )
        flash("Added to the reservation queue.", "success")
        return redirect(url_for("work", work_id=work_id), code=303)

    @app.post("/works/<int:work_id>/reservations/<int:reservation_id>/cancel")
    @require_role("reader")
    def cancel_reservation(work_id, reservation_id):
        with transaction() as cursor:
            lock_work(cursor, work_id)
            cursor.execute(
                """
                UPDATE reservations SET status = 'cancelled'
                WHERE reservation_id = %s AND work_id = %s AND member_id = %s AND status = 'waiting'
                """,
                (reservation_id, work_id, g.viewer["member_id"]),
            )
            if cursor.rowcount != 1:
                raise StockConflict("This reservation has changed or belongs to another reader.")
        flash("Reservation cancelled.", "success")
        return redirect(url_for("account", _anchor="reservations"), code=303)

    @app.post("/works/<int:work_id>/review")
    @require_role("reader")
    def save_review(work_id):
        rating = request.form.get("rating", type=int)
        comment = request.form.get("comment", "").strip()
        if rating not in range(1, 6) or len(comment) > 300:
            return render_template("error.html", heading="Check your review", message="Rating must be between 1 and 5. Review text is limited to 300 characters."), 400
        with transaction() as cursor:
            lock_work(cursor, work_id)
            cursor.execute(
                """
                INSERT INTO reviews (work_id, member_id, rating, comment) VALUES (%s, %s, %s, %s)
                ON DUPLICATE KEY UPDATE rating = %s, comment = %s
                """,
                (work_id, g.viewer["member_id"], rating, comment or None, rating, comment or None),
            )
        flash("Review saved.", "success")
        return redirect(url_for("work", work_id=work_id, _anchor="reviews"), code=303)

    @app.get("/account")
    @require_role("reader")
    def account():
        member_id = g.viewer["member_id"]
        loans = rows(
            """
            SELECT l.loan_id, w.work_id, w.title, c.barcode, c.copy_id,
                   l.loan_date, l.due_date, l.return_date, l.renew_count,
                   CASE WHEN l.return_date IS NULL THEN GREATEST(0, DATEDIFF(CURRENT_DATE, l.due_date))
                        ELSE 0 END AS overdue_days
            FROM loans l JOIN copies c USING (copy_id) JOIN editions e USING (edition_id)
            JOIN works w USING (work_id)
            WHERE l.member_id = %s
            ORDER BY l.return_date IS NOT NULL, l.loan_date DESC, l.loan_id DESC LIMIT 50
            """,
            (member_id,),
        )
        orders = rows(
            """
            SELECT o.order_id, o.status, o.total_amount, o.created_at,
                   COUNT(oi.copy_id) AS item_count, COALESCE(SUM(oi.unit_price), 0) AS item_total
            FROM orders o LEFT JOIN order_items oi USING (order_id)
            WHERE o.member_id = %s GROUP BY o.order_id, o.status, o.total_amount, o.created_at
            ORDER BY o.created_at DESC, o.order_id DESC LIMIT 50
            """,
            (member_id,),
        )
        reservations = rows(
            """
            WITH waiting AS (
                SELECT reservation_id, ROW_NUMBER() OVER (
                    PARTITION BY work_id ORDER BY reserved_at, reservation_id
                ) AS position
                FROM reservations WHERE status = 'waiting'
            )
            SELECT r.reservation_id, r.work_id, w.title, r.reserved_at, r.status, waiting.position
            FROM reservations r JOIN works w USING (work_id) LEFT JOIN waiting USING (reservation_id)
            WHERE r.member_id = %s
            ORDER BY (r.status = 'waiting') DESC, r.reserved_at DESC, r.reservation_id DESC LIMIT 50
            """,
            (member_id,),
        )
        reviews = rows(
            """
            SELECT w.work_id, w.title, r.rating, r.comment, r.created_at
            FROM reviews r JOIN works w USING (work_id)
            WHERE r.member_id = %s ORDER BY r.created_at DESC, r.review_id DESC LIMIT 50
            """,
            (member_id,),
        )
        return render_template("account.html", loans=loans, orders=orders, reservations=reservations, reviews=reviews)

    @app.post("/works/<int:work_id>/copies/<int:copy_id>/renew")
    @require_role("reader")
    def renew_loan(work_id, copy_id):
        loan_id = request.form.get("loan_id", type=int)
        if loan_id is None:
            abort(400)
        member_id = g.viewer["member_id"]
        with transaction() as cursor:
            lock_copy(cursor, work_id, copy_id)
            cursor.execute(
                "SELECT 1 FROM reservations WHERE work_id = %s AND status = 'waiting' AND member_id <> %s LIMIT 1",
                (work_id, member_id),
            )
            if cursor.fetchone():
                raise StockConflict("Another reader is waiting for this title. Return it by the original due date.")
            cursor.execute(
                """
                UPDATE loans SET due_date = due_date + INTERVAL 30 DAY, renew_count = renew_count + 1
                WHERE open_copy_id = %s AND member_id = %s AND loan_id = %s
                  AND due_date >= CURRENT_DATE AND renew_count < 2
                """,
                (copy_id, member_id, loan_id),
            )
            if cursor.rowcount != 1:
                raise StockConflict("The loan must be current, not overdue, and renewed fewer than twice.")
        flash("Renewed. Due date extended by 30 days.", "success")
        return redirect(url_for("account"), code=303)

    @app.post("/works/<int:work_id>/copies/<int:copy_id>/return")
    @require_role("reader")
    def return_copy(work_id, copy_id):
        loan_id = request.form.get("loan_id", type=int)
        if loan_id is None:
            abort(400)
        with transaction() as cursor:
            copy = lock_copy(cursor, work_id, copy_id)
            if copy["status"] != "on_loan":
                raise StockConflict("This copy has no open loan.")
            cursor.execute(
                """
                UPDATE loans SET return_date = CURRENT_DATE
                WHERE open_copy_id = %s AND member_id = %s AND loan_id = %s
                """,
                (copy_id, g.viewer["member_id"], loan_id),
            )
            if cursor.rowcount != 1:
                raise StockConflict("The loan has changed or does not belong to you.")
            transferred = offer_to_queue(cursor, work_id, copy_id)
            if not transferred:
                cursor.execute("UPDATE copies SET status = 'available' WHERE copy_id = %s", (copy_id,))
        flash("Returned. The copy went to the first reader in the queue." if transferred else "Returned. The copy is available again.", "success")
        return redirect(url_for("account"), code=303)

    @app.get("/staff/overdue")
    @require_role("clerk")
    def overdue():
        overdue_loans = rows(
            """
            SELECT m.display_name, m.email, w.title, w.work_id, c.barcode,
                   l.loan_date, l.due_date, DATEDIFF(CURRENT_DATE, l.due_date) AS overdue_days
            FROM loans l JOIN members m USING (member_id)
            JOIN copies c USING (copy_id) JOIN editions e USING (edition_id) JOIN works w USING (work_id)
            WHERE l.return_date IS NULL AND l.due_date < CURRENT_DATE
            ORDER BY l.due_date, l.loan_id LIMIT 100
            """
        )
        return render_template("overdue.html", loans=overdue_loans)

    @app.errorhandler(StockConflict)
    def stock_conflict(error):
        return render_template("error.html", heading="Conflict", message=str(error)), 409

    @app.errorhandler(pymysql.MySQLError)
    def database_error(error):
        if isinstance(error, pymysql.IntegrityError) and error.args[0] == 1062:
            return render_template("error.html", heading="Conflict", message="An identical active loan or reservation already exists."), 409
        if error.args[0] in (1205, 1213):
            return render_template("error.html", heading="Busy", message="The transaction was rolled back. Please try again."), 409
        app.logger.error("Database request failed", exc_info=error)
        return render_template("error.html", heading="Database unavailable", message="Check the database connection and that the schema is loaded."), 503

    app.register_blueprint(benchmarks)
    register_commerce(
        app, require_role=require_role, rows=rows, transaction=transaction,
        lock_copy=lock_copy, stock_conflict=StockConflict,
    )
    register_staff(
        app, require_role=require_role, rows=rows, transaction=transaction,
        lock_work=lock_work, lock_copy=lock_copy, offer_to_queue=offer_to_queue, stock_conflict=StockConflict,
    )

    return app


app = create_app()

if __name__ == "__main__":
    app.run(host="127.0.0.1", port=int(os.environ.get("BOOKLOL_HTTP_PORT", "5000")))
