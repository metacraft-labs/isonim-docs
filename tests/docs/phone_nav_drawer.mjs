// Headless-browser checks for the phone navigation drawer.
//
// Usage: node phone_nav_drawer.mjs <url-or-dir> <open|close>
// A directory is served over HTTP on a free loopback port.
//
// Real phone emulation: mobile flag, device width 390, touch. Taps go
// through the touchscreen at a screen position. A click dispatched on the
// element by script is not used: that click still reaches a button the
// open drawer covers.

import { createRequire } from 'node:module';
import { existsSync, statSync, readFileSync } from 'node:fs';
import { dirname, resolve, extname, join, normalize } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from 'node:http';

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));

function loadPlaywright() {
  const candidates = [
    process.env.PLAYWRIGHT_MODULE,
    resolve(here, '../../../isonim/node_modules/playwright'),
    resolve(here, '../../node_modules/playwright'),
    'playwright',
  ].filter(Boolean);
  for (const candidate of candidates) {
    try {
      if (candidate === 'playwright' || existsSync(candidate)) {
        return require(candidate);
      }
    } catch {
      // Try the next location.
    }
  }
  throw new Error('playwright is not installed (looked next to isonim and on NODE_PATH)');
}

function chromePath() {
  const candidates = [
    process.env.CHROME_PATH,
    '/usr/bin/google-chrome',
    '/usr/bin/google-chrome-stable',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  ].filter(Boolean);
  for (const candidate of candidates) {
    if (existsSync(candidate)) return candidate;
  }
  return undefined;
}

const target = process.argv[2];
const mode = process.argv[3];
if (!target || (mode !== 'open' && mode !== 'close')) {
  console.error('usage: phone_nav_drawer.mjs <url-or-dir> <open|close>');
  process.exit(2);
}

const mime = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2',
};

function serveDir(root) {
  const server = createServer((req, res) => {
    const urlPath = decodeURIComponent((req.url || '/').split('?')[0]);
    let rel = urlPath === '/' ? '/index.html' : urlPath;
    if (rel.endsWith('/')) rel += 'index.html';
    const file = normalize(join(root, rel));
    if (!file.startsWith(normalize(root))) {
      res.writeHead(403);
      res.end();
      return;
    }
    try {
      const st = statSync(file);
      const path = st.isDirectory() ? join(file, 'index.html') : file;
      const body = readFileSync(path);
      res.writeHead(200, { 'content-type': mime[extname(path)] || 'application/octet-stream' });
      res.end(body);
    } catch {
      res.writeHead(404);
      res.end('not found');
    }
  });
  return new Promise((resolveListen) => {
    server.listen(0, '127.0.0.1', () => {
      const { port } = server.address();
      resolveListen({ server, url: `http://127.0.0.1:${port}/` });
    });
  });
}

let server = null;
let url = target;
if (existsSync(target) && statSync(target).isDirectory()) {
  const served = await serveDir(resolve(target));
  server = served.server;
  url = served.url;
}

const { chromium } = loadPlaywright();
const executablePath = chromePath();
const browser = await chromium.launch({
  executablePath,
  headless: true,
  args: ['--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage'],
});

const context = await browser.newContext({
  viewport: { width: 390, height: 844 },
  isMobile: true,
  hasTouch: true,
  deviceScaleFactor: 2,
});
const page = await context.newPage();

function fail(message) {
  console.error(message);
  process.exitCode = 1;
}

try {
  await page.goto(url, { waitUntil: 'networkidle' });

  const layoutWidth = await page.evaluate(() => window.innerWidth);
  if (layoutWidth !== 390) {
    fail(`layout viewport width is ${layoutWidth}, expected 390 (viewport meta missing or ignored)`);
  }

  const toggle = page.locator('.docs-nav-drawer-toggle');
  const body = page.locator('.docs-nav-drawer-body');
  const visible = await toggle.isVisible();
  const box = await toggle.boundingBox();
  if (!visible || !box || box.width < 8 || box.height < 8) {
    fail('menu button is not visible on a 390px-wide phone');
  } else {
    const x = box.x + box.width / 2;
    const y = box.y + box.height / 2;
    await page.touchscreen.tap(x, y);
    await page.waitForTimeout(250);
    const opened = await body.getAttribute('data-open');
    if (opened !== 'true') {
      fail(`tap at the menu button position did not open the drawer (data-open=${opened})`);
    } else if (mode === 'open') {
      console.log('open: menu button visible and a tap opened the drawer');
    } else {
      const closeBox = await toggle.boundingBox();
      const closeVisible = await toggle.isVisible();
      if (!closeVisible || !closeBox || closeBox.width < 8 || closeBox.height < 8) {
        fail('menu button is not visible and tappable while the drawer is open');
      } else {
        const cx = closeBox.x + closeBox.width / 2;
        const cy = closeBox.y + closeBox.height / 2;
        const top = await page.evaluate(({ x, y }) => {
          const el = document.elementFromPoint(x, y);
          return el ? (el.closest('.docs-nav-drawer-toggle') ? 'toggle' : (el.className || el.tagName)) : 'none';
        }, { x: cx, y: cy });
        if (top !== 'toggle') {
          fail(`element at the menu button position while open is ${top}, not the menu button`);
        }
        await page.touchscreen.tap(cx, cy);
        await page.waitForTimeout(250);
        const closed = await body.getAttribute('data-open');
        if (closed !== 'false') {
          fail(`tap at the menu button position did not close the drawer (data-open=${closed})`);
        } else {
          console.log('close: a tap at the menu button position closed the drawer');
        }
      }
    }
  }
} finally {
  await browser.close();
  if (server) server.close();
}

if (process.exitCode) process.exit(process.exitCode);
