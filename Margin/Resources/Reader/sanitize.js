// Allowlist HTML sanitizer shared by the extractor (runs inside nature.com pages)
// and the reader (re-sanitizes stored content before rendering).
// Output is built in an inert document, so no script, handler or style survives.
"use strict";

var MarginSanitize = (function () {
  // Tag -> allowed attributes. Anything not listed is unwrapped (children kept).
  var ALLOWED = {
    P: [], H2: [], H3: [], H4: [], H5: [], H6: [],
    EM: [], I: [], STRONG: [], B: [], U: [], SMALL: [], SUP: [], SUB: [],
    SPAN: [], CODE: [], PRE: [], BR: [], HR: [], BLOCKQUOTE: [],
    A: ["href"], UL: [], OL: ["start"], LI: [], DL: [], DT: [], DD: [],
    FIGURE: [], FIGCAPTION: [], IMG: ["src", "alt"],
    TABLE: [], THEAD: [], TBODY: [], TFOOT: [], TR: [],
    TH: ["colspan", "rowspan"], TD: ["colspan", "rowspan"], CAPTION: []
  };

  // Removed together with their content.
  var DROP = {
    SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, IFRAME: 1, OBJECT: 1, EMBED: 1, FORM: 1,
    INPUT: 1, BUTTON: 1, SELECT: 1, TEXTAREA: 1, SVG: 1, TEMPLATE: 1, LINK: 1,
    META: 1, VIDEO: 1, AUDIO: 1, CANVAS: 1, NAV: 1, ASIDE: 1, HEADER: 1,
    FOOTER: 1, SOURCE: 1, DIALOG: 1
  };

  // Site furniture that carries no reading value (screen-reader duplicates,
  // "Full size image" pills, share widgets, ads).
  var DROP_CLASS = /(^|\s)(u-visually-hidden|u-hide|c-article__pill-button|c-article-share-box|c-ad|ad-container|js-ad|c-reading-companion|c-article-buy-box)(\s|$)/;

  var ID_OK = /^[A-Za-z][\w:.-]{0,80}$/;
  var KEEP_CLASS = /(^|\s)(mathjax-tex|math)(\s|$)/;

  function safeURL(raw, base, forImage) {
    if (!raw) return null;
    var v = String(raw).trim();
    if (!forImage && v.charAt(0) === "#") return ID_OK.test(v.slice(1)) ? v : null;
    var u;
    try { u = new URL(v, base); } catch (e) { return null; }
    if (u.protocol === "http:") u.protocol = "https:";
    if (u.protocol === "https:") return u.href;
    if (!forImage && u.protocol === "mailto:") return u.href;
    return null;
  }

  function bestImageSource(img, base) {
    // Prefer the raster <img src>; fall back to the first srcset candidate.
    var src = img.getAttribute("src") || img.getAttribute("data-src");
    if (!src) {
      var set = img.getAttribute("srcset") || "";
      src = set.split(",")[0].trim().split(/\s+/)[0];
    }
    return safeURL(src, base, true);
  }

  function clean(node, out, doc, base) {
    for (var child = node.firstChild; child; child = child.nextSibling) {
      if (child.nodeType === 3) {
        out.appendChild(doc.createTextNode(child.data));
        continue;
      }
      if (child.nodeType !== 1) continue;
      var tag = child.tagName.toUpperCase();
      if (DROP[tag]) continue;
      var cls = child.getAttribute("class") || "";
      if (DROP_CLASS.test(cls)) continue;
      if (child.getAttribute("aria-hidden") === "true" && tag !== "SPAN") continue;
      if (child.hasAttribute("hidden")) continue;

      // Links that only wrap a figure image: keep the image, lose the link.
      if (tag === "A" && child.querySelector && child.querySelector("img")) {
        clean(child, out, doc, base);
        continue;
      }
      if (tag === "PICTURE") { clean(child, out, doc, base); continue; }

      var allowed = ALLOWED[tag];
      if (!allowed) { clean(child, out, doc, base); continue; }
      // A link whose target is unsafe or missing keeps its text but stops being a link.
      if (tag === "A" && !safeURL(child.getAttribute("href"), base, false)) { clean(child, out, doc, base); continue; }

      var el = doc.createElement(tag.toLowerCase());
      var id = child.getAttribute("id");
      if (id && ID_OK.test(id)) el.setAttribute("id", id);
      if (KEEP_CLASS.test(cls)) el.setAttribute("class", "math");

      for (var i = 0; i < allowed.length; i++) {
        var name = allowed[i];
        if (tag === "IMG" && name === "src") {
          var s = bestImageSource(child, base);
          if (!s) { el = null; break; }
          el.setAttribute("src", s);
          el.setAttribute("loading", "lazy");
          continue;
        }
        var val = child.getAttribute(name);
        if (val == null) continue;
        if (name === "href") {
          val = safeURL(val, base, false);
          if (!val) continue;
        } else if (name === "colspan" || name === "rowspan" || name === "start") {
          if (!/^\d{1,3}$/.test(val)) continue;
        } else {
          val = String(val).slice(0, 500);
        }
        el.setAttribute(name, val);
      }
      if (!el) continue;
      if (tag !== "IMG" && tag !== "BR" && tag !== "HR") clean(child, el, doc, base);
      // Drop empty inline wrappers left over after cleaning.
      if ((tag === "SPAN" || tag === "A" || tag === "P") && !el.textContent.trim() && !el.querySelector("img")) continue;
      out.appendChild(el);
    }
  }

  // node: an Element (from any document). Returns a sanitized HTML string.
  function nodeToHTML(node, base) {
    var doc = document.implementation.createHTMLDocument("");
    var root = doc.createElement("div");
    clean(node, root, doc, base || document.baseURI);
    return root.innerHTML;
  }

  // html: an untrusted HTML string. Parsed inertly (scripts never execute).
  function htmlToHTML(html, base) {
    // <template> content is inert: no resource loads, no event handlers.
    var t = document.createElement("template");
    t.innerHTML = String(html || "");
    return nodeToHTML(t.content, base);
  }

  return { nodeToHTML: nodeToHTML, htmlToHTML: htmlToHTML, safeURL: safeURL };
})();
