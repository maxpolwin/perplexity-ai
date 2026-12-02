// Article extractor. Runs inside a nature.com article page (isolated content
// world, page JavaScript disabled). Concatenated after sanitize.js and executed
// as the body of an async function: the final `return` hands JSON to Swift.
"use strict";

var MarginExtract = (function () {
  var DROP_SECTIONS = /^(access options|rights and permissions|about this article|comments|change history|similar content being viewed by others|subjects|this article is cited by|cite this article|search|quick links|nature briefing|related articles)$/i;
  var BACK_SECTIONS = /^(acknowledg(e)?ments|author information|ethics declarations|peer review|additional information|supplementary information|extended data|source data|author contributions|competing interests|funding|electronic supplementary material|reporting summary)$/i;

  function text(el) { return el ? el.textContent.replace(/\s+/g, " ").trim() : ""; }
  function meta(name) {
    var m = document.querySelector('meta[name="' + name + '"]');
    return m && m.content ? m.content.trim() : null;
  }
  function metas(name) {
    return Array.prototype.map.call(document.querySelectorAll('meta[name="' + name + '"]'), function (m) {
      return (m.content || "").trim();
    }).filter(Boolean);
  }

  // citation_author is "Family, Given"; show "Given Family".
  function displayName(n) {
    var parts = n.split(",");
    if (parts.length !== 2) return n.trim();
    return (parts[1].trim() + " " + parts[0].trim()).trim();
  }

  function topLevelSections(scope) {
    var all = Array.prototype.slice.call(scope.querySelectorAll("section[data-title]"));
    return all.filter(function (s) {
      var p = s.parentElement;
      while (p && p !== scope) {
        if (p.matches && p.matches("section[data-title]")) return false;
        p = p.parentElement;
      }
      return true;
    });
  }

  function sectionContent(section) {
    // Nature wraps each section as h2.c-article-section__title + div.c-article-section__content.
    var c = section.querySelector(".c-article-section__content");
    if (c) return c;
    var clone = section.cloneNode(true);
    var h = clone.querySelector("h1, h2");
    if (h) h.remove();
    return clone;
  }

  function references(section) {
    var items = section.querySelectorAll("li.c-article-references__item, ol li");
    var out = [];
    Array.prototype.forEach.call(items, function (li, i) {
      var p = li.querySelector(".c-article-references__text") || li.querySelector("p") || li;
      var id = p.getAttribute("id") || li.getAttribute("id") || ("ref-" + (i + 1));
      var doiLink = li.querySelector('a[href*="doi.org/"]');
      var gs = li.querySelector('a[href*="scholar.google"]');
      out.push({
        id: id,
        text: text(p).slice(0, 2000),
        url: doiLink ? MarginSanitize.safeURL(doiLink.getAttribute("href"), document.baseURI, false) : null,
        scholar: gs ? MarginSanitize.safeURL(gs.getAttribute("href"), document.baseURI, false) : null
      });
    });
    return out;
  }

  function fallbackBody(scope) {
    // News, comment and editorial pages have no data-title sections.
    var wrapper = document.createElement("div");
    var nodes = scope.querySelectorAll("p, h2, h3, figure, blockquote, ul, ol, table");
    Array.prototype.forEach.call(nodes, function (n) {
      // Skip nodes nested inside another collected node.
      var p = n.parentElement, nested = false;
      while (p && p !== scope) {
        if (/^(P|FIGURE|BLOCKQUOTE|UL|OL|TABLE)$/.test(p.tagName)) { nested = true; break; }
        p = p.parentElement;
      }
      if (!nested) wrapper.appendChild(n.cloneNode(true));
    });
    return wrapper;
  }

  function run() {
    var base = document.baseURI;
    var title = meta("citation_title") || meta("dc.title") || text(document.querySelector("h1"));
    var result = {
      url: (document.querySelector('link[rel="canonical"]') || {}).href || location.href,
      doi: meta("citation_doi") || meta("prism.doi") || meta("dc.identifier"),
      title: title || "",
      journal: meta("citation_journal_title") || meta("prism.publicationName") || meta("og:site_name"),
      published: meta("citation_online_date") || meta("citation_publication_date") || meta("dc.date") || meta("prism.publicationDate"),
      articleType: meta("citation_article_type") || meta("dc.type") || null,
      authors: metas("citation_author").map(displayName).slice(0, 200),
      standfirst: null,
      abstractHTML: null,
      sections: [],
      references: [],
      pdfURL: MarginSanitize.safeURL(meta("citation_pdf_url"), base, false),
      paywalled: false,
      hasFullText: false,
      extractedAt: new Date().toISOString()
    };
    if (!result.authors.length) {
      result.authors = Array.prototype.map.call(
        document.querySelectorAll('[data-test="author-name"], .c-article-author-list__item a'), text
      ).filter(Boolean).slice(0, 200);
    }
    var teaser = document.querySelector(".c-article-teaser-text, .article__teaser, [data-test='article-teaser']");
    result.standfirst = teaser ? text(teaser) : meta("description");

    var scope = document.querySelector(".c-article-body") || document.querySelector("article") || document.querySelector("main") || document.body;
    var sections = topLevelSections(document.querySelector("article") || scope);
    var mainChars = 0;

    sections.forEach(function (s) {
      var name = (s.getAttribute("data-title") || "").trim();
      if (!name || DROP_SECTIONS.test(name)) return;
      if (/^abstract$/i.test(name)) {
        result.abstractHTML = MarginSanitize.nodeToHTML(sectionContent(s), base);
        return;
      }
      if (/^references$/i.test(name)) { result.references = references(s); return; }
      var html = MarginSanitize.nodeToHTML(sectionContent(s), base);
      if (!html.trim()) return;
      var back = BACK_SECTIONS.test(name);
      if (!back) mainChars += text(s).length;
      result.sections.push({ id: s.id || null, title: name, html: html, back: back });
    });

    if (!result.sections.length && !result.abstractHTML) {
      var fb = fallbackBody(scope);
      var html = MarginSanitize.nodeToHTML(fb, base);
      if (html.trim()) {
        mainChars = text(fb).length;
        result.sections.push({ id: null, title: "", html: html, back: false });
      }
    }

    result.paywalled = !!document.querySelector(
      '[data-test="access-options"], #access-options, .c-article-access-provider, [data-component="entitlement-box"], .c-article-buy-box'
    ) && mainChars < 4000;
    result.hasFullText = mainChars >= 600;
    return result;
  }

  return { run: run };
})();
