/* ==========================================================================
   Leonida Mod Manager — Lightweight Polish Script (Zero-Lag Edition)
   - Event-driven only: zero perpetual requestAnimationFrame loops
   - Zero canvas, zero layout-thrashing pointermove handlers
   ========================================================================== */
(function () {
  "use strict";

  const TAB_ORDER = ["overview", "mods", "online", "tuner", "releases", "setup", "faq", "contact"];
  let pillTimer = null;

  /* ---------- 0. One-Shot Entry Blur Reveal (removes class after done = 0 ongoing cost) ---------- */
  (function initEntryUnblur() {
    const reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduce) return;
    document.documentElement.classList.add("boot-unblur");
    const clear = () => document.documentElement.classList.remove("boot-unblur");
    setTimeout(clear, 1700);
  })();

  /* ---------- 1. Lightweight Status Pill ---------- */
  function getPill() {
    let el = document.getElementById("polish-pill");
    if (!el) {
      el = document.createElement("div");
      el.id = "polish-pill";
      el.setAttribute("role", "status");
      el.setAttribute("aria-live", "polite");
      el.innerHTML = '<span class="dot" aria-hidden="true"></span><span class="msg"></span>';
      document.body.appendChild(el);
    }
    return el;
  }

  function showPill(msg, ms) {
    const el = getPill();
    const span = el.querySelector(".msg");
    if (span) span.textContent = msg;
    el.classList.add("show");
    clearTimeout(pillTimer);
    pillTimer = setTimeout(() => el.classList.remove("show"), ms || 1900);
  }

  /* ---------- 2. Sliding Active-Tab Underline ---------- */
  function initTabUnderline() {
    const nav = document.querySelector(".nav-tabs");
    if (!nav) return;

    const line = document.createElement("span");
    line.className = "tab-underline";
    line.setAttribute("aria-hidden", "true");
    nav.appendChild(line);
    nav.classList.add("has-underline");

    function sync() {
      const active = nav.querySelector(".nav-tab.active");
      if (!active) {
        line.style.opacity = "0";
        return;
      }
      const x = active.offsetLeft;
      const w = active.offsetWidth;
      line.style.opacity = "1";
      line.style.width = w + "px";
      line.style.transform = "translate3d(" + x + "px, 0, 0)";
    }

    sync();
    window.addEventListener("resize", sync, { passive: true });
    window.addEventListener("load", sync, { once: true });

    const mo = new MutationObserver(sync);
    nav.querySelectorAll(".nav-tab").forEach((btn) => {
      mo.observe(btn, { attributes: true, attributeFilter: ["class"] });
    });
  }

  /* ---------- 3. Subtle Scroll Hint Inside Centered Hero ---------- */
  function initHeroScrollHint() {
    const heroBox = document.querySelector("#hero .hero-grid > div");
    const firstFeature = document.querySelector("#tab-overview section.slide:nth-of-type(2)");
    if (!heroBox || !firstFeature) return;

    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "hero-scroll-hint";
    btn.innerHTML = '<span>Explore features</span><span class="chevron" aria-hidden="true">↓</span>';
    btn.addEventListener("click", () => {
      firstFeature.scrollIntoView({ behavior: "smooth" });
    });
    heroBox.appendChild(btn);
  }

  /* ---------- 4. FAQ Search + Expand / Collapse All ---------- */
  function initFaqToolbar() {
    const faqPage = document.getElementById("tab-faq");
    if (!faqPage) return;
    const items = Array.from(faqPage.querySelectorAll(".faq-item"));
    if (!items.length) return;
    const listParent = items[0].parentElement;

    const bar = document.createElement("div");
    bar.className = "faq-toolbar";
    bar.innerHTML =
      '<input class="faq-search" id="faq-search" type="search" placeholder="Search FAQ (mods, crashes, online, WinMac…)" aria-label="Search FAQ" />' +
      '<div class="faq-actions">' +
      '<span class="faq-count" id="faq-count"></span>' +
      '<button type="button" class="polish-chip" id="faq-expand-all">Expand All</button>' +
      '<button type="button" class="polish-chip" id="faq-collapse-all">Collapse All</button>' +
      "</div>";
    listParent.insertBefore(bar, items[0]);

    const empty = document.createElement("div");
    empty.className = "faq-empty";
    empty.hidden = true;
    empty.textContent = "No matching questions. Try a shorter keyword or press Clear.";
    listParent.appendChild(empty);

    const input = bar.querySelector("#faq-search");
    const countEl = bar.querySelector("#faq-count");

    function updateFilter() {
      const q = (input.value || "").trim().toLowerCase();
      let shown = 0;
      items.forEach((item) => {
        const match = !q || item.textContent.toLowerCase().includes(q);
        item.classList.toggle("faq-hidden", !match);
        if (match) {
          shown++;
          if (q) item.classList.add("open");
        }
      });
      countEl.textContent = shown + " / " + items.length;
      empty.hidden = shown > 0;
    }

    input.addEventListener("input", updateFilter);
    bar.querySelector("#faq-expand-all").addEventListener("click", () => {
      items.forEach((i) => {
        if (!i.classList.contains("faq-hidden")) i.classList.add("open");
      });
      showPill("Expanded all FAQs", 1400);
    });
    bar.querySelector("#faq-collapse-all").addEventListener("click", () => {
      items.forEach((i) => i.classList.remove("open"));
      showPill("Collapsed all FAQs", 1400);
    });

    updateFilter();
  }

  /* ---------- 5. Online Server Quick-Filter Chips ---------- */
  function initOnlineChips() {
    const search = document.getElementById("online-search");
    const list = document.getElementById("online-server-list");
    if (!search || !list) return;

    const chips = [
      { key: "all", label: "All" },
      { key: "eu", label: "EU", test: (t) => /\[eu\]|\beu\b|europe/i.test(t) },
      { key: "na", label: "NA", test: (t) => /\[na\]|\[us\]|\bus\b|\bna\b|america/i.test(t) },
      { key: "br", label: "BR", test: (t) => /\[br\]|\bbr\b|brasil|brazil/i.test(t) },
      { key: "rp", label: "Roleplay", test: (t) => /\brp\b|roleplay/i.test(t) },
    ];

    const wrap = document.createElement("div");
    wrap.className = "online-chips";
    chips.forEach((c, idx) => {
      const b = document.createElement("button");
      b.type = "button";
      b.className = "polish-chip" + (idx === 0 ? " active" : "");
      b.dataset.chip = c.key;
      b.textContent = c.label;
      wrap.appendChild(b);
    });
    const counter = document.createElement("span");
    counter.className = "polish-count";
    counter.id = "online-chip-count";
    wrap.appendChild(counter);

    list.parentElement.insertBefore(wrap, list);
    let activeKey = "all";

    function applyRegion() {
      const rows = Array.from(list.querySelectorAll(".mac-server-row"));
      if (!rows.length) {
        counter.textContent = "";
        return;
      }
      const chip = chips.find((c) => c.key === activeKey);
      let visible = 0;
      rows.forEach((row) => {
        const txt = row.textContent || "";
        const ok = !chip || !chip.test || chip.test(txt);
        row.style.display = ok ? "" : "none";
        if (ok) visible++;
      });
      counter.textContent = visible + " of " + rows.length + " displayed";
    }

    wrap.addEventListener("click", (e) => {
      const btn = e.target.closest(".polish-chip");
      if (!btn) return;
      activeKey = btn.dataset.chip || "all";
      wrap.querySelectorAll(".polish-chip").forEach((x) => x.classList.toggle("active", x === btn));
      applyRegion();
    });

    search.addEventListener("input", () => setTimeout(applyRegion, 20));
    const mo = new MutationObserver(() => applyRegion());
    mo.observe(list, { childList: true });
  }

  /* ---------- 6. Copy Button Micro-Feedback ---------- */
  function initCopyFeedback() {
    document.addEventListener("click", (e) => {
      const btn = e.target.closest("button[data-copy]");
      if (!btn) return;
      btn.classList.add("copied");
      const label = btn.getAttribute("data-orig-label") || btn.textContent;
      if (!btn.getAttribute("data-orig-label")) btn.setAttribute("data-orig-label", label);
      btn.textContent = "Copied";
      showPill("Copied command to clipboard", 1600);
      setTimeout(() => {
        btn.classList.remove("copied");
        btn.textContent = label;
      }, 1500);
    });
  }

  /* ---------- 7. Keyboard Shortcuts + Minimal Help Modal ---------- */
  function initKeyboardShortcuts() {
    const footerRight = document.querySelector("footer > span:last-child");
    if (footerRight) {
      const trigger = document.createElement("button");
      trigger.type = "button";
      trigger.id = "kbd-help-btn";
      trigger.title = "Keyboard shortcuts (?)";
      trigger.textContent = "?";
      trigger.addEventListener("click", () => toggleModal(true));
      footerRight.appendChild(trigger);
    }

    const modal = document.createElement("div");
    modal.id = "kbd-modal";
    modal.setAttribute("role", "dialog");
    modal.setAttribute("aria-modal", "true");
    modal.setAttribute("aria-label", "Keyboard shortcuts");
    modal.innerHTML =
      '<div class="kbd-card">' +
      '<div class="kbd-card-head"><h3>Shortcuts</h3><button type="button" class="kbd-close">Esc</button></div>' +
      '<div class="kbd-row"><span>Switch tabs (Overview → Contact)</span><span class="kbd-key">1 – 8</span></div>' +
      '<div class="kbd-row"><span>Focus search on Online or FAQ tab</span><span class="kbd-key">/</span></div>' +
      '<div class="kbd-row"><span>Next / previous slide (Overview)</span><span class="kbd-key">J / K</span></div>' +
      '<div class="kbd-row"><span>Scroll back to top</span><span class="kbd-key">T</span></div>' +
      '<div class="kbd-row"><span>Toggle this shortcuts panel</span><span class="kbd-key">?</span></div>' +
      "</div>";
    document.body.appendChild(modal);

    function toggleModal(force) {
      const next = typeof force === "boolean" ? force : !modal.classList.contains("open");
      modal.classList.toggle("open", next);
    }

    modal.addEventListener("click", (e) => {
      if (e.target === modal || e.target.closest(".kbd-close")) toggleModal(false);
    });

    function jumpTabByIndex(idx) {
      const name = TAB_ORDER[idx];
      if (!name) return;
      const tabBtn = document.querySelector('.nav-tab[data-tab="' + name + '"]');
      if (tabBtn) tabBtn.click();
    }

    function stepSlide(dir) {
      const ov = document.getElementById("tab-overview");
      if (!ov || !ov.classList.contains("active")) return;
      const slides = Array.from(ov.querySelectorAll("section.slide"));
      if (!slides.length) return;
      const mid = window.scrollY + window.innerHeight * 0.35;
      let cur = 0;
      for (let i = 0; i < slides.length; i++) {
        if (slides[i].offsetTop <= mid) cur = i;
      }
      const target = Math.max(0, Math.min(slides.length - 1, cur + dir));
      slides[target].scrollIntoView({ behavior: "smooth" });
    }

    window.addEventListener("keydown", (e) => {
      const tag = (e.target && e.target.tagName) || "";
      const typing = tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT" || (e.target && e.target.isContentEditable);

      if (e.key === "Escape") {
        toggleModal(false);
        return;
      }
      if (typing || e.metaKey || e.ctrlKey || e.altKey) return;

      if (e.key === "?") {
        e.preventDefault();
        toggleModal();
      } else if (e.key === "/") {
        const online = document.getElementById("tab-online");
        const faq = document.getElementById("tab-faq");
        const target =
          online && online.classList.contains("active")
            ? document.getElementById("online-search")
            : faq && faq.classList.contains("active")
              ? document.getElementById("faq-search")
              : null;
        if (target) {
          e.preventDefault();
          target.focus();
        }
      } else if (e.key >= "1" && e.key <= "8") {
        jumpTabByIndex(Number(e.key) - 1);
      } else if (e.key.toLowerCase() === "j") {
        stepSlide(1);
      } else if (e.key.toLowerCase() === "k") {
        stepSlide(-1);
      } else if (e.key.toLowerCase() === "t") {
        window.scrollTo({ top: 0, behavior: "smooth" });
      }
    });
  }

  /* ---------- 8. Deep-Link URL Hash Sync ---------- */
  function initHashSync() {
    const initial = (window.location.hash || "").replace(/^#/, "").toLowerCase();
    if (TAB_ORDER.includes(initial)) {
      const btn = document.querySelector('.nav-tab[data-tab="' + initial + '"]');
      if (btn) btn.click();
    }
    document.querySelectorAll(".nav-tab[data-tab]").forEach((btn) => {
      btn.addEventListener("click", () => {
        const tab = btn.dataset.tab;
        if (tab && history.replaceState) {
          history.replaceState(null, "", tab === "overview" ? window.location.pathname : "#" + tab);
        }
      });
    });
  }

  /* ---------- 9. Individual Smooth Slide-In for Core Feature Bars ---------- */
  function initKvSlideIn() {
    const lists = document.querySelectorAll("#tab-overview .spec-list");
    if (!lists.length) return;

    const reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduce || !("IntersectionObserver" in window)) return;

    const io = new IntersectionObserver(
      (entries) => {
        entries.forEach((en) => {
          if (!en.isIntersecting) return;
          const el = en.target;
          io.unobserve(el);
          const delay = Number(el.dataset.kvDelay || 0);
          setTimeout(() => {
            el.classList.add("kv-in");
          }, delay);
        });
      },
      { threshold: 0.14, rootMargin: "0px 0px -32px 0px" }
    );

    lists.forEach((list) => {
      const fromLeft = list.classList.contains("from-left");
      const bars = list.querySelectorAll(".kv");
      bars.forEach((bar, idx) => {
        bar.classList.add("kv-anim");
        if (fromLeft) bar.classList.add("kv-from-left");
        bar.dataset.kvDelay = String(idx * 65);
        io.observe(bar);
      });
    });
  }

  /* ---------- 10. Live GitHub Release Logs Renderer ---------- */
  function escapeHtml(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  function renderInlineMd(text) {
    return escapeHtml(text)
      .replace(/`([^`]+)`/g, "<code>$1</code>")
      .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
      .replace(/(https?:\/\/[^\s)]+)/g, '<a href="$1" target="_blank" rel="noopener">$1</a>');
  }

  function renderReleaseNotes(md) {
    const lines = String(md || "No release notes provided.").split(/\r?\n/);
    let html = "";
    let inList = false;
    const closeList = () => {
      if (inList) {
        html += "</ul>";
        inList = false;
      }
    };
    for (const raw of lines) {
      const line = raw.trim();
      if (!line) {
        closeList();
        continue;
      }
      if (line.startsWith("### ")) {
        closeList();
        html += "<h4>" + renderInlineMd(line.slice(4)) + "</h4>";
      } else if (line.startsWith("## ")) {
        closeList();
        html += "<h3>" + renderInlineMd(line.slice(3)) + "</h3>";
      } else if (/^[-*]\s+/.test(line)) {
        if (!inList) {
          html += "<ul>";
          inList = true;
        }
        html += "<li>" + renderInlineMd(line.replace(/^[-*]\s+/, "")) + "</li>";
      } else {
        closeList();
        html += "<p>" + renderInlineMd(line) + "</p>";
      }
    }
    closeList();
    return html;
  }

  async function initReleaseLogs() {
    const list = document.getElementById("release-list");
    const countEl = document.getElementById("rel-count");
    const search = document.getElementById("rel-search");
    if (!list) return;

    let cards = [];
    function applySearch() {
      const q = ((search && search.value) || "").trim().toLowerCase();
      let shown = 0;
      cards.forEach((c) => {
        const ok = !q || c.textContent.toLowerCase().includes(q);
        c.classList.toggle("rel-hidden", !ok);
        if (ok) {
          shown++;
          if (q) c.classList.add("open");
        }
      });
      if (countEl) countEl.textContent = shown + " / " + cards.length;
    }

    try {
      const res = await fetch("https://api.github.com/repos/maxzlikescode/Leonida-Mods-Manager-macOS/releases?per_page=30");
      const rels = await res.json();
      if (!Array.isArray(rels) || !rels.length) throw new Error("Empty releases");

      list.innerHTML = "";
      rels.forEach((r, idx) => {
        const dl = (r.assets || []).reduce((acc, a) => acc + (a.download_count || 0), 0);
        const dt = r.published_at ? new Date(r.published_at).toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" }) : "";
        const card = document.createElement("article");
        card.className = "rel-card" + (idx === 0 ? " open" : "");
        card.style.animationDelay = Math.min(idx * 55, 440) + "ms";
        const tag = escapeHtml(r.tag_name || "");
        const title = escapeHtml(r.name || r.tag_name || "Release");
        const url = escapeHtml(r.html_url || "https://github.com/maxzlikescode/Leonida-Mods-Manager-macOS/releases");
        const assetUrl = escapeHtml((r.assets && r.assets[0] && r.assets[0].browser_download_url) || url);
        const badgeCls = idx === 0 ? "rel-tag latest" : "rel-tag";
        if (idx === 0) {
          const topDl = document.getElementById("rel-download-latest");
          if (topDl) topDl.href = assetUrl;
        }
        const dlBtn = idx === 0
          ? '<a class="btn btn-solid" style="padding:7px 14px; font-size:11px;" href="' + assetUrl + '" target="_blank" rel="noopener">Download ' + tag + ' ↓</a>'
          : '<a class="polish-chip" href="' + assetUrl + '" target="_blank" rel="noopener">Download ↓</a>';
        card.innerHTML =
          '<button type="button" class="rel-head" aria-expanded="' + (idx === 0 ? "true" : "false") + '">' +
          '<div class="rel-head-left"><span class="' + badgeCls + '">' + tag + (idx === 0 ? " · LATEST" : "") + '</span><span class="rel-title">' + title + '</span></div>' +
          '<div class="rel-meta"><span>' + escapeHtml(dt) + '</span><span>' + dl.toLocaleString() + ' dl</span><span class="rel-chev">▾</span></div>' +
          '</button>' +
          '<div class="rel-body-wrap"><div class="rel-body-inner"><div class="rel-body">' +
          renderReleaseNotes(r.body) +
          '<div class="rel-foot">' + dlBtn + '<a class="polish-chip active" href="' + url + '" target="_blank" rel="noopener">View on GitHub ↗</a></div>' +
          '</div></div></div>';
        const head = card.querySelector(".rel-head");
        head.addEventListener("click", () => {
          const open = card.classList.toggle("open");
          head.setAttribute("aria-expanded", open ? "true" : "false");
        });
        list.appendChild(card);
        cards.push(card);
      });

      // Keep Overview as the landing page, and show a subtle prompt asking to check the latest logs.
      initLatestLogsPrompt(rels[0]);

      if (search) search.addEventListener("input", applySearch);
      document.getElementById("rel-expand-all")?.addEventListener("click", () => {
        cards.forEach((c) => {
          if (!c.classList.contains("rel-hidden")) c.classList.add("open");
        });
      });
      document.getElementById("rel-collapse-all")?.addEventListener("click", () => {
        cards.forEach((c) => c.classList.remove("open"));
      });
      applySearch();
    } catch (_) {
      list.innerHTML = '<div class="rel-empty">Could not reach GitHub API right now — <a href="https://github.com/maxzlikescode/Leonida-Mods-Manager-macOS/releases" target="_blank" rel="noopener" style="color:var(--aqua);">view releases directly on GitHub ↗</a>.</div>';
      if (countEl) countEl.textContent = "—";
    }
  }

  function initLatestLogsPrompt(latest) {
    const ov = document.getElementById("tab-overview");
    if (!ov || !ov.classList.contains("active")) return;
    if (sessionStorage.getItem("leonida-rel-prompt-dismissed") === "1") return;
    if (document.getElementById("rel-prompt")) return;

    const tag = (latest && latest.tag_name) || "v2.9";
    const prompt = document.createElement("div");
    prompt.id = "rel-prompt";
    prompt.setAttribute("role", "dialog");
    prompt.setAttribute("aria-label", "Latest release logs prompt");
    prompt.innerHTML =
      '<div class="rel-prompt-top">' +
      '<div><strong>' + escapeHtml(tag) + ' is out</strong><span>Would you like to check the latest release logs?</span></div>' +
      '<button type="button" class="rel-prompt-close" aria-label="Dismiss">×</button>' +
      '</div>' +
      '<div class="rel-prompt-actions">' +
      '<button type="button" class="btn btn-solid" id="rel-prompt-view">View Logs →</button>' +
      '<button type="button" class="btn btn-outline" id="rel-prompt-later">Later</button>' +
      '</div>';
    document.body.appendChild(prompt);

    const hide = () => {
      prompt.classList.remove("show");
      sessionStorage.setItem("leonida-rel-prompt-dismissed", "1");
    };

    prompt.querySelector(".rel-prompt-close").addEventListener("click", hide);
    prompt.querySelector("#rel-prompt-later").addEventListener("click", hide);
    prompt.querySelector("#rel-prompt-view").addEventListener("click", () => {
      hide();
      const tabBtn = document.querySelector('.nav-tab[data-tab="releases"]');
      if (tabBtn) tabBtn.click();
    });

    setTimeout(() => {
      if (ov.classList.contains("active") && sessionStorage.getItem("leonida-rel-prompt-dismissed") !== "1") {
        prompt.classList.add("show");
      }
    }, 1750);
  }

  /* ---------- Boot ---------- */
  function boot() {
    initTabUnderline();
    initHeroScrollHint();
    initFaqToolbar();
    initOnlineChips();
    initCopyFeedback();
    initKeyboardShortcuts();
    initHashSync();
    initKvSlideIn();
    initReleaseLogs();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", boot, { once: true });
  } else {
    boot();
  }
})();
