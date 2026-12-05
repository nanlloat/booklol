from decimal import Decimal

from flask import abort, flash, g, redirect, render_template, session, url_for


CART_LIMIT = 12
ORDER_STATUS = {"pending": "Pending", "paid": "Paid", "cancelled": "Cancelled"}


def forget_purchased_copies(copy_ids):
    items = session.get("cart", [])
    remaining = [item for item in items if item[1] not in copy_ids]
    if len(items) != len(remaining):
        session["cart"] = remaining


def create_paid_order(cursor, member_id, copies):
    total = sum((copy["list_price"] for copy in copies), Decimal("0.00"))
    cursor.execute(
        """
        INSERT INTO orders (member_id, status, total_amount, paid_at)
        VALUES (%s, 'paid', %s, CURRENT_TIMESTAMP)
        """,
        (member_id, total),
    )
    order_id = cursor.lastrowid
    cursor.executemany(
        "INSERT INTO order_items (order_id, copy_id, unit_price) VALUES (%s, %s, %s)",
        [(order_id, copy["copy_id"], copy["list_price"]) for copy in copies],
    )
    cursor.executemany(
        "UPDATE copies SET status = 'sold' WHERE copy_id = %s",
        [(copy["copy_id"],) for copy in copies],
    )
    return order_id


def register_commerce(app, *, require_role, rows, transaction, lock_copy, stock_conflict):
    @app.context_processor
    def cart_badge():
        return {"cart_count": len(session.get("cart", []))}

    @app.get("/cart")
    @require_role("reader")
    def cart():
        selected = session.get("cart", [])
        items = []
        if selected:
            copy_ids = tuple(copy_id for _, copy_id in selected)
            placeholders = ", ".join(["%s"] * len(copy_ids))
            current = {
                item["copy_id"]: item for item in rows(
                    f"""
                    SELECT c.copy_id, c.barcode, c.status, w.work_id, w.title, e.format,
                           e.isbn, e.list_price, e.cover_url
                    FROM copies c JOIN editions e USING (edition_id) JOIN works w USING (work_id)
                    WHERE c.copy_id IN ({placeholders})
                    """,
                    copy_ids,
                )
            }
            items = [
                current.get(copy_id, {"copy_id": copy_id, "work_id": work_id, "title": "Book removed", "status": "missing"})
                for work_id, copy_id in selected
            ]
        available = [item for item in items if item["status"] == "for_sale"]
        total = sum((item["list_price"] for item in available), Decimal("0.00"))
        return render_template("cart.html", items=items, available=available, total=total)

    @app.post("/works/<int:work_id>/copies/<int:copy_id>/cart")
    @require_role("reader")
    def add_to_cart(work_id, copy_id):
        copies = rows(
            """
            SELECT c.status FROM copies c JOIN editions e USING (edition_id)
            WHERE c.copy_id = %s AND e.work_id = %s
            """,
            (copy_id, work_id),
        )
        if not copies:
            abort(404)
        if copies[0]["status"] != "for_sale":
            raise stock_conflict("This copy is not for sale right now.")
        items = session.get("cart", [])
        if any(item[1] == copy_id for item in items):
            flash("This copy is already in your bag.", "success")
        elif len(items) >= CART_LIMIT:
            raise stock_conflict(f"Your bag holds at most {CART_LIMIT} copies. Check out or remove one first.")
        else:
            session["cart"] = [*items, [work_id, copy_id]]
            flash("Added to your bag.", "success")
        return redirect(url_for("work", work_id=work_id), code=303)

    @app.post("/cart/items/<int:copy_id>/remove")
    @require_role("reader")
    def remove_from_cart(copy_id):
        forget_purchased_copies({copy_id})
        return redirect(url_for("cart"), code=303)

    @app.post("/cart/checkout")
    @require_role("reader")
    def checkout_cart():
        items = session.get("cart", [])
        if not items:
            return redirect(url_for("cart"), code=303)

        # Match the inventory lock order and check the full basket before writing the order.
        with transaction() as cursor:
            copies = []
            for work_id, copy_id in sorted(items):
                copy = lock_copy(cursor, work_id, copy_id)
                if copy["status"] != "for_sale":
                    raise stock_conflict("Some copies in your bag are no longer for sale. Remove them to check out.")
                copies.append(copy)
            order_id = create_paid_order(cursor, g.viewer["member_id"], copies)
        session.pop("cart", None)
        flash("Checkout complete. Order created.", "success")
        return redirect(url_for("order_details", order_id=order_id), code=303)

    @app.get("/account/orders/<int:order_id>")
    @require_role("reader")
    def order_details(order_id):
        orders = rows(
            """
            SELECT order_id, status, total_amount, created_at, paid_at
            FROM orders WHERE order_id = %s AND member_id = %s
            """,
            (order_id, g.viewer["member_id"]),
        )
        if not orders:
            abort(404)
        items = rows(
            """
            SELECT w.work_id, w.title, e.isbn, e.format, e.cover_url, c.barcode, oi.unit_price
            FROM order_items oi JOIN copies c USING (copy_id) JOIN editions e USING (edition_id)
            JOIN works w USING (work_id) WHERE oi.order_id = %s ORDER BY oi.copy_id
            """,
            (order_id,),
        )
        order = orders[0]
        return render_template("order_details.html", order=order, status_label=ORDER_STATUS[order["status"]], items=items)
