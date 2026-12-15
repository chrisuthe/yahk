// Requires Playwright (tested with 1.66.0) and `npx playwright install chromium`.
// Run `node test/tool/calendar_import.cjs [--screenshots]` from the repo root.
// No kiosk, HA account, household documents or internet connection needed.
const assert = require('node:assert/strict');
const { chromium } = require('playwright');

const origin = 'http://yahk.local:8090';
const url = origin + '/calendar/import';
const schedule = 'Science fair May 2 2027 10:00-11:00\nGarden day May 9 2027';
const events = [
  { title: 'Science fair', start: '2027-05-02T10:00', end: '2027-05-02T11:00',
    allDay: false, location: 'Hall A', description: '', warning: '' },
  { title: 'Garden day', start: '2027-05-09', end: '2027-05-09',
    allDay: true, location: '', description: '', warning: 'Check date · Year inferred' },
];

// Generate a minimal digital flyer, or a graphics-only page to exercise PDF rendering.
function flyer(lines, count = 1) {
  const stream = lines ? `BT /F1 12 Tf 20 230 Td 18 TL ${lines.map(line => `(${line}) Tj T*`).join(' ')} ET`
    : '0 0 1 rg 20 20 100 100 re f';
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    `<< /Type /Pages /Kids [${Array.from({ length: count }, (_, i) => `${i + 5} 0 R`).join(' ')}] /Count ${count} >>`,
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`,
    ...Array(count).fill('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources << /Font << /F1 3 0 R >> >> /Contents 4 0 R >>'),
  ];
  let file = '%PDF-1.4\n';
  let xref = `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  objects.forEach((obj, i) => {
    xref += `${String(file.length).padStart(10, '0')} 00000 n \n`;
    file += `${i + 1} 0 obj\n${obj}\nendobj\n`;
  });
  file += `${xref}trailer\n<< /Root 1 0 R /Size ${objects.length + 1} >>\nstartxref\n${file.length}\n%%EOF\n`;
  return { name: 'schedule.pdf', mimeType: 'application/pdf', buffer: Buffer.from(file) };
}

async function test(browser) {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, isMobile: true,
    hasTouch: true, locale: 'en-US', timezoneId: 'Asia/Tokyo' });
  page.setDefaultTimeout(5000);
  const status = {
    ready: true, message: '', timezone: 'America/Chicago', ai: true,
    targets: [{ id: 'family', name: 'Family' }, { id: 'garden', name: 'Garden' }],
    disclosure: 'Home Assistant AI Task may send this document to a cloud provider.',
  };
  let paired = false, extract = { events }, results = [{ ok: true }];
  const errors = [], pairs = [], extracts = [], commits = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.route('**/*', async route => {
    const req = route.request();
    const { origin: host, pathname } = new URL(req.url());
    const file = {
      '/calendar/import': 'index.html',
      '/calendar/import/pdf.mjs': 'pdf.mjs',
      '/calendar/import/pdf.worker.mjs': 'pdf.worker.mjs',
    }[pathname];
    if (host === origin && file) return route.fulfill({
      path: `assets/calendar_import/${file}`,
      contentType: file.endsWith('.html') ? 'text/html; charset=utf-8' : 'text/javascript',
      headers: { 'Content-Security-Policy': "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data: blob:; worker-src 'self' blob:; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'" },
    });
    const post = req.method() === 'POST' && req.headers()['content-type'] === 'application/json';
    if (host === origin && pathname.startsWith('/api/calendar-import/')) {
      if (post && pathname.endsWith('/pair')) {
        pairs.push(req.postDataJSON());
        paired = true;
        return route.fulfill({ json: { ok: true } });
      }
      if (!paired) return route.fulfill({ status: 401, json: { error: 'Pair again' } });
      if (req.method() === 'GET' && pathname.endsWith('/status')) return route.fulfill({ json: status });
      if (post && pathname.endsWith('/extract')) {
        extracts.push(req.postDataJSON());
        const reply = extract;
        if (reply instanceof Promise) await reply;
        return route.fulfill({ status: reply.error ? 502 : 200, json: await reply });
      }
      if (post && pathname.endsWith('/commit')) {
        commits.push(req.postDataJSON());
        return route.fulfill({ json: { results } });
      }
    }
    errors.push('Unexpected request: ' + req.url());
    return route.abort();
  });

  const click = id => page.locator('#' + id).click();
  const screen = id => page.locator('#' + id).waitFor();
  const choose = async file => {
    await screen('capture');
    await page.setInputFiles('#file', file);
  };
  const snapshot = async name => {
    assert(await page.evaluate(() => document.body.scrollWidth <= innerWidth));
    if (process.argv.includes('--screenshots')) await page.screenshot({ path: `docs/phone-import/${name}.png`, fullPage: true });
  };
  async function analyze() {
    assert(await page.isDisabled('#analyze'));
    await page.getByText(status.disclosure).waitFor();
    await page.check('#consent');
    await click('analyze');
  }
  const paste = async () => {
    await click('paste');
    await page.fill('#text', schedule);
  };
  await page.goto(url);
  await screen('blocked');
  await page.goto(url + '?scan#code=synthetic');
  await screen('capture');
  assert.equal(page.url(), url);
  await page.reload();
  await screen('capture');
  assert.deepEqual(pairs, [{ code: 'synthetic' }]);
  await snapshot('capture');

  const digital = flyer(schedule.split('\n'));
  await choose(digital);
  await screen('source');
  assert.equal((await page.inputValue('#text')).trim(), schedule);
  assert.equal(extracts.length, 0);
  await analyze();
  await screen('review');
  assert.deepEqual(extracts[0], { consent: true, text: schedule });
  assert.equal(commits.length, 0);
  await snapshot('review');
  const selected = page.locator('[name=selected]');
  await selected.last().uncheck();
  assert.equal(await page.textContent('#commit'), 'Add 1 selected event');
  await selected.last().check();
  results = [{ ok: true }, { ok: false, error: 'Calendar unavailable. Reconnect and retry.' }];
  await click('commit');
  await page.getByText('1 of 2 added').waitFor();
  await snapshot('retry');
  assert(await selected.first().isDisabled());
  assert.equal(commits[0].confirmed, true);
  assert.equal(commits[0].target, 'family');
  const ids = commits[0].events.map(event => event.id);
  assert.notEqual(ids[0], ids[1]);
  ids.forEach(id => assert.match(id, /^[a-zA-Z0-9]{16,64}$/));
  assert.deepEqual(commits[0].events.map(({ id, ...event }) => event), events);
  await page.locator('summary:visible').click();
  await page.fill('article:last-child [name=location]', 'Plot 3');
  results = [{ ok: true }];
  await click('commit');
  await page.getByText('2 of 2 added').waitFor();
  assert.deepEqual(commits[1].events, [{ ...events[1], id: ids[1], location: 'Plot 3' }]);
  assert(await page.isHidden('#commit'));
  await click('discard');

  const photo = await page.evaluate(() => {
    const canvas = document.createElement('canvas');
    canvas.width = 3200;
    canvas.height = 1600;
    const ctx = canvas.getContext('2d');
    ctx.font = 'bold 120px sans-serif';
    ctx.fillText('Science fair • May 2 2027 10–11 am', 40, 500);
    return canvas.toDataURL().split(',')[1];
  });
  assert.equal(await page.getAttribute('#camera', 'capture'), 'environment');
  await page.setInputFiles('#camera', { name: 'flyer.png', mimeType: 'image/png', buffer: Buffer.from(photo, 'base64') });
  await screen('source');
  assert.equal(await page.locator('img').evaluate(async img => { await img.decode(); return img.naturalWidth; }), 1800);
  extract = { events: [events[0]] };
  await analyze();
  await screen('review');
  assert.equal(extracts[1].consent, true);
  const jpeg = Buffer.from(extracts[1].pages[0], 'base64');
  assert.equal(jpeg.readUInt16BE(), 0xffd8);
  assert(jpeg.length <= 1024 * 1024);
  assert.equal(await page.locator('img').count(), 0);
  await click('discard');
  await choose(flyer(null, 2));
  await screen('source');
  await analyze();
  await screen('review');
  assert.equal(extracts[2].pages.length, 2);
  await click('discard');

  await paste();
  await click('fromSource');
  await screen('review');
  assert.match(await page.textContent('#reference'), /Science fair/);
  await click('discard');
  await screen('capture');
  assert.equal(extracts.length, 3);
  assert.equal(await page.inputValue('#text'), '');
  assert.equal(await page.textContent('#reference'), '');
  await paste();
  extract = { events: [events[0], { ...events[0], title: 'SCIENCE  FAIR' }] };
  await analyze();
  await screen('review');
  assert.deepEqual(extracts[3], { consent: true, text: schedule });
  assert.match(await page.textContent('#cards'), /Possible duplicate/);
  await selected.first().uncheck();
  await page.selectOption('#target', 'garden');
  await click('commit');
  await page.getByText('1 of 1 added').waitFor();
  assert.equal(commits[2].target, 'garden');
  assert.deepEqual(commits[2].events.map(event => event.title), ['SCIENCE  FAIR']);
  await click('discard');

  for (const [file, error] of [
    [flyer(null, 6), '5 pages'],
    [{ ...digital, buffer: Buffer.alloc(10 * 1024 * 1024 + 1) }, '10 MB'],
    [{ ...digital, name: 'foo.txt', mimeType: 'text/plain' }, 'Unsupported'],
  ]) {
    await choose(file);
    await page.locator('#error').filter({ hasText: error }).waitFor();
  }
  assert.equal(extracts.length, 4);
  for (const failure of [{ events: [{}] }, { error: 'Provider unavailable' }]) {
    extract = failure;
    await paste();
    await analyze();
    await screen('capture');
    assert.equal(await page.inputValue('#text'), '');
    assert(await page.isVisible('#error'));
  }
  let finish;
  extract = new Promise(resolve => { finish = resolve; });
  await paste();
  const pending = page.waitForRequest('**/api/calendar-import/extract');
  await analyze();
  await pending;
  await click('cancel');
  finish({ events });
  await screen('capture');
  assert.equal(await page.inputValue('#text'), '');
  assert.equal(commits.length, 3);

  status.ai = false;
  await page.reload();
  await choose(digital);
  await screen('source');
  assert(await page.isHidden('#analyze'));
  await click('fromSource');
  assert.match(await page.textContent('#reference'), /Garden day/);
  assert(await page.isDisabled('#commit'));
  await page.fill('[name=title]', 'Workshop');
  await page.fill('[name=startDate]', '2027-05-02');
  await page.fill('[name=startTime]', '10:00');
  await page.fill('[name=endTime]', '09:00');
  assert(await page.isDisabled('#commit'));
  await page.fill('[name=endTime]', '11:00');
  await page.fill('[name=description]', 'Bring paper');
  await click('commit');
  await page.getByText('1 of 1 added').waitFor();
  assert.equal(commits[3].events[0].start, '2027-05-02T10:00');
  assert.equal(commits[3].events[0].description, 'Bring paper');
  assert.equal(await page.textContent('#reference'), '');
  assert.equal(extracts.length, 7);
  await click('discard');
  await click('manual');
  await page.check('[name=allDay]');
  await page.fill('[name=title]', 'Holiday');
  await page.fill('[name=startDate]', '2027-06-14');
  assert(await page.isEnabled('#commit'));
  status.ready = false;
  status.message = 'Reconnect Home Assistant on the kiosk.';
  await click('discard');
  await page.getByText(status.message).waitFor();
  status.targets = [];
  status.message = '';
  await click('refresh');
  await page.getByText(/Enable a writable/).waitFor();
  paired = false;
  await click('refresh');
  await page.getByText('Pair this phone').waitFor();
  assert.deepEqual(errors, []);
  console.log('Phone calendar import flows passed.');
}

(async () => {
  const browser = await chromium.launch();
  try { await test(browser); } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
