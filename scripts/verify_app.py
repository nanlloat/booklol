"""Verify Booklol's web and database paths on a fresh demonstration database."""

import argparse
import json
import os
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from threading import Barrier


PROJECT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT))

from app.app import app, rows
from markupsafe import escape


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def sql(query, params=()):
    with app.app_context():
        return rows(query, params)


def csrf(client):
    with client.session_transaction() as session:
        return session["csrf"]


def select_user(client, user):
    require(client.get("/").status_code == 200, "The catalog did not load.")
    response = client.post("/demo-session", data={"username": user, "csrf": csrf(client)})
    require(response.status_code == 303, f"Could not select {user}.")
    require(client.get(response.location).status_code == 200, f"Could not load {user}'s destination.")


def post(client, path, **form):
    return client.post(path, data={"csrf": csrf(client), **form})


def expect(response, status=200, text=None):
    require(response.status_code == status, f"Expected HTTP {status}, got {response.status_code}.")
    if text:
        require(text in response.get_data(as_text=True), f"Expected the page to show {text!r}.")


def copy_info(barcode):
    result = sql(
        """
        SELECT c.copy_id, c.status, c.copy_condition, c.note, e.work_id, e.list_price, e.isbn
        FROM copies c JOIN editions e USING (edition_id) WHERE c.barcode = %s
        """,
        (barcode,),
    )
    require(len(result) == 1, f"Missing seeded copy {barcode}.")
    return result[0]


def copy_action(copy, action):
    return f"/works/{copy['work_id']}/copies/{copy['copy_id']}/{action}"


def current_loan(copy):
    return sql(
        """
        SELECT l.loan_id, l.due_date, l.renew_count, m.username FROM loans l JOIN members m USING (member_id)
        WHERE l.open_copy_id = %s
        """,
        (copy["copy_id"],),
    )


def simultaneous(action):
    users = ("alice", "bob")
    clients = [app.test_client() for _ in users]
    for client, user in zip(clients, users):
        select_user(client, user)
    gate = Barrier(len(users), timeout=10)

    def claim(client):
        gate.wait()
        return post(client, action).status_code

    with ThreadPoolExecutor(max_workers=len(users)) as executor:
        outcomes = list(executor.map(claim, clients))
    require(sorted(outcomes) == [303, 409], f"Expected one success and one conflict, got {outcomes}.")
    winner = outcomes.index(303)
    return users[winner], clients[winner], clients[1 - winner], dict(zip(users, outcomes))


def verify_cart(alice, verified):
    first, stale, replacement = sql("""
        SELECT c.copy_id, c.barcode, e.work_id, e.list_price
        FROM copies c JOIN editions e USING (edition_id)
        WHERE c.status = 'for_sale' ORDER BY c.copy_id LIMIT 3
    """)
    bob = app.test_client()
    select_user(bob, "bob")
    expect(post(alice, copy_action(first, "cart")), 303)
    expect(post(alice, copy_action(first, "cart")), 303)
    expect(post(alice, copy_action(stale, "cart")), 303)
    expect(alice.get("/cart"), text=first["barcode"])
    expect(bob.get("/cart"), text="Your bag is empty")

    expect(post(bob, copy_action(stale, "checkout")), 303)
    count_sql = "SELECT COUNT(*) AS orders FROM orders JOIN members USING (member_id) WHERE username = 'alice'"
    before = sql(count_sql)
    expect(post(alice, "/cart/checkout"), 409)
    require(sql(count_sql) == before and copy_info(first["barcode"])["status"] == "for_sale",
            "A basket with an unavailable copy must not create a partial sale.")
    verified.append("cart_rejects_partial_sale_when_a_copy_is_no_longer_available")

    expect(post(alice, f"/cart/items/{stale['copy_id']}/remove"), 303)
    expect(post(alice, copy_action(replacement, "cart")), 303)
    checkout = post(alice, "/cart/checkout")
    expect(checkout, 303)
    order_id = int(checkout.location.rsplit("/", 1)[-1])
    expect(alice.get(checkout.location), text=replacement["barcode"])
    expect(bob.get(checkout.location), 404)
    expect(alice.get("/cart"), text="Your bag is empty")
    items = sql("""
        SELECT m.username, o.total_amount, oi.copy_id, oi.unit_price, c.status
        FROM orders o JOIN members m USING (member_id) JOIN order_items oi USING (order_id)
        JOIN copies c USING (copy_id) WHERE o.order_id = %s
    """, (order_id,))
    expected_prices = {copy["copy_id"]: copy["list_price"] for copy in (first, replacement)}
    require(len(items) == 2 and {row["copy_id"]: row["unit_price"] for row in items} == expected_prices
            and all(row["username"] == "alice" and row["status"] == "sold"
                    and row["total_amount"] == sum(expected_prices.values()) for row in items),
            "Cart checkout did not persist two unique sold copies with their matching prices.")
    verified.append("multi_copy_checkout_with_price_snapshots_and_private_order_details")
    return order_id


def verify(result):
    borrow_copy = copy_info("CP-0008")
    sale_copy = copy_info("CP-0011")
    overdue_copy = copy_info("CP-0001")
    counts = sql("""
        SELECT (SELECT COUNT(*) FROM works) AS works, (SELECT COUNT(*) FROM copies) AS copies,
               (SELECT COUNT(*) FROM loans) AS loans,
               (SELECT COUNT(*) FROM works WHERE language <> 'en') AS non_english
    """)[0]
    require(
        counts["works"] >= 50 and counts["copies"] > 24 and counts["loans"] > 8 and not counts["non_english"]
        and [borrow_copy["status"], sale_copy["status"], overdue_copy["status"]] == ["available", "for_sale", "on_loan"],
        "Expected a fresh demo schema and seed. Reset an isolated demo database before testing.",
    )
    result["initial_counts"] = counts
    verified = result["verified"]

    alice = app.test_client()
    featured_book = sql("""
        SELECT w.title, a.name FROM works w JOIN work_authors wa USING (work_id)
        JOIN authors a USING (author_id) WHERE w.work_id = %s ORDER BY wa.author_order LIMIT 1
    """, (overdue_copy["work_id"],))[0]
    expect(alice.get("/", query_string={"q": featured_book["name"]}), text=str(escape(featured_book["title"])))
    literal_search = alice.get("/", query_string={"q": "%"})
    expect(literal_search)
    require(str(escape(featured_book["title"])) not in literal_search.get_data(as_text=True), "Search interpreted a literal % as a wildcard.")
    expect(alice.get("/", query_string={"availability": "sellable", "sort": "rating"}))
    expect(alice.get("/", query_string={"availability": "borrowable", "sort": "title", "page": 2}))
    expect(alice.get(f"/works/{borrow_copy['work_id']}"), text="CP-0008")
    expect(alice.get("/staff/overdue"), 403)
    expect(alice.post("/demo-session", data={"username": "alice"}), 400)
    select_user(alice, "alice")
    expect(alice.get("/account"), text="118.00")
    expect(alice.get("/staff/overdue"), 403)
    clerk = app.test_client()
    select_user(clerk, "shop_clerk")
    expect(clerk.get("/staff"))
    expect(alice.get("/staff/inventory"), 403)
    expect(clerk.get("/staff/overdue"), text="CP-0001")
    expect(clerk.get("/account"), 403)
    verified.extend(["catalog_search_and_details", "role_checks_and_csrf", "reader_account_and_clerk_overdue"])

    borrow_url = copy_action(borrow_copy, "borrow")
    return_url = copy_action(borrow_copy, "return")
    winner, borrower, other_reader, statuses = simultaneous(borrow_url)
    active = current_loan(borrow_copy)
    require(len(active) == 1 and active[0]["username"] == winner, "Active loan did not match the HTTP winner.")
    loan_id = active[0]["loan_id"]
    due_date = active[0]["due_date"]
    require(copy_info("CP-0008")["status"] == "on_loan", "Borrow did not update inventory.")
    renew_url = copy_action(borrow_copy, "renew")
    expect(post(other_reader, renew_url, loan_id=loan_id), 409)
    expect(post(borrower, renew_url, loan_id=loan_id), 303)
    expect(post(borrower, renew_url, loan_id=loan_id), 303)
    expect(post(borrower, renew_url, loan_id=loan_id), 409)
    renewed = current_loan(borrow_copy)[0]
    require(renewed["renew_count"] == 2 and renewed["due_date"] == due_date + timedelta(days=60), "Renewal limit or due date is incorrect.")
    verified.append("renewal_extends_due_date_with_ownership_and_two_renewal_limit")
    expect(post(other_reader, return_url, loan_id=loan_id), 409)
    expect(post(borrower, return_url, loan_id=loan_id), 303)
    require(not current_loan(borrow_copy) and copy_info("CP-0008")["status"] == "available", "Return did not release inventory.")
    expect(post(borrower, borrow_url), 303)
    expect(post(borrower, return_url, loan_id=loan_id), 409)
    active = current_loan(borrow_copy)
    require(len(active) == 1 and active[0]["loan_id"] != loan_id, "Stale return altered the new loan.")
    expect(post(borrower, return_url, loan_id=active[0]["loan_id"]), 303)
    result["concurrent_borrow_http_status"] = statuses
    verified.extend(["single_winner_concurrent_borrow", "owner_only_and_stale_return_protection"])

    unavailable = copy_info("CP-0019")
    reserve_url = f"/works/{unavailable['work_id']}/reserve"
    expect(post(alice, reserve_url), 303)
    expect(alice.get(f"/works/{unavailable['work_id']}"), text="you are number 1 in the queue")
    expect(post(alice, reserve_url), 409)
    expect(post(alice, f"/works/{borrow_copy['work_id']}/reserve"), 409)
    waiting = sql("""
        SELECT r.reservation_id FROM reservations r JOIN members m USING (member_id)
        WHERE r.work_id = %s AND m.username = 'alice' AND r.status = 'waiting'
    """, (unavailable["work_id"],))[0]
    cancel_url = f"/works/{unavailable['work_id']}/reservations/{waiting['reservation_id']}/cancel"
    other = app.test_client()
    select_user(other, "bob")
    expect(post(other, cancel_url), 409)
    expect(post(alice, cancel_url), 303)
    expect(post(alice, cancel_url), 409)
    expect(alice.get("/account"), text="Cancelled")
    expect(post(alice, reserve_url), 303)
    verified.append("reservation_cancellation_checks_owner_and_reopens_eligibility")
    active = current_loan(overdue_copy)
    require(len(active) == 1 and active[0]["username"] == "alice", "Missing Alice's seeded overdue loan.")
    expect(post(alice, copy_action(overdue_copy, "renew"), loan_id=active[0]["loan_id"]), 409)
    expect(post(alice, copy_action(overdue_copy, "return"), loan_id=active[0]["loan_id"]), 303)
    active = current_loan(overdue_copy)
    require(len(active) == 1 and active[0]["username"] == "dave", "Return did not hand the copy to the waiting reader.")
    converted = sql(
        """
        SELECT r.status FROM reservations r JOIN members m USING (member_id)
        WHERE r.work_id = %s AND m.username = 'dave'
        """,
        (overdue_copy["work_id"],),
    )
    require(converted == [{"status": "converted"}], "The fulfilled reservation was left waiting.")
    overdue_after_return = clerk.get("/staff/overdue")
    expect(overdue_after_return)
    require("CP-0001" not in overdue_after_return.get_data(as_text=True), "The closed overdue loan still appears in the staff view.")
    verified.extend(["reservation_eligibility_and_uniqueness", "return_handoff_to_queue_head"])

    buyer, buyer_client, _, statuses = simultaneous(copy_action(sale_copy, "checkout"))
    sales = sql(
        """
        SELECT m.username, o.status, o.total_amount, i.unit_price
        FROM order_items i JOIN orders o USING (order_id) JOIN members m USING (member_id)
        WHERE i.copy_id = %s
        """,
        (sale_copy["copy_id"],),
    )
    require(
        sales == [{"username": buyer, "status": "paid", "total_amount": sale_copy["list_price"],
                   "unit_price": sale_copy["list_price"]}],
        "Checkout did not persist exactly one paid order and its matching price snapshot.",
    )
    require(copy_info("CP-0011")["status"] == "sold", "Checkout did not mark the copy sold.")
    expect(buyer_client.get("/account"), text=f"{sale_copy['list_price']:.2f}")
    result["concurrent_checkout_http_status"] = statuses
    verified.extend(["single_winner_concurrent_checkout", "checkout_price_snapshot_and_order_total"])

    review_url = f"/works/{borrow_copy['work_id']}/review"
    expect(post(alice, review_url, rating=0, comment="Invalid rating"), 400)
    expect(post(alice, review_url, rating=4, comment="My first review"), 303)
    expect(post(alice, review_url, rating=5, comment="Updated verification review"), 303)
    expect(alice.get(f"/works/{borrow_copy['work_id']}"), text="Updated verification review")
    expect(alice.get("/account"), text="Updated verification review")
    require(sql("""
        SELECT r.rating, r.comment FROM reviews r JOIN members m USING (member_id)
        WHERE r.work_id = %s AND m.username = 'alice'
    """, (borrow_copy["work_id"],)) == [{"rating": 5, "comment": "Updated verification review"}], "Review editing must keep one row per reader and work.")
    verified.append("reader_can_publish_and_edit_a_single_review_per_book")

    new_copy_form = {"isbn": unavailable["isbn"], "barcode": "VERIFY-EN-001", "copy_condition": "new", "status": "available", "note": "Test intake"}
    expect(clerk.get("/staff/inventory/new"))
    expect(post(alice, "/staff/inventory/new", **new_copy_form), 403)
    expect(post(clerk, "/staff/inventory/new", **new_copy_form), 303)
    expect(post(clerk, "/staff/inventory/new", **new_copy_form), 409)
    new_copy = copy_info(new_copy_form["barcode"])
    require(new_copy["status"] == "on_loan" and current_loan(new_copy)[0]["username"] == "alice", "Newly available inventory did not fulfill the waiting reservation.")
    expect(clerk.get("/staff/inventory", query_string={"q": new_copy_form["barcode"], "status": "on_loan"}), text=new_copy_form["barcode"])
    edit_url = f"/staff/inventory/{new_copy['work_id']}/{new_copy['copy_id']}/edit"
    expect(clerk.get(f"/staff/inventory/{new_copy['copy_id']}/edit"))
    expect(post(clerk, edit_url, copy_condition="fair", note="Condition updated", previous_status="on_loan", status="lost"), 409)
    expect(post(clerk, edit_url, copy_condition="fair", note="Condition updated", previous_status="on_loan", status="on_loan"), 303)
    edited_copy = copy_info(new_copy_form["barcode"])
    require((edited_copy["status"], edited_copy["copy_condition"], edited_copy["note"]) == ("on_loan", "fair", "Condition updated"), "Inventory metadata changes were not persisted safely.")
    verified.extend(["staff_intake_unique_barcode_and_automatic_queue_handoff", "staff_inventory_edit_preserves_live_loan"])

    order_id = verify_cart(alice, verified)
    expect(alice.get("/staff/activity"), 403)
    expect(clerk.get("/staff/activity", query_string={"section": "loans", "range": "all", "q": "CP-0001"}), text="CP-0001")
    csv_response = clerk.get("/staff/activity", query_string={"section": "sales", "range": "all", "q": order_id, "export": "csv"})
    expect(csv_response)
    require(csv_response.mimetype == "text/csv" and str(order_id) in csv_response.get_data(as_text=True),
            "The staff export must include the matching order as CSV.")
    verified.append("staff_activity_filters_and_sales_csv")
    expect(app.test_client().get("/benchmarks"), 403)
    expect(alice.get("/benchmarks"), 403)
    expect(alice.get("/benchmarks/data/m/load"), 403)
    expect(clerk.get("/benchmarks", query_string={"scale": "M", "workload": "mixed"}))
    verified.append("clerk_only_benchmark_dashboard_and_downloads")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--confirm-demo-data", action="store_true", help="Confirm this fresh seed can be changed.")
    parser.add_argument("--output", type=Path, default=PROJECT / "output" / "results" / "demo_app.json")
    args = parser.parse_args()
    if not args.confirm_demo_data:
        parser.error("This test changes demo data. Use --confirm-demo-data with a fresh isolated demo seed.")

    result = {
        "started_utc": datetime.now(timezone.utc).isoformat(),
        "database": os.environ.get("BOOKLOL_DB_NAME", "booklol"),
        "status": "FAIL",
        "verified": [],
    }
    try:
        verify(result)
        result["status"] = "PASS"
    except Exception as error:
        result["error"] = str(error)
        raise
    finally:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"{result['status']}: {len(result['verified'])} checks recorded in {args.output}")


if __name__ == "__main__":
    main()
