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
  assert.match(await page.textContent('#activity'),/深蹲/)
  await page.click('#next')
  await page.waitForSelector('#play:enabled')
  assert.match(await page.textContent('#activity'),/掌上壓/)
  assert.equal(await page.textContent('#rLabel'),'右肘')
  assert.equal(await page.textContent('#l'),'未知')
  const elbow = await angle()
  await page.press('#right','ArrowRight')
  assert.match(await page.textContent('#mode'),/模擬/)
  assert.match(await page.textContent('#activity'),/掌上壓/)
  await page.click('#reset')
  assert.equal(await angle(),elbow)
  if (process.env.CAPTURE) await page.screenshot({path:'research/cache/web/elbow-'+width+'.png',fullPage:true})
  for (const [name,side,label,origin] of [
    ['二頭肌彎舉','r','右肘','實片追蹤'],
    ['弓步蹲','l','左膝','實片追蹤'],
    ['肩推','r','右肘','實片追蹤'],
    ['開合跳','r','右肩','實片追蹤']
  ]) {
    const handle = side==='l' ? '#left' : '#right'
    await page.click('#next')
    await page.waitForSelector('#play:enabled')
    assert.equal(await page.textContent('#activity'),'自動辨識 · '+name)
    assert.equal(await page.textContent('#'+side+'Label'),label)
    if (name==='弓步蹲') assert.equal(await page.textContent('#r'),'未知')
    assert.equal(await page.textContent('#mode'),origin)
    assert.equal(await page.textContent('#'+side+'Ref'),'')
    assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width)
    const before = await page.textContent('#'+side)
    assert.match(before,/^\d+°$/)
    if (process.env.CAPTURE) await page.screenshot({path:'research/cache/web/'+name+width+'.png',fullPage:true})
    await page.press(handle,'ArrowRight')
    assert.match(await page.textContent('#mode'),/模擬/)
    assert.match(await page.textContent('#'+side+'Ref'),/原本/)
    assert.equal(await page.textContent('#activity'),'自動辨識 · '+name)
    await page.click('#reset')
    assert.equal(await page.textContent('#'+side),before)
    await page.press('#seek','Home')
    await page.click('#play')
    await page.waitForFunction(()=>Number(document.querySelector('#seek').value)>4)
  }
  await page.click('#next')
  await page.waitForSelector('#play:enabled')
  assert.equal(await angle(),initial)
  assert.equal(await page.textContent('#rRef'),'')
  await page.route('**/second.json',route=>route.fulfill({json:Array(22).fill(require('./second.json')[0])}))
  await page.click('#next')
  await page.waitForSelector('#next:enabled')
  assert.equal(await page.textContent('#activity'),'未能辨識')
  assert.equal(await angle(),'未知')
  assert(await page.isDisabled('#play'))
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
