"""Download Open Library covers into app/static/covers and point the rows at them.

Run once on a machine that can reach covers.openlibrary.org. Afterwards the demo
renders covers without network access, and the offline preview can embed them.

    python scripts/cache_covers.py            # download and update the database
    python scripts/cache_covers.py --dry-run  # report only, change nothing
"""

import argparse
import pathlib
import sys
from urllib.error import URLError
from urllib.request import Request, urlopen

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from app.app import app, connection, rows  # noqa: E402

TARGET = ROOT / "app" / "static" / "covers"


def fetch(isbn):
    url = f"https://covers.openlibrary.org/b/isbn/{isbn}-L.jpg"
    request = Request(url, headers={"User-Agent": "booklol-cover-cache/1.0"})
    with urlopen(request, timeout=10) as response:
        content = response.read(1_000_001)
    # Open Library answers a 1x1 placeholder for unknown ISBNs.
    return content if len(content) > 500 else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dry-run", action="store_true", help="report only")
    args = parser.parse_args()

    TARGET.mkdir(parents=True, exist_ok=True)
    updates = []
    saved = skipped = 0

    with app.app_context():
        editions = rows(
            """SELECT edition_id, isbn, cover_url FROM editions
               WHERE cover_url LIKE %s
               ORDER BY edition_id""",
            ("https://covers.openlibrary.org/%",),
        )
        if not editions:
            print("No remote covers to cache.")
            return 0

        for edition in editions:
            name = f"{edition['isbn']}.jpg"
            path = TARGET / name
            if not path.exists():
                if args.dry_run:
                    print(f"would fetch {edition['isbn']}")
                    continue
                try:
                    content = fetch(edition["isbn"])
                except (URLError, OSError) as error:
                    print(f"skip {edition['isbn']}: {error}")
                    skipped += 1
                    continue
                if not content:
                    print(f"skip {edition['isbn']}: no cover returned")
                    skipped += 1
                    continue
                path.write_bytes(content)
            saved += 1
            updates.append((f"/static/covers/{name}", edition["edition_id"]))

        if updates and not args.dry_run:
            with connection().cursor() as cursor:
                cursor.executemany(
                    "UPDATE editions SET cover_url = %s WHERE edition_id = %s", updates
                )
            connection().commit()

    print(f"cached {saved}, skipped {skipped}, total {len(editions)}")
    print(f"files in {TARGET.relative_to(ROOT)}")
    return 0 if saved else 1


if __name__ == "__main__":
    raise SystemExit(main())
