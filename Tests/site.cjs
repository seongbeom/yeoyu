// Optional, offline. Run from the repository root with playwright-core available.
// Add --cards only when intentionally regenerating the two public preview images.
const { chromium } = require(process.env.PW || "playwright-core");
const assert = require("node:assert/strict");
const { pathToFileURL } = require("node:url");
const { resolve } = require("node:path");

async function inspect(page, lang, width) {
  const en = lang === "en";
  const source = resolve("docs", en ? "en.html" : "index.html");
  await page.setViewportSize({width, height: width === 1200 ? 630 : 900});
  await page.emulateMedia({reducedMotion: "reduce"});
  await page.goto(pathToFileURL(source).href);
  await page.waitForSelector("#curve[d]");
  assert.equal(await page.locator("html").getAttribute("lang"), lang);
  await page.locator("#screen").evaluate(image => image.decode());
  if (width === 1200 && process.argv.includes("--cards")) {
    // Keep the actual demo and copy. Hide navigation for link previews.
    const style = await page.addStyleTag({content: `
      header,.actions,.preview,.supported {display:none}
      .hero {display:grid;align-items:center;height:630px}
      .split {padding:0;grid-template-columns:40% 56%}
      .pitch:before {content:"YEOYU";font:850 34px/1 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:-.055em;color:#95dafa}
      .pitch small {display:block;margin-top:24px}
      .switch {margin:14px 0}
      #chart {height:58px}
      .pitch p {font-size:19px}
    `});
    await page.screenshot({path: resolve("docs", "flow-" + lang + ".png")});
    await style.evaluate(node => node.remove());
  }
  for (const [index, memory] of ["6.4 GB", "0.6 GB", "3.7 GB", "5.1 GB"].entries()) {
    await page.locator(".switch button").nth(index).click();
    assert.equal(await page.locator("#memory").innerText(), memory);
    assert.equal(await page.locator(".switch [aria-pressed=true]").count(), 1);
    assert.equal(await page.locator("#play").innerText(), en ? "▶ Play" : "▶ 재생");
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width);
    assert.equal(await page.locator(".demo").getAttribute("data-state"), String(index));
    assert.ok(await page.locator(".job").evaluateAll(rows => rows.every(row => {
      const label = row.querySelector("b").getBoundingClientRect();
      const result = row.querySelector("span").getBoundingClientRect();
      return label.right <= result.left;
    })));
  }
  assert.deepEqual(await page.locator(".job span").allInnerTexts(), en
    ? ["Complete", "Retry allowed", "Running"]
    : ["빌드 완료", "재요청 허용", "실행 중"]);
  assert.ok((await page.locator("#commands").innerText()).includes("brew install --formula seongbeom/yeoyu/yeoyu"));
  await page.locator("#play").click();
  assert.equal(await page.locator(".demo").getAttribute("data-state"), "0");
  await page.locator("#play").click();
  for (const button of await page.locator(".selector button").all()) {
    await button.click();
    await page.locator("#screen").evaluate(image => image.decode());
    assert.equal(await page.locator("#screen").getAttribute("src"), await page.locator("#full").getAttribute("href"));
  }
  await page.emulateMedia({reducedMotion: "no-preference"});
  await page.locator(".switch button").first().click();
  assert.equal(await page.locator("#elapsed").innerText(), "00:00");
  console.log(lang, width, "OK");
}

async function main() {
  const browser = await chromium.launch({
    executablePath: process.env.BROWSER_BIN,
    args: ["--disable-background-networking", "--disable-sync", "--disable-extensions", "--renderer-process-limit=1"]
  });
  try {
    const page = await browser.newPage({offline:true});
    const errors = [];
    page.on("pageerror", e => errors.push(e.message));
    page.on("request", r => { if (!r.url().startsWith("file:")) errors.push(r.url()); });
    for (const lang of ["ko","en"]) {
      for (const width of [320,390,860,1200,1440]) await inspect(page, lang, width);
    }
    assert.deepEqual(errors, []);
  } finally {
    await browser.close();
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
