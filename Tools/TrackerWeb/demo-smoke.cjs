// Run against the local TrackerWeb server with an existing Playwright installation.
const {chromium} = require('playwright')
const assert = require('node:assert/strict')

async function run(browser, mobile) {
  const width = mobile ? 375 : 1280
  const page = await browser.newPage({viewport:{width,height:mobile?812:900},hasTouch:mobile,isMobile:mobile})
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  page.setDefaultTimeout(5000)
  await page.goto('http://127.0.0.1:8765/')
  await page.click('a[href="/demo"]')
  await page.waitForSelector('#play:enabled')
  const angle = () => page.textContent('#r')
  const initial = await angle()
  assert.match(initial,/^\d+°$/)
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width)
  if (process.env.CAPTURE) await page.screenshot({path:'research/cache/web/demo-'+width+'.png',fullPage:true})
  const box = await page.locator('#right').boundingBox()
  const x = box.x+box.width/2, y = box.y+box.height/2
  if (mobile) {
    const cdp = await page.context().newCDPSession(page)
    for (const [type,touchPoints] of [['touchStart',[{x,y}]],['touchMove',[{x:x-44,y}]],['touchEnd',[]]]) {
      await cdp.send('Input.dispatchTouchEvent',{type,touchPoints})
    }
  } else {
    await page.mouse.move(x,y)
    await page.mouse.down()
    await page.mouse.move(x-70,y)
    await page.mouse.up()
  }
  assert.notEqual(await angle(),initial)
  assert.match(await page.textContent('#mode'),/模擬/)
  await page.click('#trail')
  await page.click('#reset')
  assert.equal(await angle(),initial)
  assert(await page.isChecked('#trail'))
  await page.press('#left','ArrowRight')
  assert.match(await page.textContent('#lRef'),/原本/)
  await page.press('#seek','Home')
  assert.equal(await page.textContent('#mode'),'實片追蹤')
  await page.click('#play')
  await page.waitForFunction(()=>Number(document.querySelector('#seek').value)>4)
  await page.click('#play')
  await page.click('a[href="/"]')
  await page.waitForSelector('#pick')
  assert.deepEqual(errors,[])
  console.log(width,initial,'PASS')
  await page.close()
}

;(async () => {
  const browser = await chromium.launch()
  try {
    await run(browser,false)
    await run(browser,true)
  } finally { await browser.close() }
})().catch(e=>{console.error(e);process.exitCode=1})
