// End-to-end tests for the reader JavaScript (extractor, sanitizer, renderer,
// highlight anchoring) in headless Chromium.
// Run: node --test Tests/js/   (needs Playwright with a Chromium build)
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const { chromium } = require("playwright");

const here = path.dirname(fileURLToPath(import.meta.url));
const readerDir = path.resolve(here, "../../Margin/Resources/Reader");
const fixture = readFileSync(path.join(here, "fixtures/nature-article.html"), "utf8");
const extractSource =
  readFileSync(path.join(readerDir, "sanitize.js"), "utf8") + "\n" +
  readFileSync(path.join(readerDir, "extract.js"), "utf8") + "\n" +
  "return JSON.stringify(MarginExtract.run());";

const PNG = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=", "base64");

let browser;
let article;

before(async () => {
  browser = await chromium.launch();
});
after(async () => { await browser.close(); });

async function extract(html) {
  // Mirrors the app: page JavaScript off, extractor injected by the host.
  const ctx = await browser.newContext({ javaScriptEnabled: false });
  const page = await ctx.newPage();
  await page.route("**/*", (route) => {
    const url = route.request().url();
    if (url.startsWith("https://www.nature.com/articles/")) {
      return route.fulfill({ status: 200, contentType: "text/html", body: html });
    }
    return route.fulfill({ status: 200, contentType: "image/png", body: PNG });
  });
  await page.goto("https://www.nature.com/articles/s41586-000-00000-0");
  const pageScriptRan = await page.evaluate(() => window.__pageScriptRan === true);
  const json = await page.evaluate((src) => new Function(src)(), extractSource);
  await ctx.close();
  return { result: JSON.parse(json), pageScriptRan };
}

async function openReader() {
  const ctx = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const page = await ctx.newPage();
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  // CSP reports for blocked inline handlers are expected (defence in depth); anything else is a failure.
  page.on("console", (m) => { if (m.type() === "error" && !m.text().includes("Content Security Policy")) errors.push(m.text()); });
  await page.route("https://**/*", (route) => route.fulfill({ status: 200, contentType: "image/png", body: PNG }));
  await page.addInitScript(() => { window.__marginTestSink = []; });
  await page.goto(pathToFileURL(path.join(readerDir, "reader.html")).href);
  await page.waitForFunction(() => window.Margin && window.__marginTestSink.some((m) => m.type === "ready"));
  return { page, ctx, errors };
}

async function selectText(page, needle, occurrence = 0) {
  return page.evaluate(([needle, occurrence]) => {
    const body = document.getElementById("margin-body");
    const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
    let n, seen = 0;
    while ((n = walker.nextNode())) {
      let i = n.data.indexOf(needle);
      while (i !== -1) {
        if (seen++ === occurrence) {
          const r = document.createRange();
          r.setStart(n, i);
          r.setEnd(n, i + needle.length);
          const s = window.getSelection();
          s.removeAllRanges();
          s.addRange(r);
          return true;
        }
        i = n.data.indexOf(needle, i + 1);
      }
    }
    return false;
  }, [needle, occurrence]);
}

test("extractor pulls metadata, sections and references without running page JS", async () => {
  const { result, pageScriptRan } = await extract(fixture);
  article = result;
  assert.equal(pageScriptRan, false);
  assert.equal(result.title, "Coherent dynamics in a synthetic lattice");
  assert.equal(result.doi, "10.1038/s41586-000-00000-0");
  assert.equal(result.journal, "Nature");
  assert.deepEqual(result.authors, ["Ada Example", "Ben Placeholder", "Chen Sample"]);
  assert.equal(result.pdfURL, "https://www.nature.com/articles/s41586-000-00000-0.pdf");
  assert.ok(result.abstractHTML.includes("coherent dynamics"));
  assert.deepEqual(result.sections.map((s) => [s.title, s.back]), [["Main", false], ["Methods", false], ["Acknowledgements", true]]);
  assert.equal(result.references.length, 1);
  assert.equal(result.references[0].id, "ref-CR1");
  assert.equal(result.references[0].url, "https://doi.org/10.1038/example");
  assert.equal(result.hasFullText, true);
  assert.equal(result.paywalled, false);
});

test("sanitizer strips scripts, handlers, javascript: URLs and site furniture", async () => {
  const main = article.sections[0].html + article.sections[1].html;
  assert.ok(!/onclick|onerror|javascript:|<script|<iframe|document\.write/i.test(main), main);
  assert.ok(!main.includes("screen reader duplicate"));
  assert.ok(!main.includes("Full size image"));
  assert.ok(main.includes('src="https://media.springernature.com/lw685/springer-static/image/fig1.png"'));
  assert.ok(!main.includes('src="x"'), "relative non-https image should resolve to https or drop");
  assert.ok(main.includes("<table>"));
  assert.ok(main.includes("with a script link and"), "unsafe link keeps its text without becoming a link");
  assert.ok(!/<a>a script link<\/a>/.test(main));
  assert.ok(article.abstractHTML.includes('href="https://www.nature.com/articles/s41586-000-00000-0#ref-CR1"'));
  assert.ok(article.abstractHTML.includes('class="math"'));
});

test("paywalled page reports abstract-only", async () => {
  const paywalled = fixture
    .replace(/<div class="main-content">[\s\S]*?<\/div>\s*<section data-title="References">/, '<div data-test="access-options">Buy article</div><section data-title="References">');
  const { result } = await extract(paywalled);
  assert.equal(result.hasFullText, false);
  assert.equal(result.paywalled, true);
  assert.ok(result.abstractHTML);
});

test("reader renders the article, math and figures without errors", async () => {
  const { page, ctx, errors } = await openReader();
  await page.evaluate((a) => Margin.render({ article: a, highlights: [], settings: { theme: "dark", font: "serif", fontSize: 19 }, progress: 0 }), article);
  const info = await page.evaluate(() => ({
    title: document.querySelector("h1.m-title").textContent,
    kicker: document.querySelector(".m-kicker").textContent,
    katex: document.querySelectorAll(".katex").length,
    figures: document.querySelectorAll("figure img").length,
    refs: document.querySelectorAll("ol.m-refs li").length,
    tableWrapped: !!document.querySelector(".m-table-wrap > table"),
    theme: document.documentElement.className,
    rendered: window.__marginTestSink.find((m) => m.type === "rendered")
  }));
  assert.equal(info.title, "Coherent dynamics in a synthetic lattice");
  assert.ok(info.kicker.startsWith("Nature"));
  assert.equal(info.katex, 1);
  assert.equal(info.figures, 1);
  assert.equal(info.refs, 1);
  assert.ok(info.tableWrapped);
  assert.equal(info.theme, "theme-dark font-serif");
  assert.ok(info.rendered.words > 100);
  assert.deepEqual(errors, []);
  await ctx.close();
});

test("highlights round-trip: create, persist, re-anchor after re-render", async () => {
  const { page, ctx, errors } = await openReader();
  await page.evaluate((a) => Margin.render({ article: a, highlights: [], settings: {}, progress: 0 }), article);

  // "coherence time matters" occurs three times; the stored context must pick the right one.
  assert.ok(await selectText(page, "coherence time matters a great deal"));
  const h1 = await page.evaluate(() => Margin.highlightSelection("blue"));
  assert.ok(h1 && h1.id);
  assert.equal(h1.exact, "coherence time matters a great deal");
  assert.equal(h1.color, "blue");
  assert.equal(h1.section, "Main");

  assert.ok(await selectText(page, "the coherence time matters. It closes"));
  const h2 = await page.evaluate(() => Margin.highlightSelection("not-a-colour"));
  assert.equal(h2.color, "yellow");

  // Re-render from scratch with stored highlights.
  await page.evaluate(([a, hs]) => { window.__marginTestSink.length = 0; Margin.render({ article: a, highlights: hs, settings: {}, progress: 0 }); }, [article, [h1, h2]]);
  const state = await page.evaluate(([id1, id2]) => ({
    one: Array.from(document.querySelectorAll(`mark[data-hl="${id1}"]`)).map((m) => m.textContent).join(""),
    two: Array.from(document.querySelectorAll(`mark[data-hl="${id2}"]`)).map((m) => m.textContent).join(""),
    twoContext: document.querySelector(`mark[data-hl="${id2}"]`).parentElement.textContent,
    orphaned: window.__marginTestSink.find((m) => m.type === "rendered").orphaned
  }), [h1.id, h2.id]);
  assert.equal(state.one, "coherence time matters a great deal");
  assert.equal(state.two, "the coherence time matters. It closes");
  assert.ok(state.twoContext.startsWith("A second paragraph"));
  assert.deepEqual(state.orphaned, []);

  // Update + remove.
  await page.evaluate((id) => Margin.updateHighlight(id, "pink", true), h1.id);
  assert.equal(await page.evaluate((id) => document.querySelector(`mark[data-hl="${id}"]`).dataset.color, h1.id), "pink");
  await page.evaluate((id) => Margin.removeHighlight(id), h1.id);
  assert.equal(await page.evaluate((id) => document.querySelectorAll(`mark[data-hl="${id}"]`).length, h1.id), 0);
  assert.deepEqual(errors, []);
  await ctx.close();
});

test("anchoring survives edits to the article text (quote + context fallback)", async () => {
  const { page, ctx } = await openReader();
  await page.evaluate((a) => Margin.render({ article: a, highlights: [], settings: {}, progress: 0 }), article);
  assert.ok(await selectText(page, "Samples were prepared by standard methods"));
  const h = await page.evaluate(() => Margin.highlightSelection("orange"));

  // Publisher inserts a sentence earlier in the article: offsets shift.
  const edited = structuredClone(article);
  edited.sections[0].html = "<p>A newly inserted correction notice paragraph that shifts every offset.</p>" + edited.sections[0].html;
  await page.evaluate(([a, hs]) => { window.__marginTestSink.length = 0; Margin.render({ article: a, highlights: hs, settings: {}, progress: 0 }); }, [edited, [h]]);
  const text = await page.evaluate((id) => Array.from(document.querySelectorAll(`mark[data-hl="${id}"]`)).map((m) => m.textContent).join(""), h.id);
  assert.equal(text, "Samples were prepared by standard methods");

  // A highlight whose text disappeared is reported as orphaned, not silently misplaced.
  const ghost = { ...h, id: "GHOST", exact: "text that no longer exists anywhere", start: 5 };
  await page.evaluate(([a, hs]) => { window.__marginTestSink.length = 0; Margin.render({ article: a, highlights: hs, settings: {}, progress: 0 }); }, [edited, [ghost]]);
  const orphaned = await page.evaluate(() => window.__marginTestSink.find((m) => m.type === "rendered").orphaned);
  assert.deepEqual(orphaned, ["GHOST"]);
  await ctx.close();
});

test("reader re-sanitizes stored content and routes links to the host", async () => {
  const { page, ctx, errors } = await openReader();
  const evil = structuredClone(article);
  evil.sections[0].html = '<p>Safe <a href="https://example.org/x">link</a><img src="https://x/y.png" onerror="window.__pwned=1"><script>window.__pwned=1</script></p>';
  evil.title = '<img src=x onerror="window.__pwned=1">Title';
  await page.evaluate((a) => Margin.render({ article: a, highlights: [], settings: {}, progress: 0 }), evil);
  await page.waitForTimeout(200);
  assert.equal(await page.evaluate(() => window.__pwned), undefined);
  assert.ok((await page.textContent("h1.m-title")).includes("<img"));

  await page.click('a[href="https://example.org/x"]');
  const link = await page.evaluate(() => window.__marginTestSink.find((m) => m.type === "link"));
  assert.equal(link.href, "https://example.org/x");
  assert.equal(page.url().startsWith("file:"), true);

  await page.evaluate(() => { const i = document.querySelector("figure img") || document.querySelector("#margin-body img"); i && i.click(); });
  assert.deepEqual(errors, []);
  await ctx.close();
});

test("settings are clamped and applied", async () => {
  const { page, ctx } = await openReader();
  await page.evaluate((a) => Margin.render({ article: a, highlights: [], settings: { theme: "sepia", font: "sans", fontSize: 99, measure: 1 }, progress: 0 }), article);
  const s = await page.evaluate(() => ({
    cls: document.documentElement.className,
    size: document.documentElement.style.getPropertyValue("--font-size"),
    measure: document.documentElement.style.getPropertyValue("--measure")
  }));
  assert.deepEqual(s, { cls: "theme-sepia font-sans", size: "30px", measure: "24em" });
  await ctx.close();
});

test("speech paragraphs are clean, ordered and drive follow-along marking", async () => {
  const { page, ctx, errors } = await openReader();
  await page.evaluate((a) => Margin.render({ article: a, highlights: [], settings: {}, progress: 0 }), article);
  const paras = await page.evaluate(() => Margin.speechParagraphs());
  const texts = paras.map((p) => p.text);
  assert.equal(paras[0].kind, "heading");
  assert.equal(texts[0], "Coherent dynamics in a synthetic lattice");
  assert.ok(texts.includes("Abstract"));
  const abs = texts.find((t) => t.startsWith("We report"));
  assert.ok(abs.includes("synthetic lattice. The energy"), "citation marker removed: " + abs);
  assert.ok(abs.includes("(equation)"), "math replaced: " + abs);
  assert.ok(texts.some((t) => t.startsWith("Lattice systems")));
  assert.ok(texts.includes("Sample preparation"));
  assert.ok(!texts.some((t) => t.includes("Schematic of the lattice")), "figure captions skipped");
  assert.ok(!texts.some((t) => t.includes("We thank the funders")), "back matter skipped");
  assert.ok(!texts.some((t) => t.includes("Prior lattice work")), "references skipped");
  assert.deepEqual(paras.map((p) => p.index), paras.map((_, i) => i));

  assert.equal(await page.evaluate(() => Margin.markSpeaking(2, true)), true);
  assert.equal(await page.evaluate(() => document.querySelectorAll(".m-speaking").length), 1);
  assert.equal(await page.evaluate(() => document.querySelector(".m-speaking").getAttribute("data-say")), "2");
  await page.evaluate(() => Margin.markSpeaking(3, false));
  assert.equal(await page.evaluate(() => document.querySelector(".m-speaking").getAttribute("data-say")), "3");
  await page.evaluate(() => Margin.clearSpeaking());
  assert.equal(await page.evaluate(() => document.querySelectorAll(".m-speaking").length), 0);
  assert.equal(typeof await page.evaluate(() => Margin.firstVisibleParagraph()), "number");
  assert.deepEqual(errors, []);
  await ctx.close();
});
