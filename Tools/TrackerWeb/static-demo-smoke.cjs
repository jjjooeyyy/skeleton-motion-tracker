// Run against the static docs/demo bundle (e.g. python3 -m http.server 8000 --directory docs/demo)
// with an existing Playwright installation (NODE_PATH=/path/to/node_modules).
const {chromium} = require('playwright')
const assert = require('node:assert/strict')

const URL = process.env.STATIC_DEMO_URL || 'http://127.0.0.1:8000/'

const EXPECTED = [
  ['深蹲', 'r', '右膝'],
  ['掌上壓', 'r', '右肘'],
  ['二頭肌彎舉', 'r', '右肘'],
  ['弓步蹲', 'l', '左膝'],
  ['肩推', 'r', '右肘'],
  ['開合跳', 'r', '右肩']
]

async function run(browser, mobile) {
  const width = mobile ? 375 : 1280
  const page = await browser.newPage({
    viewport: {width, height: mobile ? 812 : 900},
    hasTouch: mobile,
    isMobile: mobile
  })
  const pageErrors = []
  const consoleErrors = []
  const badResponses = []
  page.on('pageerror', e => pageErrors.push(e.message))
  page.on('console', msg => { if (msg.type() === 'error') consoleErrors.push(msg.text()) })
  page.on('response', res => { if (res.status() >= 400) badResponses.push(`${res.status()} ${res.url()}`) })
  page.setDefaultTimeout(5000)

  await page.goto(URL)
  await page.waitForSelector('#play:enabled')
  assert.equal(await page.locator('#clips button').count(), EXPECTED.length)

  for (let i = 0; i < EXPECTED.length; i++) {
    const [name, side, label] = EXPECTED[i]
    if (i > 0) {
      await page.click('#next')
      await page.waitForSelector('#play:enabled')
    }
    assert.equal(await page.textContent('#activity'), '自動辨識 · ' + name)
    assert.equal(await page.textContent('#mode'), '實片追蹤')
    assert.equal(await page.textContent('#' + side + 'Label'), label)
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width)

    const before = await page.textContent('#' + side)
    assert.match(before, /^\d+°$/)
    const handle = side === 'l' ? '#left' : '#right'
    await page.press(handle, 'ArrowRight')
    assert.match(await page.textContent('#mode'), /模擬/)
    assert.match(await page.textContent('#' + side + 'Ref'), /原本/)
    await page.click('#reset')
    assert.equal(await page.textContent('#' + side), before)

    // Verify honest suspectBends unknown gap on bicep curl (frame 66 has suspect left elbow).
    if (name === '二頭肌彎舉') {
      await page.locator('#seek').evaluate(el => {
        el.value = '66'
        el.dispatchEvent(new Event('input', {bubbles: true}))
      })
      assert.equal(await page.textContent('#l'), '未知')
    }
  }

  // Verify sample picker button jumps cleanly back to clip 0.
  await page.locator('#clips button').first().click()
  await page.waitForSelector('#play:enabled')
  assert.equal(await page.textContent('#activity'), '自動辨識 · 深蹲')

  assert.deepEqual(badResponses, [])
  assert.deepEqual(consoleErrors, [])
  assert.deepEqual(pageErrors, [])
  console.log('static-demo', width, 'PASS')
  await page.close()
}

;(async () => {
  const browser = await chromium.launch()
  try {
    await run(browser, false)
    await run(browser, true)
  } finally { await browser.close() }
})().catch(e => { console.error(e); process.exitCode = 1 })
