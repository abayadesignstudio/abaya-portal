// The website (lotmstudy.org/next), checked as the test member in a real browser (Chromium, iPhone-sized).
// Run by .github/workflows/lotm-web-check.yml. Prints CHECK lines; exits non-zero if any fail.
// It leaves nothing behind: what it shelves, rates or reviews, it undoes.
import { chromium, devices } from 'playwright'

const SITE = 'https://lotmstudy.org/next/'
const LEISURE = '184a9410-9357-4128-9298-61dc158f7c64'
// shelved, rated and reviewed here; the app's own checks use Leisure at the same time, so this uses another book
const MINE = 'b8b2ef6e-cd20-49e6-8dc9-981f174bfe5e', MINE_TITLE = /^Poetics/
const POST_WORDS = 'LOTM test book link'
const email = process.env.LOTM_EMAIL, password = process.env.LOTM_PASSWORD
if (!email || !password) { console.log('No test member configured'); process.exit(1) }

let failed = 0
const check = (ok, what, detail = '') => { console.log(`CHECK ${ok ? 'PASS' : 'FAIL'} ${what}${detail ? ' — ' + detail : ''}`); if (!ok) failed++ }
const step = async (what, fn) => { try { await fn() } catch (e) { check(false, what, String(e.message || e).split('\n')[0]) } }

const browser = await chromium.launch()
const ctx = await browser.newContext({ ...devices['iPhone 14 Pro'] })
const page = await ctx.newPage()
const errors = []
page.on('pageerror', e => errors.push(String(e.message)))
page.on('console', m => { if (m.type() === 'error' && !/Failed to load resource/.test(m.text())) errors.push(m.text()) })
page.on('response', r => { if (r.status() >= 500) errors.push(`${r.status()} ${r.url()}`) })
page.on('dialog', d => d.accept())          // "Take this book off your shelves?" and the like
const text = async () => (await page.locator('body').innerText()).replace(/\s+/g, ' ')
const go = async hash => { await page.goto(SITE + '#' + hash); await page.waitForLoadState('networkidle').catch(() => {}) }

await step('sign in', async () => {
  await page.goto(SITE)
  await page.locator('input[type=email]').waitFor({ timeout: 30000 })
  await page.fill('input[type=email]', email); await page.fill('input[type=password]', password)
  await page.getByRole('button', { name: 'Sign in' }).click()
  await page.getByText(POST_WORDS).first().waitFor({ timeout: 40000 })
  check(true, 'sign in, and the feed shows the test post')
})

// likes, saves and who can reply change only as the member means (on the seeded post, left as it was found)
const testCard = () => page.locator('article.postcard').filter({ hasText: POST_WORDS }).first()
const heart = () => testCard().locator('button[aria-label^="Like"]')
await step('quick taps on the heart end where the last one left it', async () => {
  await heart().waitFor({ timeout: 15000 })
  const was = await heart().getAttribute('aria-pressed') === 'true'
  await heart().click(); await heart().click(); await page.waitForTimeout(3000)
  check((await heart().getAttribute('aria-pressed') === 'true') === was, 'two quick taps end where they started')
  await page.reload(); await page.waitForLoadState('networkidle').catch(() => {}); await heart().waitFor({ timeout: 20000 })
  check((await heart().getAttribute('aria-pressed') === 'true') === was, 'and the server agrees after reloading')
  await heart().click(); await heart().click(); await heart().click(); await page.waitForTimeout(3000)
  await page.reload(); await page.waitForLoadState('networkidle').catch(() => {}); await heart().waitFor({ timeout: 20000 })
  check((await heart().getAttribute('aria-pressed') === 'true') === !was, 'three quick taps end flipped, on the server too')
  await heart().click(); await page.waitForTimeout(2500)    // put it back
})
await step('who can reply changes only when a choice is picked', async () => {
  const reply = () => testCard().locator('button[aria-label^="Reply"]')
  const menu = async () => { await testCard().locator('button[aria-label="More"]').click(); await page.locator('[data-test=who-can-reply]').waitFor({ timeout: 10000 }) }
  check(await reply().isEnabled(), 'the test post starts open to replies')
  await menu(); await page.locator('[data-test=who-can-reply]').click()
  check(await page.locator('[data-test=reply-none]').isVisible(), 'the Who can reply row shows the choices')
  check(await reply().isEnabled(), 'opening the choices changes nothing')
  await page.locator('[data-test=reply-none]').click(); await page.waitForTimeout(2500)
  await page.reload(); await page.waitForLoadState('networkidle').catch(() => {}); await reply().waitFor({ timeout: 20000 })
  check(!(await reply().isEnabled()), 'choosing No one turns replies off')
  await menu(); await page.locator('[data-test=who-can-reply]').click(); await page.locator('[data-test=reply-everyone]').click(); await page.waitForTimeout(2500)
  await page.reload(); await page.waitForLoadState('networkidle').catch(() => {}); await reply().waitFor({ timeout: 20000 })
  check(await reply().isEnabled(), 'choosing Everyone turns them back on')
})

await step('a post card shows the date and time, spread buttons and a photo thumbnail', async () => {
  await go('/'); await testCard().waitFor({ timeout: 20000 })
  const head = await testCard().locator('.who').innerText()
  check(!/Reflection|·\s*(now|\d+[mhd])\b/.test(head) && /\d:\d\d/.test(head), 'the test post shows its date and time, no category', head.replace(/\s+/g, ' '))
  const like = await heart().boundingBox(), share = await testCard().locator('button[aria-label="Share"]').boundingBox(), card = await testCard().boundingBox()
  check(like && share && card && like.x < share.x && share.x + share.width - card.x < card.width * 0.75, 'the buttons sit together at the left, heart first (as Threads)')
  const photo = page.locator('[data-test=post-photo]').first()
  for (let k = 0; k < 6 && !(await photo.count()); k++) { await page.mouse.wheel(0, 1500); await page.waitForTimeout(800) }
  if (!(await photo.count())) { console.log('NOTE no photo post near the top of the feed; the thumbnail wasn’t checked'); return }
  await photo.scrollIntoViewIfNeeded(); const pb = await photo.boundingBox(), cb = await page.locator('article.postcard').filter({ has: photo }).first().boundingBox()
  check(pb && cb && pb.height <= 421 && pb.width > cb.width * 0.4, 'a photo keeps its shape, at most 420px tall', `${pb?.width}×${pb?.height} in ${cb?.width}`)
  await photo.click(); const box = page.getByRole('dialog', { name: 'Photos' })
  await box.waitFor({ timeout: 5000 }); check(true, 'tapping the photo opens it full screen')
  await page.waitForTimeout(500); await box.getByRole('button', { name: 'Close' }).click()
  await box.waitFor({ state: 'detached', timeout: 5000 }); check(true, 'and it closes again')
})

await step('a reply shows its date and time, as a post does', async () => {
  const SEEDED = 'c3a53f64-c929-4701-bb48-9788d8fd909f'
  const api = (method, path, body) => page.evaluate(async ({ method, path, body }) => {
    const key = 'sb_publishable_76pO8qwW49SUA7kLUqzyqw_N88y0LmV', s = JSON.parse(localStorage.getItem('sb-keyelnsyogvcxolrmbey-auth-token') || '{}')
    const r = await fetch('https://keyelnsyogvcxolrmbey.supabase.co' + path, { method, headers: { apikey: key, Authorization: 'Bearer ' + s.access_token, 'Content-Type': 'application/json', Prefer: 'return=representation' }, body: body ? JSON.stringify(body) : undefined })
    return r.ok ? r.json().catch(() => null) : null
  }, { method, path, body })
  const me = await page.evaluate(() => JSON.parse(localStorage.getItem('sb-keyelnsyogvcxolrmbey-auth-token') || '{}').user?.id)
  const made = await api('POST', '/rest/v1/comments?select=id', { aside_id: SEEDED, user_id: me, body: 'LOTM test reply time' })
  const id = made?.[0]?.id
  check(!!id, 'the test could make a reply')
  if (!id) return
  try {
    await go('/post/' + SEEDED)
    const when = page.locator('.reply-time').first(); await when.waitFor({ timeout: 20000 })
    const t = await when.innerText()
    check(/^Today, \d{1,2}:\d\d/.test(t), 'a reply says Today and the time, not “5h”', t)
  } finally { await api('DELETE', '/rest/v1/comments?id=eq.' + id); await go('/') }
})

await step('a post’s book opens its page', async () => {
  const link = page.locator(`a[href="#/book/${LEISURE}"]`).first()
  await link.waitFor({ timeout: 15000 })
  await link.click()
  await page.getByText('Your rating').waitFor({ timeout: 20000 })     // the page has loaded its book
  check(page.url().includes('/book/' + LEISURE), 'tapping the post’s book opens the book page', page.url())
  const t = await text()
  check(/Leisure/.test(t), 'the book page shows the book')
  check(/Read with LOTM/.test(t), 'it is marked as read with LOTM')
  check(/Studied together/.test(t), 'it lists the club’s study dates')
  check(t.includes('Posts about it') && t.includes(POST_WORDS), 'it lists the post about it')
  check(/In the club/.test(t), 'it lists club members who have it')
})

let ticketLink = ''
const review = 'Web check review ' + Date.now() % 100000
await step('shelve, rate and review', async () => {
  await go('/book/' + MINE); await page.getByRole('radio', { name: 'Reading' }).waitFor()
  await page.getByRole('radio', { name: 'Reading' }).click(); await page.waitForTimeout(1500)
  await page.getByRole('button', { name: '4 stars' }).click(); await page.waitForTimeout(1500)
  await page.getByRole('button', { name: 'Write a review' }).click()
  await page.locator('textarea').fill(review)
  await page.getByRole('button', { name: 'Save review' }).click(); await page.waitForTimeout(2000)
  await page.reload(); await page.getByRole('radio', { name: 'Reading' }).waitFor()
  check(await page.getByRole('radio', { name: 'Reading' }).getAttribute('aria-checked') === 'true', 'the shelf is kept after reloading')
  check(await page.getByRole('button', { name: '4 stars' }).getAttribute('aria-pressed') === 'true'
    && await page.getByRole('button', { name: '5 stars' }).getAttribute('aria-pressed') === 'false', 'the 4-star rating is kept')
  check(await page.locator('textarea').inputValue() === review, 'the review is kept')
  check((await text()).includes('1 rating'), 'the club rating counts it')
})

await step('the library offers the book page', async () => {
  await go('/reading')
  const cover = page.getByRole('button', { name: MINE_TITLE }).first()
  await cover.waitFor({ timeout: 20000 })
  await cover.click(); await page.waitForTimeout(1200)
  if (!(await page.getByRole('button', { name: 'More options' }).first().isVisible())) { await cover.click(); await page.waitForTimeout(1200) }
  await page.getByRole('button', { name: 'More options' }).first().click()
  await page.getByRole('menuitem', { name: 'About this book' }).click()
  await page.waitForURL(u => u.toString().includes('/book/'), { timeout: 15000 })
  check(page.url().includes('/book/' + MINE), '“About this book” on a shelf book opens its page')
})

await step('past tickets', async () => {
  await go('/reading'); await page.waitForTimeout(2500)
  const t = await text()
  check(!/\bTickets\b(?! ·)/.test(t.replace(/Past tickets/g, '')), 'no upcoming “Tickets” section for a past event')
  const past = page.getByRole('button', { name: /Past tickets/ })
  await past.waitFor({ timeout: 15000 }); check(true, 'a “Past tickets” row appears')
  check(!(await page.getByText('Rejoice! · PCPC Christmas Concert').first().isVisible().catch(() => false)), 'it starts folded')
  await past.click(); await page.waitForTimeout(800)
  check(await page.getByText('Rejoice! · PCPC Christmas Concert').first().isVisible(), 'unfolding it shows the ticket')
  check(!(await page.getByRole('button', { name: 'Release' }).isVisible().catch(() => false)), 'a past ticket has no Release')
  const href = await page.getByRole('link', { name: 'Ticket' }).first().getAttribute('href')
  ticketLink = new URL(href).searchParams.get('t') || ''
  const r = await ctx.request.get(href)
  check(r.status() === 200 && (r.headers()['content-type'] || '').includes('pdf'), 'the past ticket still opens', `${r.status()} ${r.headers()['content-type']}`)
})

await step('undo everything', async () => {
  await go('/book/' + MINE); await page.getByRole('radio', { name: 'Reading' }).waitFor()
  await page.getByRole('button', { name: '4 stars' }).click(); await page.waitForTimeout(1500)      // the same star again clears it
  await page.locator('textarea').fill(''); await page.getByRole('button', { name: 'Save review' }).click(); await page.waitForTimeout(1500)
  await page.getByRole('radio', { name: 'Reading' }).click(); await page.waitForTimeout(2000)        // the active shelf again removes it (confirmed)
  await page.reload(); await page.getByRole('radio', { name: 'Reading' }).waitFor()
  check(await page.getByRole('radio', { name: 'Reading' }).getAttribute('aria-checked') === 'false', 'the shelf is removed')
  check(await page.getByRole('button', { name: '1 star' }).getAttribute('aria-pressed') === 'false', 'the rating is cleared')
  check(!(await text()).includes(review), 'the review is gone')
})

await step('the public ticket page, as the ticket holder', async () => {
  await page.goto('https://lotmstudy.org/christmas/?t=' + ticketLink); await page.locator('#mineMsg', { hasText: 'kept here as a record' }).waitFor({ timeout: 20000 })
  check(true, 'the holder is told the concert has passed')
  check(!(await page.locator('#release').isVisible()), 'the holder is offered no Release')
})
await step('the public ticket page, as a visitor', async () => {
  const v = await (await browser.newContext({ ...devices['iPhone 14 Pro'] })).newPage()
  await v.goto('https://lotmstudy.org/christmas/'); await v.locator('#soldout', { hasText: 'This concert has passed' }).waitFor({ timeout: 20000 })
  check(!(await v.locator('#stepper').isVisible()) && !(await v.locator('#formCard').isVisible()), 'a visitor sees only the “concert has passed” notice')
})

const real = errors.filter(e => !/favicon|ResizeObserver/i.test(e))
check(real.length === 0, 'no errors in the page', real.slice(0, 5).join(' | '))
console.log(`DONE ${failed ? failed + ' failed' : 'all passed'}`)
await browser.close()
process.exit(failed ? 1 : 0)
