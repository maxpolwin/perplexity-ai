// Margin reader runtime: renders extracted articles and owns highlights.
// Native <-> JS contract:
//   Swift calls   Margin.render(payload), Margin.applySettings(s), Margin.highlightSelection(color),
//                 Margin.updateHighlight(id, color, hasNote), Margin.removeHighlight(id), Margin.scrollToHighlight(id)
//   JS posts to   webkit.messageHandlers.margin: {type: "ready" | "rendered" | "selection" | "tapHighlight" | "link" | "image" | "progress" | "log"}
"use strict";

(function () {
  var COLORS = { yellow: 1, blue: 1, orange: 1, pink: 1 };
  var CONTEXT = 32;
  var root = document.getElementById("margin-root");
  var body = null;          // anchoring root (#margin-body)
  var base = "https://www.nature.com/";

  function post(type, data) {
    var msg = data || {};
    msg.type = type;
    try { window.webkit.messageHandlers.margin.postMessage(msg); }
    catch (e) { if (window.__marginTestSink) window.__marginTestSink.push(msg); }
  }

  function el(tag, cls, textContent) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (textContent != null) e.textContent = textContent;
    return e;
  }

  function setHTML(target, untrustedHTML) {
    // Stored content is re-sanitized on every render (defence in depth).
    target.innerHTML = MarginSanitize.htmlToHTML(untrustedHTML, base);
    Array.prototype.forEach.call(target.querySelectorAll("table"), function (t) {
      var wrap = el("div", "m-table-wrap");
      t.parentNode.insertBefore(wrap, t);
      wrap.appendChild(t);
    });
  }

  function formatDate(s) {
    if (!s) return null;
    var d = new Date(s.replace(/\//g, "-"));
    if (isNaN(d)) return s;
    return d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
  }

  function authorsLine(list) {
    if (!list || !list.length) return "";
    if (list.length <= 6) return list.join(", ");
    return list.slice(0, 5).join(", ") + " … " + list[list.length - 1] + " (" + list.length + " authors)";
  }

  // ---------- Rendering ----------

  function render(payload) {
    var a = payload.article || {};
    base = a.url || base;
    root.textContent = "";

    var head = el("header", "m-head");
    var kicker = [a.journal, formatDate(a.published), a.articleType].filter(Boolean).join(" · ");
    if (kicker) head.appendChild(el("p", "m-kicker", kicker));
    head.appendChild(el("h1", "m-title", a.title || "Untitled"));
    var authors = authorsLine(a.authors);
    if (authors) head.appendChild(el("p", "m-authors", authors));
    if (a.standfirst && !a.abstractHTML) head.appendChild(el("p", "m-standfirst", a.standfirst));
    if (a.paywalled || (!a.hasFullText && a.abstractHTML)) {
      var n = el("div", "m-notice");
      var strong = el("strong", null, "Abstract only. ");
      n.appendChild(strong);
      n.appendChild(document.createTextNode("nature.com did not serve the full text. Sign in (Account tab) or check your institutional access, then reload."));
      head.appendChild(n);
    }
    root.appendChild(head);
    root.appendChild(el("hr", "m-rule"));

    body = el("div");
    body.id = "margin-body";

    if (a.abstractHTML) {
      var abs = el("section", "m-abstract");
      abs.setAttribute("data-title", "Abstract");
      abs.appendChild(el("h2", null, "Abstract"));
      var absContent = el("div");
      setHTML(absContent, a.abstractHTML);
      abs.appendChild(absContent);
      body.appendChild(abs);
    }

    var back = [];
    (a.sections || []).forEach(function (s) {
      if (s.back) { back.push(s); return; }
      var sec = el("section");
      if (s.title) sec.setAttribute("data-title", s.title);
      if (s.title && !/^main$/i.test(s.title)) sec.appendChild(el("h2", null, s.title));
      var c = el("div");
      setHTML(c, s.html);
      sec.appendChild(c);
      body.appendChild(sec);
    });

    if (back.length) {
      var d = el("details", "m-back");
      d.appendChild(el("summary", null, "Notes and information"));
      back.forEach(function (s) {
        var sec = el("section");
        sec.setAttribute("data-title", s.title);
        sec.appendChild(el("h2", null, s.title));
        var c = el("div");
        setHTML(c, s.html);
        sec.appendChild(c);
        d.appendChild(sec);
      });
      body.appendChild(d);
    }

    if (a.references && a.references.length) {
      var rd = el("details", "m-back");
      rd.appendChild(el("summary", null, "References (" + a.references.length + ")"));
      var ol = el("ol", "m-refs");
      a.references.forEach(function (r) {
        var li = el("li");
        if (r.id && /^[A-Za-z][\w:.-]{0,80}$/.test(r.id)) li.id = r.id;
        li.appendChild(el("span", null, r.text + " "));
        var u = MarginSanitize.safeURL(r.url, base, false);
        if (u) { var l = el("a", null, "DOI"); l.href = u; li.appendChild(l); }
        var g = MarginSanitize.safeURL(r.scholar, base, false);
        if (g) { var gl = el("a", null, "Scholar"); gl.href = g; li.appendChild(gl); }
        ol.appendChild(li);
      });
      rd.appendChild(ol);
      body.appendChild(rd);
    }

    if (!body.textContent.trim()) {
      body.appendChild(el("p", "m-empty", "No readable text was found on this page. Use “Open on nature.com” to view the original."));
    }
    root.appendChild(body);

    renderMath(body);
    applySettings(payload.settings || {});

    var failed = [];
    (payload.highlights || []).forEach(function (h) {
      if (!paint(h)) failed.push(h.id);
    });

    restoreProgress(payload.progress || 0);
    post("rendered", { orphaned: failed, words: wordCount() });
  }

  function renderMath(scope) {
    if (typeof renderMathInElement !== "function") return;
    try {
      renderMathInElement(scope, {
        delimiters: [
          { left: "$$", right: "$$", display: true },
          { left: "\\[", right: "\\]", display: true },
          { left: "\\(", right: "\\)", display: false }
        ],
        throwOnError: false,
        trust: false,
        strict: "ignore",
        ignoredTags: ["script", "noscript", "style", "textarea", "pre", "code", "a"]
      });
    } catch (e) { post("log", { message: "math: " + e.message }); }
  }

  function wordCount() {
    return body ? (body.textContent.match(/\S+/g) || []).length : 0;
  }

  // ---------- Settings ----------

  function applySettings(s) {
    var html = document.documentElement;
    var theme = { dark: 1, light: 1, sepia: 1, auto: 1 }[s.theme] ? s.theme : "dark";
    var font = s.font === "sans" ? "sans" : "serif";
    html.className = "theme-" + theme + " font-" + font;
    var size = Math.max(14, Math.min(30, Number(s.fontSize) || 19));
    var lh = Math.max(1.3, Math.min(2.0, Number(s.lineHeight) || 1.62));
    var measure = Math.max(24, Math.min(48, Number(s.measure) || 34));
    html.style.setProperty("--font-size", size + "px");
    html.style.setProperty("--line-height", String(lh));
    html.style.setProperty("--measure", measure + "em");
  }

  // ---------- Text positions ----------

  function textNodes(scope) {
    var out = [];
    var walker = document.createTreeWalker(scope, NodeFilter.SHOW_TEXT, null);
    var n;
    while ((n = walker.nextNode())) out.push(n);
    return out;
  }

  function offsetOf(container, offset) {
    var r = document.createRange();
    r.setStart(body, 0);
    r.setEnd(container, offset);
    return r.toString().length;
  }

  // Character offsets in body.textContent -> list of {node, start, end} slices.
  function slicesFor(start, end) {
    var slices = [], pos = 0, nodes = textNodes(body);
    for (var i = 0; i < nodes.length && pos < end; i++) {
      var n = nodes[i], len = n.data.length;
      var s = Math.max(start, pos), e = Math.min(end, pos + len);
      if (s < e) slices.push({ node: n, start: s - pos, end: e - pos });
      pos += len;
    }
    return slices;
  }

  function commonPrefix(a, b) { var i = 0; while (i < a.length && i < b.length && a[i] === b[i]) i++; return i; }
  function commonSuffix(a, b) { var i = 0; while (i < a.length && i < b.length && a[a.length - 1 - i] === b[b.length - 1 - i]) i++; return i; }

  // W3C TextQuoteSelector-style anchoring with a TextPositionSelector hint.
  function locate(text, h) {
    var exact = h.exact || "";
    if (!exact) return null;
    if (text.substr(h.start, exact.length) === exact &&
        text.slice(Math.max(0, h.start - (h.prefix || "").length), h.start) === (h.prefix || "")) {
      return { start: h.start, end: h.start + exact.length };
    }
    var best = null, bestScore = -1, bestDist = Infinity;
    var idx = text.indexOf(exact);
    var guard = 0;
    while (idx !== -1 && guard++ < 5000) {
      var before = text.slice(Math.max(0, idx - CONTEXT), idx);
      var after = text.slice(idx + exact.length, idx + exact.length + CONTEXT);
      var score = commonSuffix(before, h.prefix || "") + commonPrefix(after, h.suffix || "");
      var dist = Math.abs(idx - (h.start || 0));
      if (score > bestScore || (score === bestScore && dist < bestDist)) {
        best = idx; bestScore = score; bestDist = dist;
      }
      idx = text.indexOf(exact, idx + 1);
    }
    return best === null ? null : { start: best, end: best + exact.length };
  }

  function wrap(range, h) {
    var marks = [];
    slicesFor(range.start, range.end).forEach(function (sl) {
      var node = sl.node;
      if (!node.data.slice(sl.start, sl.end).trim()) return;
      if (node.parentElement && node.parentElement.closest(".katex-mathml, mark.m-hl")) return;
      var parentTag = node.parentElement ? node.parentElement.tagName : "";
      if (/^(TABLE|THEAD|TBODY|TFOOT|TR|OL|UL|DL)$/.test(parentTag)) return;
      if (sl.end < node.data.length) node.splitText(sl.end);
      var target = sl.start > 0 ? node.splitText(sl.start) : node;
      var m = document.createElement("mark");
      m.className = "m-hl" + (h.hasNote ? " m-has-note" : "");
      m.setAttribute("data-hl", h.id);
      m.setAttribute("data-color", COLORS[h.color] ? h.color : "yellow");
      target.parentNode.insertBefore(m, target);
      m.appendChild(target);
      marks.push(m);
    });
    return marks;
  }

  function paint(h) {
    if (!body) return false;
    var range = locate(body.textContent, h);
    if (!range) return false;
    return wrap(range, h).length > 0;
  }

  function marksFor(id) {
    return Array.prototype.filter.call(document.querySelectorAll("mark.m-hl"), function (m) {
      return m.getAttribute("data-hl") === id;
    });
  }

  function unwrap(m) {
    var p = m.parentNode;
    while (m.firstChild) p.insertBefore(m.firstChild, m);
    p.removeChild(m);
    p.normalize();
  }

  function uuid() {
    if (window.crypto && crypto.randomUUID) return crypto.randomUUID().toUpperCase();
    return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g, function (c) {
      var r = Math.random() * 16 | 0; return (c === "x" ? r : (r & 0x3 | 0x8)).toString(16);
    }).toUpperCase();
  }

  // ---------- Selection -> highlight ----------

  function currentRange() {
    var sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount || !body) return null;
    var r = sel.getRangeAt(0);
    if (!body.contains(r.commonAncestorContainer)) return null;
    return r;
  }

  function highlightSelection(color) {
    var r = currentRange();
    if (!r) return null;
    var text = body.textContent;
    var start = offsetOf(r.startContainer, r.startOffset);
    var end = offsetOf(r.endContainer, r.endOffset);
    // Trim surrounding whitespace so the stored quote is clean.
    while (start < end && /\s/.test(text[start])) start++;
    while (end > start && /\s/.test(text[end - 1])) end--;
    if (end - start < 1) return null;
    var h = {
      id: uuid(),
      exact: text.slice(start, end),
      prefix: text.slice(Math.max(0, start - CONTEXT), start),
      suffix: text.slice(end, end + CONTEXT),
      start: start,
      end: end,
      color: COLORS[color] ? color : "yellow",
      hasNote: false
    };
    var marks = wrap({ start: start, end: end }, h);
    window.getSelection().removeAllRanges();
    lastSelectionState = false;
    post("selection", { active: false });
    if (!marks.length) return null;
    h.section = sectionTitleFor(marks[0]);
    return h;
  }

  function sectionTitleFor(node) {
    var sec = node.closest ? node.closest("section[data-title]") : null;
    return sec ? sec.getAttribute("data-title") : "";
  }

  function updateHighlight(id, color, hasNote) {
    marksFor(id).forEach(function (m) {
      if (COLORS[color]) m.setAttribute("data-color", color);
      m.classList.toggle("m-has-note", !!hasNote);
    });
  }

  function removeHighlight(id) { marksFor(id).forEach(unwrap); }

  function scrollToHighlight(id) {
    var ms = marksFor(id);
    if (!ms.length) return false;
    ms[0].scrollIntoView({ block: "center", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
    ms.forEach(function (m) {
      m.classList.remove("m-flash"); void m.offsetWidth; m.classList.add("m-flash");
    });
    return true;
  }

  // ---------- Events ----------

  var lastSelectionState = false;
  var selTimer = null;
  document.addEventListener("selectionchange", function () {
    clearTimeout(selTimer);
    selTimer = setTimeout(function () {
      var active = !!currentRange();
      if (active !== lastSelectionState) {
        lastSelectionState = active;
        post("selection", { active: active });
      }
    }, 180);
  });

  document.addEventListener("click", function (ev) {
    var mark = ev.target.closest && ev.target.closest("mark.m-hl");
    if (mark && window.getSelection().isCollapsed) {
      ev.preventDefault();
      post("tapHighlight", { id: mark.getAttribute("data-hl") });
      return;
    }
    var a = ev.target.closest && ev.target.closest("a[href]");
    if (a) {
      ev.preventDefault();
      var href = a.getAttribute("href");
      if (href.charAt(0) === "#") {
        var id = decodeURIComponent(href.slice(1));
        var t = document.getElementById(id);
        if (t) {
          var det = t.closest("details");
          if (det) det.open = true;
          t.scrollIntoView({ block: "start", behavior: "smooth" });
        }
        return;
      }
      post("link", { href: a.href });
      return;
    }
    var img = ev.target.closest && ev.target.closest("figure img, #margin-body img");
    if (img) {
      // Springer Nature CDN: /lw685/ etc. -> /full/ for the original resolution.
      var src = img.src.replace(/\/(lw|m|w)\d+\//, "/full/");
      post("image", { src: src, alt: img.alt || "" });
    }
  }, true);

  var progressTimer = null;
  window.addEventListener("scroll", function () {
    if (progressTimer) return;
    progressTimer = setTimeout(function () {
      progressTimer = null;
      var max = document.documentElement.scrollHeight - window.innerHeight;
      post("progress", { value: max > 0 ? Math.min(1, Math.max(0, window.scrollY / max)) : 0 });
    }, 400);
  }, { passive: true });

  function restoreProgress(p) {
    if (!(p > 0.01)) return;
    function go() {
      var max = document.documentElement.scrollHeight - window.innerHeight;
      window.scrollTo(0, Math.round(max * p));
    }
    go();
    // Images change the layout as they arrive; re-apply once after load.
    if (document.readyState !== "complete") window.addEventListener("load", go, { once: true });
    else setTimeout(go, 600);
  }

  // ---------- Text to speech ----------

  // Paragraph-sized chunks of the article in reading order, cleaned for speech:
  // no citation markers, figures, tables, references or back matter.
  function speechParagraphs() {
    if (!body) return [];
    var out = [];
    var title = document.querySelector("h1.m-title");
    if (title) {
      title.setAttribute("data-say", "0");
      out.push({ index: 0, kind: "heading", text: clean(title.textContent) });
    }
    var nodes = body.querySelectorAll("h2, h3, h4, p, li, blockquote");
    Array.prototype.forEach.call(nodes, function (n) {
      if (n.closest("details.m-back, figure, table, .m-notice, .m-empty, .m-refs")) return;
      if (n.tagName === "LI" && n.querySelector("p")) return;            // its <p> children are read instead
      if (n.tagName === "P" && n.parentElement.closest("blockquote")) return;
      var text = speakable(n);
      if (!text || !/[A-Za-z]/.test(text)) return;
      var i = out.length;
      n.setAttribute("data-say", String(i));
      out.push({ index: i, kind: /^H/.test(n.tagName) ? "heading" : "paragraph", text: text });
    });
    return out;
  }

  function clean(t) { return String(t || "").replace(/\s+/g, " ").trim(); }

  function speakable(node) {
    var c = node.cloneNode(true);
    // Citation markers like <sup>1,2</sup> or <sup>3–5</sup>.
    Array.prototype.forEach.call(c.querySelectorAll("sup"), function (s) {
      if (/^[\s\d,\u2013\u2014\-–]+$/.test(s.textContent)) s.remove();
    });
    Array.prototype.forEach.call(c.querySelectorAll(".katex-display, .katex"), function (k) {
      k.replaceWith(document.createTextNode(" (equation) "));
    });
    Array.prototype.forEach.call(c.querySelectorAll("figure, table, img"), function (x) { x.remove(); });
    return clean(c.textContent)
      .replace(/\(\s*\)/g, "")
      .replace(/\s+([,.;:])/g, "$1")
      .replace(/\bFig\.\s/g, "Figure ")
      .replace(/\bFigs\.\s/g, "Figures ")
      .replace(/\bet al\./g, "et al")
      .replace(/\be\.g\./g, "for example")
      .replace(/\bi\.e\./g, "that is");
  }

  var speaking = null;
  function markSpeaking(i, follow) {
    if (speaking) speaking.classList.remove("m-speaking");
    speaking = document.querySelector('[data-say="' + Number(i) + '"]');
    if (!speaking) return false;
    speaking.classList.add("m-speaking");
    if (follow) {
      var r = speaking.getBoundingClientRect();
      if (r.top < 60 || r.bottom > window.innerHeight - 140) {
        speaking.scrollIntoView({ block: "center", behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
      }
    }
    return true;
  }

  function clearSpeaking() {
    if (speaking) speaking.classList.remove("m-speaking");
    speaking = null;
  }

  // First paragraph at or below the top of the viewport: "start reading from here".
  function firstVisibleParagraph() {
    var nodes = document.querySelectorAll("[data-say]");
    for (var k = 0; k < nodes.length; k++) {
      if (nodes[k].getBoundingClientRect().bottom > 80) return Number(nodes[k].getAttribute("data-say"));
    }
    return 0;
  }

  window.Margin = {
    render: render,
    applySettings: applySettings,
    highlightSelection: highlightSelection,
    updateHighlight: updateHighlight,
    removeHighlight: removeHighlight,
    scrollToHighlight: scrollToHighlight,
    hasSelection: function () { return !!currentRange(); },
    speechParagraphs: speechParagraphs,
    markSpeaking: markSpeaking,
    clearSpeaking: clearSpeaking,
    firstVisibleParagraph: firstVisibleParagraph,
    _locate: locate
  };

  post("ready", {});
})();
