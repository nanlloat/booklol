(() => {
  "use strict";

  const root = document.getElementById("preview-root");
  if (!root) return;

  // Resolve the Flask paths without inheriting the file path of the exported HTML.
  const previewOrigin = "https://booklol-preview.invalid";
  const routeURL = (value) => new URL(value, previewOrigin);
  const templates = new Map();
  const titleSorter = new Intl.Collator("en", { sensitivity: "base" });
  const numberFormat = new Intl.NumberFormat("zh-CN");
  let renderedPage = null;

  const normalizedPath = (url) => url.pathname.replace(/\/$/, "") || "/";
  function routeKey(url) {
    const query = new URLSearchParams(url.search);
    query.sort();
    return normalizedPath(url) + queryString(query);
  }

  const queryString = (query) => query.toString() ? `?${query}` : "";

  for (const template of document.querySelectorAll("template[data-preview-route]")) {
    templates.set(routeKey(routeURL(template.dataset.previewRoute)), template);
  }

  function selectedTemplate(url) {
    const path = normalizedPath(url);
    if (path === "/") return templates.get("/");
    const direct = templates.get(routeKey(url));
    if (direct) return direct;
    // App navigation may link to a default view without its query parameters.
    if (path === "/benchmarks") {
      const scale = url.searchParams.get("scale") || "m";
      const workload = url.searchParams.get("workload") || "read";
      return templates.get(routeKey(routeURL(`/benchmarks?${new URLSearchParams({ scale, workload })}`)));
    }
    if (path === "/staff/activity" && !url.search) {
      return templates.get("/staff/activity?section=loans");
    }
  }

  function textNode(tag, text, className = "") {
    const node = document.createElement(tag);
    node.textContent = text;
    if (className) node.className = className;
    return node;
  }

  function status(message) {
    let announcement = document.getElementById("preview-status");
    if (!announcement) {
      announcement = textNode("p", "", "notice");
      announcement.id = "preview-status";
      announcement.setAttribute("role", "status");
      const content = root.querySelector("main") || root;
      content.prepend(announcement);
    }
    announcement.textContent = message;
    announcement.hidden = !message;
  }

  const searchable = (text) => (text || "").normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();
  const positive = (value) => Number(value) > 0;
  const workID = (card) => Number(card.dataset.workId);

  function matches(card, term, category, availability) {
    const { title, authors, description, categoryIds, borrowable, sellable } = card.dataset;
    return (!term || [title, authors, description].some((value) => searchable(value).includes(term)))
      && (!category || (categoryIds || "").split(",").map((value) => value.trim()).includes(category))
      && (availability !== "borrowable" || positive(borrowable))
      && (availability !== "sellable" || positive(sellable))
      && (availability !== "unavailable" || !positive(borrowable));
  }

  function sortCards(cards, sort) {
    const titleOrder = (a, b) => titleSorter.compare(a.dataset.title || "", b.dataset.title || "")
      || workID(a) - workID(b);
    if (sort === "title") return cards.sort(titleOrder);
    if (sort === "rating") {
      return cards.sort((a, b) => Number(b.dataset.rating || 0) - Number(a.dataset.rating || 0) || titleOrder(a, b));
    }
    if (sort === "newest") {
      const timestamp = (card) => {
        const value = card.dataset.newest;
        return value ? (Number(value) || Date.parse(value) || 0) : 0;
      };
      return cards.sort((a, b) => timestamp(b) - timestamp(a) || workID(b) - workID(a));
    }
    return cards.sort((a, b) => workID(a) - workID(b));
  }

  function catalogLink(query, page, anchor = "") {
    const values = new URLSearchParams(query);
    if (page > 1) values.set("page", page);
    else values.delete("page");
    return "/" + queryString(values) + anchor;
  }

  function catalogPagination(grid, query, page, pages) {
    root.querySelector(".catalog-shelf .pagination")?.remove();
    if (pages < 2) return;
    const nav = document.createElement("nav");
    nav.className = "pagination";
    nav.setAttribute("aria-label", "Pagination");
    const pageLink = (target, label) => {
      const link = textNode("a", label, "button secondary");
      link.setAttribute("href", catalogLink(query, target, "#shelf-title"));
      return link;
    };
    if (page > 1) nav.append(pageLink(page - 1, "← Previous"));
    nav.append(textNode("span", `Page ${page} of ${pages}`));
    if (page < pages) nav.append(pageLink(page + 1, "Next →"));
    grid.after(nav);
  }

  function renderCatalog(url) {
    const grid = root.querySelector(".catalog-grid");
    if (!grid) return;
    const q = (url.searchParams.get("q") || "").trim().slice(0, 100);
    const category = url.searchParams.get("category") || "";
    const availability = url.searchParams.get("availability") || "";
    const sort = url.searchParams.get("sort") || "featured";
    const query = new URLSearchParams();
    for (const [key, value] of Object.entries({ q, category, availability, sort })) {
      if (value && (key !== "sort" || value !== "featured")) query.set(key, value);
    }

    const hits = sortCards([...grid.querySelectorAll("[data-preview-book]")]
      .filter((card) => matches(card, searchable(q), category, availability)), sort);
    const pageSize = Math.max(1, Number(grid.dataset.previewPageSize) || 12);
    const pages = Math.max(1, Math.ceil(hits.length / pageSize));
    const page = Math.min(pages, Math.max(1, Number.parseInt(url.searchParams.get("page"), 10) || 1));
    grid.replaceChildren(...hits.slice((page - 1) * pageSize, page * pageSize));
    grid.hidden = hits.length === 0;
    root.querySelector(".catalog-shelf .shelf-empty")?.remove();
    if (!hits.length) {
      const empty = textNode("div", "", "empty shelf-empty");
      empty.append(textNode("h3", "No books match these filters"));
      const reset = textNode("a", "View all books", "button secondary");
      reset.setAttribute("href", "/");
      empty.append(reset);
      grid.after(empty);
    }
    catalogPagination(grid, query, page, pages);

    const input = root.querySelector("#q");
    if (input) input.value = q;
    const statusFilter = root.querySelector("#availability");
    if (statusFilter) statusFilter.value = availability;
    const sortFilter = root.querySelector("#sort");
    if (sortFilter) sortFilter.value = sort;
    const form = root.querySelector("#catalog-filter");
    form?.querySelector('input[name="category"]')?.remove();
    if (category && form) {
      const categoryInput = document.createElement("input");
      categoryInput.type = "hidden";
      categoryInput.name = "category";
      categoryInput.value = category;
      form.append(categoryInput);
    }

    const heading = root.querySelector("#shelf-title");
    const count = root.querySelector(".shelf-heading p");
    const filtered = Boolean(queryString(query));
    if (heading) heading.textContent = filtered ? "Search results" : "Browse the shelves";
    if (count) {
      count.id = "preview-result-count";
      count.setAttribute("aria-live", "polite");
      count.textContent = `${numberFormat.format(hits.length)} works`;
      heading?.setAttribute("aria-describedby", count.id);
    }
    if (filtered || page > 1) {
      const hero = root.querySelector(".catalog-hero");
      hero?.classList.remove("featured-hero");
      hero?.classList.add("compact-hero");
      const title = root.querySelector("#catalog-title");
      if (title) title.textContent = "Search the catalog";
      for (const node of root.querySelectorAll(".hero-media, .hero-stats, .hero-content > p")) node.hidden = true;
    }
    const filters = root.querySelector(".shelf-filters");
    if (filtered && filters && !filters.querySelector(".reset")) {
      const reset = textNode("a", "Clear", "reset");
      reset.setAttribute("href", "/");
      filters.append(reset);
    }
    for (const link of root.querySelectorAll(".category-rail a")) {
      const href = link.getAttribute("href");
      const entry = routeURL(href.startsWith("#/") ? href.slice(1) : href).searchParams.get("category") || "";
      const values = new URLSearchParams(query);
      if (entry) values.set("category", entry);
      else values.delete("category");
      link.setAttribute("href", catalogLink(values, 1, "#shelf-title"));
      if (entry === category) link.setAttribute("aria-current", "page");
      else link.removeAttribute("aria-current");
    }
  }

  function prepareCovers() {
    for (const cover of root.querySelectorAll("[data-cover]")) {
      const refresh = () => { cover.dataset.loaded = String(cover.naturalWidth > 1); };
      cover.addEventListener("load", refresh);
      cover.addEventListener("error", refresh);
      if (cover.complete) refresh();
    }
  }

  function currentURL() {
    const fragment = window.location.hash.slice(1);
    return routeURL(fragment.startsWith("/") && !fragment.startsWith("//") ? fragment : "/" + (fragment ? `#${fragment}` : ""));
  }

  function scrollToTarget(url, changed, moveFocus = true) {
    if (!url.hash && !changed) return;
    requestAnimationFrame(() => {
      const anchor = url.hash.slice(1);
      const target = anchor ? document.getElementById(anchor) : null;
      if (moveFocus) {
        const focusTarget = target || root.querySelector("main");
        if (focusTarget) {
          if (!focusTarget.hasAttribute("tabindex")) focusTarget.tabIndex = -1;
          focusTarget.focus({ preventScroll: true });
        }
      }
      if (target) target.scrollIntoView();
      else if (changed) window.scrollTo(0, 0);
    });
  }

  function render() {
    let url = currentURL();
    let template = selectedTemplate(url);
    const unavailable = !template;
    if (unavailable) {
      url = routeURL("/");
      template = templates.get("/");
    }
    if (!template) return;
    const page = routeKey(url);
    const initial = renderedPage === null;
    const changed = page !== renderedPage;
    if (changed) {
      root.replaceChildren(template.content.cloneNode(true));
      if (normalizedPath(url) === "/") renderCatalog(url);
      prepareCovers();
      document.title = template.dataset.previewTitle || "Booklol · Team preview";
      renderedPage = page;
    }
    if (unavailable) status("This page is not included in the team preview.");
    scrollToTarget(url, changed, !initial);
  }

  function navigate(url) {
    const hash = "#" + routeKey(url) + url.hash;
    if (window.location.hash === hash) scrollToTarget(url, true);
    else window.location.hash = hash;
  }

  root.addEventListener("click", (event) => {
    const link = event.target.closest("a[href]");
    if (!link || event.defaultPrevented || link.hasAttribute("download")) return;
    const href = link.getAttribute("href");
    if (!href || href === "#") {
      event.preventDefault();
      return;
    }
    if (href.startsWith("#") && !href.startsWith("#/")) {
      event.preventDefault();
      const url = currentURL();
      url.hash = href;
      navigate(url);
      return;
    }
    const url = routeURL(href.startsWith("#/") ? href.slice(1) : href);
    if (url.origin !== previewOrigin) return;
    event.preventDefault();
    if (!selectedTemplate(url)) {
      status("This page is not included in the team preview.");
      return;
    }
    status("");
    navigate(url);
  });

  root.addEventListener("submit", (event) => {
    event.preventDefault();
    const form = event.target;
    // Identity selector: the snapshot already holds each role's pages, so switching
    // means navigating to that role's home rather than re-rendering the current one.
    if (form.classList.contains("demo-form")) {
      const username = new FormData(form).get("username");
      navigate(routeURL(username === "shop_clerk" ? "/staff" : username ? "/account" : "/"));
      return;
    }
    if (form.id !== "catalog-filter" || form.method.toLowerCase() !== "get") {
      status("The team preview is read-only; this action is disabled.");
      return;
    }
    const query = new URLSearchParams();
    for (const [key, value] of new FormData(form)) {
      if (value.trim() && !(key === "sort" && value === "featured")) query.set(key, value.trim());
    }
    const anchor = event.submitter?.closest(".shelf-filters") ? "#shelf-title" : "";
    navigate(routeURL(catalogLink(query, 1, anchor)));
  });

  window.addEventListener("hashchange", render);
  render();
})();
