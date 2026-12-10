// Optional developer test: install playwright and its WebKit, then run with Node.
// PLAYWRIGHT_PATH and WEBKIT_BIN can point at an existing installation.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { once } = require('node:events');
const { webkit } = require(process.env.PLAYWRIGHT_PATH || 'playwright');

const web = path.resolve(__dirname, '../web');
const cues = Array.from({ length: 24 }, (_, i) => ({
  a: i * 5, b: (i + 1) * 5, speaker: 'Dispatch',
  zh: `第 ${i + 1} 条广播，下一班车即将进站。`,
  src: `Announcement ${i + 1}. The next train is approaching the platform.`
}));
const snapshot = {status: 'locked', lib: 'radio', track: 1, title: '测试广播', pos: 1, cues};
const speech = {status: 'transcribing', src: 'A long line of speech. '.repeat(100).trim()};
const mime = {html: 'text/html; charset=utf-8', css: 'text/css', js: 'text/javascript', png: 'image/png', webmanifest: 'application/manifest+json'};
const clients = new Set();
let connections = 0;

function send(response, data) {
  response.write('event: state\ndata: ' + JSON.stringify(data) + '\n\n');
}

const server = http.createServer((request, response) => {
  if (request.url === '/events' || request.url === '/speech-events') {
    response.writeHead(200, {'Content-Type': 'text/event-stream'});
    if (request.url === '/events') {
      connections++;
      clients.add(response);
      request.on('close', () => clients.delete(response));
      send(response, snapshot);
    } else {
      send(response, speech);
    }
    return;
  }
  const name = request.url === '/' ? 'index.html' : request.url.slice(1);
  if (name !== path.basename(name) || !mime[path.extname(name).slice(1)] || !fs.existsSync(path.join(web, name))) {
    response.writeHead(404).end();
    return;
  }
  let body = fs.readFileSync(path.join(web, name));
  // Desktop WebKit supplies zero insets. Exercise the layout with a simulated notch.
  if (name === 'style.css') body = body.toString().replace(/env\(safe-area-inset-(left|right|bottom)\)/g, (_, edge) => edge === 'bottom' ? '18px' : '47px');
  response.writeHead(200, {'Content-Type': mime[path.extname(name).slice(1)]}).end(body);
});

async function textEquals(page, selector, text) {
  await page.waitForFunction(([id, expected]) => document.querySelector(id)?.textContent === expected, [selector, text]);
}

// Verify the last glyph can be reached and is actually visible, including through nested scrollers.
async function tailIsReachable(locator) {
  return locator.evaluate(el => {
    const text = el.firstChild;
    const range = new Range();
    range.setStart(text, text.length - 1);
    range.setEnd(text, text.length);
    for (let a = el; a; a = a.parentElement) {
      if (a !== document.scrollingElement && !['scroll', 'auto'].includes(getComputedStyle(a).overflowY)) continue;
      const bottom = a === document.scrollingElement ? innerHeight : a.getBoundingClientRect().bottom;
      a.scrollTop += Math.max(0, range.getBoundingClientRect().bottom - bottom + 2);
    }
    const box = range.getBoundingClientRect();
    return el.contains(document.elementFromPoint((box.left + box.right) / 2, (box.top + box.bottom) / 2));
  });
}

async function run() {
  const browser = await webkit.launch(process.env.WEBKIT_BIN ? {executablePath: process.env.WEBKIT_BIN} : {});
  server.listen(0, '127.0.0.1');
  const timer = setInterval(() => {
    for (const client of clients) send(client, {status: 'locked', lib: 'radio', track: 1, pos: 1});
  }, 250);
  try {
    await once(server, 'listening');
    const url = 'http://127.0.0.1:' + server.address().port;
    const page = await browser.newPage({isMobile: true, hasTouch: true, viewport: {width: 844, height: 390}});
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.goto(url, {waitUntil: 'domcontentloaded'});
    await textEquals(page, '#zh', cues[0].zh);
    await page.click('#toggle-sync');
    await page.click('#nudge-forward');
    await textEquals(page, '#offset-value', '+100 ms');
    await page.click('#toggle-sync');
    const initial = connections;
    const fullscreen = page.getByRole('button', {name: '全屏', exact: true});

    for (const [width, height] of [[390,844], [568,250], [667,250], [844,390], [1024,768], [1194,834]]) {
      await page.setViewportSize({width, height});
      await textEquals(page, '#zh', cues[0].zh);
      await textEquals(page, '#offset-value', '+100 ms');
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width, 'horizontal overflow');
      assert(await fullscreen.isVisible(), `${width}×${height} missing fullscreen button`);
      if (width < height) continue;
      const tools = await page.locator('#toggle-sync').boundingBox();
      assert(tools && tools.y >= 0 && tools.y + tools.height <= height && tools.x + tools.width <= width - 47);
      for (const [button, target, expected] of [
        ['#toggle-transcript', '#cue-list li:last-child small', cues.at(-1).src],
        ['#toggle-speech', '#heard', speech.src]
      ]) {
        await page.click(button);
        await textEquals(page, target, expected);
        assert(await tailIsReachable(page.locator(target)), `${width}×${height} clipped ${target}`);
        await page.click(button);
      }
    }
    await page.setViewportSize({width: 390, height: 844});
    await page.evaluate(() => {
      Object.defineProperties(document, {
        fullscreenEnabled: {value: false},
        webkitFullscreenEnabled: {value: false}
      });
      Object.defineProperties(navigator, {
        standalone: {value: false},
        maxTouchPoints: {value: 5}
      });
    });
    await fullscreen.click();
    const hint = page.locator('#fullscreen-hint');
    assert(await hint.isVisible());
    assert.match(await hint.textContent(), /添加到主屏幕/);
    assert.equal(connections, initial, 'changing the viewer layout caused a new main EventSource');
    await page.close();

    const desktop = await browser.newPage();
    desktop.on('pageerror', error => errors.push(error.message));
    await desktop.goto(url, {waitUntil: 'domcontentloaded'});
    await textEquals(desktop, '#zh', cues[0].zh);
    const desktopConnections = connections;
    await desktop.getByRole('button', {name: '全屏', exact: true}).press('Enter');
    await textEquals(desktop, '#toggle-fullscreen', '退出全屏');
    assert(await desktop.evaluate(() => document.fullscreenElement === document.documentElement));
    await textEquals(desktop, '#zh', cues[0].zh);
    await desktop.getByRole('button', {name: '退出全屏', exact: true}).click();
    await textEquals(desktop, '#toggle-fullscreen', '全屏');
    assert.equal(await desktop.evaluate(() => document.fullscreenElement), null);
    assert.equal(connections, desktopConnections, 'fullscreen caused a new main EventSource');
    assert.deepEqual(errors, []);
    console.log('WebKit landscape and fullscreen regression passed.');
  } finally {
    clearInterval(timer);
    await browser.close();
    server.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
