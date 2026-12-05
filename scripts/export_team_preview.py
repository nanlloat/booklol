"""Export a self-contained, read-only Booklol preview from a seeded demo database."""

import argparse
import base64
import mimetypes
import sys
from concurrent.futures import ThreadPoolExecutor
from html import escape
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit
from urllib.request import urlopen

from bs4 import BeautifulSoup


ROOT = Path(__file__).resolve().parents[1]
STATIC = ROOT / "app" / "static"
sys.path.insert(0, str(ROOT))

from app.app import app, rows
from app.benchmarks import DOWNLOADS, RESULTS, SCALES, WORKLOADS


def data_uri(content, mime):
    return f"data:{mime};base64,{base64.b64encode(content).decode('ascii')}"


def render(client, route):
    response = client.get(route)
    if response.status_code != 200:
        raise RuntimeError(f"{route} returned HTTP {response.status_code}")
    return BeautifulSoup(response.data, "html.parser", from_encoding="utf-8")


def collect_pages():
    with app.app_context():
        books = rows("""
            SELECT w.work_id, w.title, w.description, w.created_at,
                   (SELECT GROUP_CONCAT(a.name ORDER BY wa.author_order, a.author_id SEPARATOR ' / ')
                    FROM work_authors wa JOIN authors a USING (author_id) WHERE wa.work_id = w.work_id) AS authors,
                   (SELECT GROUP_CONCAT(category_id ORDER BY category_id)
                    FROM work_categories WHERE work_id = w.work_id) AS category_ids,
                   (SELECT COUNT(*) FROM copies c JOIN editions e USING (edition_id)
                    WHERE e.work_id = w.work_id AND c.status = 'available') AS borrowable,
                   (SELECT COUNT(*) FROM copies c JOIN editions e USING (edition_id)
                    WHERE e.work_id = w.work_id AND c.status = 'for_sale') AS sellable,
                   (SELECT ROUND(AVG(rating), 2) FROM reviews WHERE work_id = w.work_id) AS rating
            FROM works w ORDER BY w.work_id
        """)
        sale_copies = rows("""
            SELECT e.work_id, c.copy_id FROM copies c JOIN editions e USING (edition_id)
            WHERE c.barcode IN ('CP-0011', 'CP-0018') AND c.status = 'for_sale'
            ORDER BY c.copy_id
        """)
        alice_orders = rows("""
            SELECT order_id FROM orders JOIN members USING (member_id)
            WHERE username = 'alice' ORDER BY order_id LIMIT 1
        """)
    if not books or len(sale_copies) != 2 or not alice_orders:
        raise RuntimeError("Export from a fresh Booklol demonstration seed.")

    public = app.test_client()
    alice = app.test_client()
    clerk = app.test_client()
    with alice.session_transaction() as session:
        session["demo_user"] = "alice"
        session["cart"] = [[copy["work_id"], copy["copy_id"]] for copy in sale_copies]
    with clerk.session_transaction() as session:
        session["demo_user"] = "shop_clerk"

    home = render(public, "/")
    grid = home.select_one(".catalog-grid")
    for card in grid.select(".book-card"):
        card.extract()
    pagination = home.select_one(".catalog-shelf .pagination")
    if pagination:
        pagination.decompose()
    by_id = {book["work_id"]: book for book in books}
    next_page = home.select_one(".catalog-shelf")
    page_count = (len(books) + 11) // 12
    for page in range(1, page_count + 1):
        catalog = render(public, f"/?page={page}")
        for card in catalog.select(".book-card"):
            work_id = int(card.select_one(".book-link")["href"].rsplit("/", 1)[-1])
            book = by_id[work_id]
            card["data-preview-book"] = ""
            for key in ("work_id", "title", "authors", "description", "category_ids", "borrowable", "sellable", "rating"):
                value = book[key]
                card[f"data-{key.replace('_', '-')}"] = str(value) if value is not None else ""
            card["data-newest"] = book["created_at"].isoformat()
            grid.append(card)
    if len(grid.select("[data-preview-book]")) != len(books):
        raise RuntimeError("Catalog pagination and exported work count do not match.")
    next_page["id"] = "preview-catalog-results"

    pages = {"/": home}
    for book in books:
        route = f"/works/{book['work_id']}"
        pages[route] = render(alice, route)
    for scale in SCALES:
        for workload in WORKLOADS:
            route = "/benchmarks?" + urlencode({"scale": scale, "workload": workload})
            pages[route] = render(clerk, route)
    order_id = alice_orders[0]["order_id"]
    for route in ("/account", "/cart", f"/account/orders/{order_id}"):
        pages[route] = render(alice, route)
    for route in ("/staff", "/staff/inventory", "/staff/overdue", "/staff/activity?section=loans",
                  "/staff/activity?section=sales", f"/staff/activity/orders/{order_id}"):
        pages[route] = render(clerk, route)
    return pages


def download_cover(url):
    """Return (url, data URI) for a cover. Local files never touch the network."""
    if url.startswith("/static/"):
        path = ROOT / "app" / url.lstrip("/")
        if path.exists():
            mime = mimetypes.guess_type(path.name)[0] or "image/jpeg"
            return url, data_uri(path.read_bytes(), mime)
        return url, None
    try:
        with urlopen(url, timeout=4) as response:
            mime = response.headers.get_content_type()
            content = response.read(1_000_001)
            if mime in {"image/jpeg", "image/png", "image/webp"} and 500 < len(content) <= 1_000_000:
                return url, data_uri(content, mime)
    except OSError:
        pass
    return url, None


def prepare_page(page, route, routes, covers):
    for image in page.select("img[data-cover]"):
        source = covers.get(image.get("src"))
        if source:
            image["src"] = source
            image["data-loaded"] = "true"
        else:
            image.decompose()

    for form in page.select("form"):
        if form.get("id") == "catalog-filter":
            form["action"] = "#/"
            continue
        if "demo-form" in form.get("class", []):
            # Keep the identity selector. The interaction script switches role by
            # navigating to that role's home page, which the snapshot already holds.
            for field in form.select("[type=hidden]"):
                field.decompose()
            form.attrs.pop("action", None)
            form.attrs.pop("method", None)
            continue
        if form.get("method", "get").lower() != "post":
            form.decompose()
            continue
        for field in form.select("[type=hidden]"):
            field.decompose()
        for control in form.select("input, textarea, select, button"):
            control["disabled"] = ""
        form.name = "div"
        form.attrs.pop("action", None)
        form.attrs.pop("method", None)

    for nav in page.select(".site-header .primary-nav"):
        nav.clear()
        for path, label, current in (
            ("/", "Catalog", route == "/" or route.startswith("/works/")),
            ("/account", "My account", route.startswith("/account")),
            ("/cart", "Bag example", route == "/cart"),
            ("/staff", "Staff workspace", route.startswith("/staff")),
            ("/benchmarks", "Database experiments", route.startswith("/benchmarks")),
        ):
            link = page.new_tag("a", href=path)
            if current:
                link["aria-current"] = "page"
            link.string = label
            nav.append(link)

    if route.startswith("/staff"):
        for element in page.select(".pagination"):
            element.decompose()
    for link in page.select("a[href]"):
        href = link["href"]
        if href.startswith("#"):
            continue
        url = urlsplit(href)
        params = parse_qs(url.query)
        if url.path.startswith("/benchmarks/data/"):
            _, _, _, scale, kind = url.path.split("/")
            filename, mime = DOWNLOADS[kind]
            link["href"] = data_uri((RESULTS / scale / filename).read_bytes(), mime)
            link["download"] = f"{scale}-{filename}"
            continue
        if url.path == "/staff/activity":
            if "export" in params:
                link.decompose()
                continue
            href = f"/staff/activity?section={params.get('section', ['loans'])[0]}"
        elif url.path.startswith("/staff/activity/orders/") or url.path == "/staff/inventory":
            href = url.path
        elif url.path == "/benchmarks" and not url.query:
            href = "/benchmarks?scale=m&workload=read"
        if url.path == "/" or href.partition("#")[0] in routes:
            link["href"] = "#" + href
        else:
            if link.find_parent("td") is not None:
                link.replace_with(link.get_text(" ", strip=True))
            else:
                link.decompose()

    main = page.select_one("main")
    notice = page.new_tag("p", attrs={"class": "team-preview-notice"})
    notice.string = "Team preview · Search and browsing work; borrowing, buying and inventory actions are read-only examples."
    main.insert(0, notice)
    return page.title.get_text(strip=True), page.body.decode_contents()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "output" / "demo" / "Booklol-Team-Preview.html")
    parser.add_argument("--fetch-covers", action="store_true", help="Embed optional Open Library cover art when available.")
    args = parser.parse_args()

    pages = collect_pages()
    covers = {}
    # Local covers (app/static/covers) are always embedded; they cost no network.
    local = {image["src"] for page in pages.values() for image in page.select("img[data-cover][src]")
             if image["src"].startswith("/static/")}
    if local:
        with ThreadPoolExecutor(max_workers=8) as pool:
            covers.update(dict(pool.map(download_cover, sorted(local))))
    if args.fetch_covers:
        urls = {image["src"] for page in pages.values() for image in page.select("img[data-cover][src]")
                if urlsplit(image["src"]).hostname == "covers.openlibrary.org"}
        with ThreadPoolExecutor(max_workers=8) as pool:
            covers.update(dict(pool.map(download_cover, sorted(urls))))
    fragments = {route: prepare_page(page, route, pages, covers) for route, page in pages.items()}
    templates = "\n".join(
        f'<template data-preview-route="{escape(route)}" data-preview-title="{escape(title)}">{body}</template>'
        for route, (title, body) in fragments.items()
    )

    # Keep the hero image name in sync with app/static/style.css, or the export embeds the wrong photo.
    hero_name = "bookshop-hero-library.jpg"
    hero = STATIC / "images" / hero_name
    css = (STATIC / "style.css").read_text(encoding="utf-8").replace(
        f"images/{hero_name}", data_uri(hero.read_bytes(), mimetypes.guess_type(hero.name)[0]),
    )
    css += "\n" + (STATIC / "benchmarks.css").read_text(encoding="utf-8")
    css += "\n.team-preview-notice { margin: 0 0 1rem; color: var(--muted); font-size: .85rem; }"
    js = (ROOT / "scripts" / "team_preview_interaction.js").read_text(encoding="utf-8")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        '<!doctype html><html lang="zh-Hans"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        f'<title>{escape(fragments["/"][0])}</title><style>{css}</style></head><body>'
        f'<div id="preview-root">{fragments["/"][1]}</div>{templates}<script>{js}</script></body></html>',
        encoding="utf-8",
    )
    print(f"Saved {args.output} ({len(fragments)} views, {sum(bool(data) for data in covers.values())} embedded book covers).")


if __name__ == "__main__":
    main()
