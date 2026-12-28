// Headless-browser checks for phone and wide-screen navigation.
//
// Usage: node phone_nav_drawer.mjs <url-or-dir> <mode>
// Modes:
//   open, close          phone 390px, menu button tap (existing)
//   tab-closed           phone 390px, Shift+Tab from the closed-drawer Menu button
//   tab-wide             wide screen, Tab from the last visible sidebar link
//   nojs-nav             phone 390px, a sidebar link is on screen and opens
//   wide-chrome          wide screen, sidebar visible and Menu button hidden
// A directory is served over HTTP on a free loopback port.
//
// Phone modes use mobile emulation, device width 390, and touch. Wide modes
// use a 1280px layout viewport. Taps go through the touchscreen at a screen
// position. A click dispatched on the element by script is not used: that
// click still reaches a button the open drawer covers.

import { createRequire } from 'node:module';
import { existsSync, statSync, readFileSync } from 'node:fs';
import { dirname, resolve, extname, join, normalize } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from 'node:http';

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));

const MODES = new Set([
  'open', 'close', 'tab-closed', 'tab-wide', 'nojs-nav', 'wide-chrome',
]);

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
  const localAppData = process.env.LOCALAPPDATA || '';
  const candidates = [
    process.env.CHROME_PATH,
    '/usr/bin/google-chrome',
    '/usr/bin/google-chrome-stable',
    '/usr/bin/chromium',
    '/usr/bin/chromium-browser',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
    'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
    localAppData ? join(localAppData, 'Google', 'Chrome', 'Application', 'chrome.exe') : '',
  ].filter(Boolean);
  for (const candidate of candidates) {
    if (existsSync(candidate)) return candidate;
  }
  return undefined;
}

const target = process.argv[2];
const mode = process.argv[3];
if (!target || !MODES.has(mode)) {
  console.error('usage: phone_nav_drawer.mjs <url-or-dir> <open|close|tab-closed|tab-wide|nojs-nav|wide-chrome>');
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
    const rootNorm = normalize(root);
    if (file !== rootNorm && !file.startsWith(rootNorm + (process.platform === 'win32' ? '\\' : '/'))) {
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

const wide = mode === 'tab-wide' || mode === 'wide-chrome';
const { chromium } = loadPlaywright();
const executablePath = chromePath();
const browser = await chromium.launch({
  executablePath,
  headless: true,
  args: ['--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage'],
});

const context = await browser.newContext(wide ? {
  viewport: { width: 1280, height: 800 },
  isMobile: false,
  hasTouch: false,
} : {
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

async function waitForDrawer(page, open) {
  await page.waitForFunction((want) => {
    const body = document.querySelector('.docs-nav-drawer-body');
    return body && body.getAttribute('data-open') === want;
  }, open ? 'true' : 'false');
}

try {
  await page.goto(url, { waitUntil: 'networkidle' });

  const layoutWidth = await page.evaluate(() => window.innerWidth);
  const expectedWidth = wide ? 1280 : 390;
  if (layoutWidth !== expectedWidth) {
    fail(`layout viewport width is ${layoutWidth}, expected ${expectedWidth} (viewport meta missing or ignored)`);
  }

  const toggle = page.locator('.docs-nav-drawer-toggle');
  const body = page.locator('.docs-nav-drawer-body');

  if (mode === 'open' || mode === 'close') {
    const visible = await toggle.isVisible();
    const box = await toggle.boundingBox();
    if (!visible || !box || box.width < 8 || box.height < 8) {
      fail('menu button is not visible on a 390px-wide phone');
    } else {
      const x = box.x + box.width / 2;
      const y = box.y + box.height / 2;
      await page.touchscreen.tap(x, y);
      await waitForDrawer(page, true);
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
          await waitForDrawer(page, false);
          const closed = await body.getAttribute('data-open');
          if (closed !== 'false') {
            fail(`tap at the menu button position did not close the drawer (data-open=${closed})`);
          } else {
            console.log('close: a tap at the menu button position closed the drawer');
          }
        }
      }
    }
  } else if (mode === 'tab-closed') {
    const opened = await body.getAttribute('data-open');
    if (opened !== 'false') {
      fail(`drawer started open (data-open=${opened})`);
    }
    const visible = await toggle.isVisible();
    if (!visible) {
      fail('menu button is not visible on a 390px-wide phone');
    } else {
      const before = await page.evaluate(() => {
        const toggleEl = document.querySelector('.docs-nav-drawer-toggle');
        const links = [...document.querySelectorAll('.docs-nav-drawer-body a')];
        const last = links[links.length - 1];
        toggleEl.focus();
        return {
          focusedMenu: document.activeElement === toggleEl,
          lastHref: last ? last.getAttribute('href') : '',
          lastText: last ? (last.textContent || '').trim() : '',
        };
      });
      if (!before.focusedMenu) {
        fail('could not focus the Menu button');
      } else if (!before.lastHref) {
        fail('drawer has no links to trap focus onto');
      } else {
        await page.keyboard.down('Shift');
        await page.keyboard.press('Tab');
        await page.keyboard.up('Shift');
        const after = await page.evaluate(() => {
          const active = document.activeElement;
          const last = [...document.querySelectorAll('.docs-nav-drawer-body a')].pop();
          return {
            tag: active ? active.tagName : '',
            className: active ? String(active.className || '') : '',
            href: active && active.getAttribute ? (active.getAttribute('href') || '') : '',
            text: active ? (active.textContent || '').trim() : '',
            isMenu: !!(active && active.classList && active.classList.contains('docs-nav-drawer-toggle')),
            isLastLink: !!(last && active === last),
            inDrawer: !!(active && active.closest && active.closest('.docs-nav-drawer-body')),
            drawerOpen: document.querySelector('.docs-nav-drawer-body')?.getAttribute('data-open') || '',
          };
        });
        if (after.drawerOpen !== 'false') {
          fail(`Shift+Tab opened the drawer (data-open=${after.drawerOpen})`);
        } else if (after.isLastLink || after.inDrawer) {
          fail(`Shift+Tab from the closed Menu button moved focus to ${after.text || after.href || after.className}, which is in the off-screen drawer`);
        } else if (after.isMenu) {
          fail('Shift+Tab from the Menu button left focus on the Menu button');
        } else {
          console.log(`tab-closed: Shift+Tab from Menu moved focus to ${after.tag} ${after.text || after.className}`);
        }
      }
    }
  } else if (mode === 'tab-wide') {
    const menuVisible = await toggle.isVisible();
    if (menuVisible) {
      fail('menu button is visible on a wide screen');
    }
    const lastInfo = await page.evaluate(() => {
      const links = [...document.querySelectorAll('.docs-nav-sidebar a')].filter((a) => {
        const style = window.getComputedStyle(a);
        const box = a.getBoundingClientRect();
        return style.visibility !== 'hidden' && style.display !== 'none' && box.width > 0 && box.height > 0;
      });
      const last = links[links.length - 1];
      if (!last) return null;
      last.focus();
      return {
        href: last.getAttribute('href') || '',
        text: (last.textContent || '').trim(),
        focused: document.activeElement === last,
      };
    });
    if (!lastInfo || !lastInfo.focused) {
      fail('could not focus the last visible sidebar link on a wide screen');
    } else {
      await page.keyboard.press('Tab');
      const after = await page.evaluate((prevHref) => {
        const active = document.activeElement;
        const toggleEl = document.querySelector('.docs-nav-drawer-toggle');
        return {
          tag: active ? active.tagName : '',
          className: active ? String(active.className || '') : '',
          href: active && active.getAttribute ? (active.getAttribute('href') || '') : '',
          text: active ? (active.textContent || '').trim() : '',
          isMenu: !!(toggleEl && active === toggleEl),
          stillLast: !!(active && active.getAttribute && active.getAttribute('href') === prevHref &&
            active.closest && active.closest('.docs-nav-sidebar')),
        };
      }, lastInfo.href);
      if (after.isMenu) {
        fail('Tab from the last sidebar link focused the hidden Menu button');
      } else if (after.stillLast) {
        fail('Tab from the last sidebar link left focus stuck on that link');
      } else if (!after.tag) {
        fail('Tab from the last sidebar link moved focus nowhere');
      } else {
        console.log(`tab-wide: Tab from ${lastInfo.text} moved focus to ${after.tag} ${after.text || after.href || after.className}`);
      }
    }
  } else if (mode === 'nojs-nav') {
    const linkInfo = await page.evaluate(() => {
      const links = [...document.querySelectorAll('.docs-nav-sidebar a')];
      for (const a of links) {
        const box = a.getBoundingClientRect();
        const style = window.getComputedStyle(a);
        const onScreen = box.width > 0 && box.height > 0 &&
          box.bottom > 0 && box.top < window.innerHeight &&
          box.right > 0 && box.left < window.innerWidth &&
          style.visibility !== 'hidden' && style.display !== 'none';
        if (onScreen) {
          return {
            href: a.getAttribute('href') || '',
            text: (a.textContent || '').trim(),
            x: box.x + box.width / 2,
            y: box.y + box.height / 2,
          };
        }
      }
      return null;
    });
    if (!linkInfo) {
      fail('no sidebar link is visible on a 390px-wide screen without a client script');
    } else {
      const start = page.url();
      await page.touchscreen.tap(linkInfo.x, linkInfo.y);
      await page.waitForFunction((prev) => location.href !== prev, start);
      if (page.url() === start) {
        fail(`tap on sidebar link ${linkInfo.text} did not navigate`);
      } else {
        console.log(`nojs-nav: tapped ${linkInfo.text} and reached ${page.url()}`);
      }
    }
  } else if (mode === 'wide-chrome') {
    const menuVisible = await toggle.isVisible();
    if (menuVisible) {
      fail('menu button is visible on a wide screen');
    }
    const sidebarVisible = await page.evaluate(() => {
      const links = [...document.querySelectorAll('.docs-nav-sidebar a')];
      return links.some((a) => {
        const box = a.getBoundingClientRect();
        const style = window.getComputedStyle(a);
        return box.width > 0 && box.height > 0 &&
          box.left >= 0 && box.left < window.innerWidth &&
          style.visibility !== 'hidden' && style.display !== 'none';
      });
    });
    if (!sidebarVisible) {
      fail('sidebar links are not visible on a wide screen');
    } else {
      console.log('wide-chrome: Menu button hidden and sidebar links visible');
    }
  }
} finally {
  await browser.close();
  if (server) server.close();
}

if (process.exitCode) process.exit(process.exitCode);
